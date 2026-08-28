# gsmini_ros2
This repository is still under construction and may be facing bugs. Basic usage works for 1 gelsight sensor. Still a lot of TODO's

A ROS2 Humble (`ament_python`) node that streams a GelSight Mini tactile camera and publishes
it as `sensor_msgs/Image`, packaged in a Docker image with ROS2 + RViz2 already
installed, so anyone can build the image and get it running without setting up a ROS2
environment by hand.

Camera acquisition is delegated to [gs_sdk](https://github.com/joehjhuang/gs_sdk)
(GPLv3) rather than reimplemented: its `FastCamera` class streams via an `ffmpeg`
subprocess piping raw frames off `/dev/videoN`, which holds a steady 25 Hz where a
plain OpenCV `VideoCapture` tends to drop to ~10 Hz on this sensor. `Camera` (plain
OpenCV) is also wired in as a simpler fallback backend.

This repo only depends on `gs_sdk`'s `gs_device` module (the two camera classes) --
it's installed with `pip --no-deps` so the image doesn't pull in `gs_sdk`'s full
dependency chain (`torch`, `matplotlib`, `nanogui`, ...), which is only needed for its
calibration/reconstruction tooling, not for streaming.

![til](docs/gelsight_ros2.gif)

## Layout

```
gsmini_ros2/
├── .docker/
│   ├── Dockerfile
│   ├── build.bash          # docker build helper
│   ├── run.bash            # start a new container (USB + X11 passthrough)
│   ├── join.bash           # attach another shell to an already-running container
│   ├── entrypoint.bash     # sources ROS2 + the workspace; also chained into ~/.bashrc
│   └── README.md           # full Docker usage details
├── ros2_ws/src/gsmini_ros2/
│   ├── gsmini_ros2/publisher_node.py
│   ├── launch/gsmini.launch.py
│   └── config/gsmini_params.yaml
└── rviz/gsmini.rviz       # Image display pre-wired to /image_raw
```

`.docker/` follows a `build.bash` / `run.bash` / `join.bash` convention:
`run.bash` always starts a **new** container (auto-suffixing the name `gsmini_ros2`,
`gsmini_ros2_1`, ... instead of erroring on a name conflict), and `join.bash` attaches
an additional shell to one that's already running. See `.docker/README.md` for full
usage, X11/device passthrough details, and troubleshooting.

## Build & run

```bash
./.docker/build.bash            # builds gsmini_ros2:humble
./.docker/run.bash               # start a container (plug in the GelSight Mini first)
```

From there, run the publisher and the image topic will be available. To check, run RViz.

```bash
# shell 1 (the one run.bash dropped you into)
ros2 launch gsmini_ros2 gsmini.launch.py

# shell 2
./.docker/join.bash
rviz2 
```
or...
```
rviz2 -d /root/rviz/gsmini.rviz
```

To override a parameter, the syntax depends on which command you use -- these are
not interchangeable:

```bash
# ros2 launch: bare key:=value (only for arguments the launch file declares --
# gsmini.launch.py declares all of the parameters below)
ros2 launch gsmini_ros2 gsmini.launch.py output_width:=80 output_height:=60

# ros2 run: --ros-args -p key:=value instead
ros2 run gsmini_ros2 gsmini_publisher --ros-args \
  -p output_width:=80 -p output_height:=60
```

If autodetection by device name fails inside the container (sysfs device numbering can
occasionally differ from the host's), find the right node with `v4l2-ctl
--list-devices` inside the container and force it:

```bash
ros2 run gsmini_ros2 gsmini_publisher --ros-args -p device_index:=2
```

## Parameters

See `ros2_ws/src/gsmini_ros2/config/gsmini_params.yaml`. Highlights:

| Param | Default | Notes |
|---|---|---|
| `backend` | `ffmpeg` | `ffmpeg` (`FastCamera`, steady 25Hz) or `opencv` (`Camera`, simpler, can drop frames) |
| `device_name` | `GelSight Mini` | substring match via `/sys/class/video4linux` |
| `device_index` | `-1` | override to force `/dev/videoN`, bypassing name autodetect |
| `raw_width` / `raw_height` | `3280` / `2464` | only used by the `ffmpeg` backend; must match the sensor's actual UVC mode |
| `output_width` / `output_height` | `320` / `240` | published image resolution (see the override examples above) |
| `frame_id` | `gsmini` | image header frame |
| `topic` | `image_raw` | a relative topic name resolves against the node's *namespace*, not its name -- with no namespace set, this publishes on plain `/image_raw` (not `/gsmini_publisher/image_raw`) unless you launch with `--ros-args -r __ns:=/gsmini` or remap `image_raw` explicitly |

Image encoding is always `bgr8` -- `gs_sdk` does not convert to RGB.

### QoS

The publisher uses `RELIABLE` (`KEEP_LAST`, depth 1, `VOLATILE`), so a plain `rviz2`
session -- or any other tool subscribing by browsing topics, which defaults to
`RELIABLE` -- just works out of the box with no special setup. Reliability is a hard
DDS compatibility gate, not a preference: a `RELIABLE` subscriber and a `BEST_EFFORT`
publisher are incompatible by protocol, full stop, so if you ever change this
publisher to `BEST_EFFORT` (e.g. to match some other specific consumer that requires
it), any default/ad-hoc RViz session will go back to showing the topic but no image,
logging `requesting incompatible QoS`.

At the default `320x240`/25Hz, you may occasionally see `sequence size exceeds
remaining buffer` in the logs with images still displaying fine -- this is Fast DDS's
UDP transport fragmenting the ~230KB message. You can try dropping to `output_width:=80
output_height:=60` (~14KB/frame, under the single-UDP-datagram fragmentation
threshold).

## Demo

<!-- GIFs go here -->

## Not included (yet)

- Depth/point-cloud publishing (`gs_sdk.gs_reconstruct.Reconstructor` needs a
  calibrated model + `torch`; straightforward to add as a second node/topic if needed).
- Two-sensor (stereo) launch -- run two containers/nodes with different
  `device_name`/`device_index` and remapped `topic`/namespace.

## License

[GPL-3.0-only](LICENSE) -- required by the runtime dependency on
[`gs_sdk`](https://github.com/joehjhuang/gs_sdk) (GPLv3).
