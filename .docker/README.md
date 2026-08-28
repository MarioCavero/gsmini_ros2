# Docker (gsmini_ros2)

Ubuntu 22.04 + ROS 2 Humble (binary, `ros-base` + `rviz2` + `cv_bridge` +
`image_transport`) + `ffmpeg`/`v4l-utils` + [`gs_sdk`](https://github.com/joehjhuang/gs_sdk)
(installed `pip --no-deps`, GPLv3) + this package, so anyone can build the image and
have a publisher + RViz running without a native ROS2 install.

## Build

```bash
./.docker/build.bash            # builds gsmini_ros2:humble
./.docker/build.bash jazzy      # or another ROS2 distro published at packages.ros.org
```

## Run

Plug in the GelSight Mini first, then:

```bash
./.docker/run.bash
```

This drops you into an interactive shell in a **new** container, with:
- every `/dev/video*` device on the host passed through (`-v /dev:/dev`),
- `/sys/class/video4linux` mounted read-only (needed for `gs_sdk`'s by-name device
  autodetection -- see the "Camera not found" note below),
- the container added to the host's `video` group,
- `--network host` (so ROS2 discovery works without extra DDS config),
- `DISPLAY` + `/tmp/.X11-unix` (+ a per-run Xauthority cookie) passed through, so
  `rviz2` run inside the container can open a window on the host's X server, and
- `/dev/dri` passed through if present on the host, so `rviz2` gets real GPU-
  accelerated rendering instead of falling back to software rendering (`llvmpipe`) --
  slower, and has been observed to segfault Ogre/Qt on RViz shutdown (`Ctrl-C` /
  window close). If you still see a `Segmentation fault (core dumped)` on exit even
  with `/dev/dri` passed through, that's a known flaky failure class for RViz-in-a-
  container on shutdown -- check `glxinfo | grep "OpenGL renderer"` inside the
  container to confirm hardware rendering actually engaged (should name your GPU, not
  `llvmpipe`); if it did and you still see the crash, it happens strictly during exit
  teardown after RViz already did its job, so it's very likely cosmetic rather than
  something to chase further.

Both the `video` and `render` groups are added by **numeric GID**, resolved from the
host, not by name -- `--group-add <name>` resolves against the *container image's*
own `/etc/group`, and Ubuntu 22.04 base doesn't define `render` at all (you'd see
`Unable to find group render: no matching entries in group file` from a hand-rolled
`docker run` that tried `--group-add render` directly). A `groups: cannot find name
for group ID <N>` warning from inside the container is the expected, harmless
side-effect of this -- the container still legitimately holds that GID for the
kernel's device permission check, it just has no symbolic name for it locally.

Running `run.bash` again does **not** reuse or error on an existing container -- it
starts a second one, auto-suffixing the name (`gsmini_ros2`, `gsmini_ros2_1`,
`gsmini_ros2_2`, ...). To get another shell into an *already-running* container
instead, use `join.bash`:

```bash
./.docker/join.bash          # only one gsmini_ros2* container running -> joins it
./.docker/join.bash 1        # joins gsmini_ros2_1 specifically
./.docker/join.bash 1 rviz2  # joins gsmini_ros2_1 and runs `rviz2` directly
```

Typical two-shell workflow:

```bash
# shell 1
./.docker/run.bash
ros2 launch gsmini_ros2 gsmini.launch.py

# shell 2
./.docker/join.bash
rviz2 -d /root/rviz/gsmini.rviz
```

`join.bash` runs a plain `bash` in the target container, which bypasses the image's
`ENTRYPOINT` -- ROS2 and the workspace overlay are still sourced automatically there
because the Dockerfile also appends that sourcing to `/root/.bashrc` (see the
Dockerfile's "entrypoint" section for the `exec --` trick that makes this safe to
re-source from an interactive shell).

## Overrides

`run.bash` accepts the same `-v HOST:CONTAINER[:OPTS]` / `-e VAR=VALUE` flags as
`build.bash`'s sibling scripts in the other repos on this machine, e.g.:

```bash
./.docker/run.bash -e ROS_DOMAIN_ID=5
```

Set `WITH_GUI=false ./.docker/run.bash` to skip X11 passthrough entirely (headless).

## "Operation not permitted" / ffmpeg backend reads 0 bytes

`-v /dev:/dev` only gives the container filesystem *visibility* into `/dev/video*` --
Docker's default device-cgroup policy still blocks the actual `open()` syscall on
them, even for root, unless explicitly granted. `run.bash` passes
`--device-cgroup-rule "c 81:* rmw"` (81 = the video4linux char-device major) for
exactly this reason. If you're not using `run.bash` (e.g. a hand-rolled `docker run`),
you need that flag (or `--device=/dev/videoN` per node, or `--privileged`) or you'll
see `Failed to open /dev/videoN: Operation not permitted` from `v4l2-ctl`, and the
`ffmpeg` backend will silently read 0 bytes per frame -- `gs_sdk`'s
`FastCamera.connect()` redirects ffmpeg's own stderr to `/dev/null`, so the real
"couldn't open device" error never surfaces; the node just logs a confusing `cannot
reshape array of size 0 into shape (H,W,3)` instead.

## Camera not found / wrong device picked

`gs_sdk` finds the sensor by scanning `/sys/class/video4linux/*/name` for a substring
match against `"GelSight Mini"` (`get_camera_id()` in `gs_device.py`). Two things to
know about this:

1. **A single physical Mini can register two `/dev/videoN` nodes with the identical
   name string** -- one is the real "Video Capture" node, the other has no capture
   formats at all (metadata/duplicate). `get_camera_id()` doesn't stop at the first
   match; it iterates every match and keeps the *last* one found in `os.listdir()`
   order, which is **not guaranteed stable** across reboots/container restarts. This
   means autodetection can non-deterministically pick the dead node.
2. That failure mode looks identical to the permission issue above (empty frames --
   ffmpeg fails to negotiate the requested raw format on the wrong node and exits,
   again with its stderr swallowed).

To check which node is actually live and force it:

```bash
v4l2-ctl --list-formats-ext -d /dev/video4   # repeat per candidate node
# the real capture node lists e.g. 'MJPG' with a Size/Interval entry matching
# raw_width/raw_height/framerate in gsmini_params.yaml; a dead node lists none
```

```bash
ros2 run gsmini_ros2 gsmini_publisher --ros-args -p device_index:=4
```
