#!/usr/bin/env bash
### Run a new Docker container (does not reuse an existing one -- see join.bash for that)
### Usage: run.bash [-v HOST_DIR:DOCKER_DIR:OPTIONS] [-e ENV=VALUE] [TAG] [CMD]
set -e

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" &>/dev/null && pwd)"
REPOSITORY_DIR="$(dirname "${SCRIPT_DIR}")"

## If the current user is not in the docker group, all docker commands will be run as root
WITH_SUDO=()
if ! grep -qi /etc/group -e "docker.*${USER}"; then
    echo "[INFO] The current user '${USER}' is not detected in the docker group. All docker commands will be run as root."
    WITH_SUDO=("sudo")
fi

## Options for running the container
DOCKER_RUN_OPTS=(
    --interactive
    --tty
    --rm
    --network host
    --ipc host
    # The /dev:/dev bind mount below only gives filesystem *visibility* into
    # /dev/video* -- Docker's default device-cgroup policy still blocks the actual
    # open() syscall on them (even for root) unless explicitly granted. This allows
    # any video4linux char device (major 81), present now or hot-plugged later,
    # rather than pinning specific /dev/videoN minors that can shift across reboots.
    --device-cgroup-rule "c 81:* rmw"
)
# Flag to enable GUI (X11), for rviz2
WITH_GUI="${WITH_GUI:-true}"
# Volumes to mount inside the container
DOCKER_VOLUMES=(
    "/etc/localtime:/etc/localtime:ro"
    "/etc/timezone:/etc/timezone:ro"
    # Hot-pluggable USB camera devices
    "/dev:/dev"
    # Needed for gs_sdk's by-name device autodetection
    "/sys/class/video4linux:/sys/class/video4linux:ro"
    # Live-mounted (not baked into the image) so editing the .rviz config on the host
    # takes effect on the next `rviz2 -d /root/rviz/gsmini.rviz` without a rebuild
    "${REPOSITORY_DIR}/rviz:/root/rviz:ro"
)
DOCKER_ENVIRON=(
    ROS_DOMAIN_ID="${ROS_DOMAIN_ID:-"0"}"
)

## Determine the name of the image to run (tag resolved further down)
DOCKERHUB_USER="$("${WITH_SUDO[@]}" docker info 2>/dev/null | sed '/Username:/!d;s/.* //')"
IMAGE_NAME="${DOCKERHUB_USER:+${DOCKERHUB_USER}/}gsmini_ros2"

## Generate a unique container name (never collides with an already-running container)
## Derived from the untagged image name so it stays "gsmini_ros2[N]" regardless of tag.
CONTAINER_NAME="${IMAGE_NAME##*/}"
CONTAINER_NAME="${CONTAINER_NAME//[^a-zA-Z0-9]/_}"
ALL_CONTAINER_NAMES=$("${WITH_SUDO[@]}" docker container list --all --format "{{.Names}}")
if echo "${ALL_CONTAINER_NAMES}" | grep -qi "${CONTAINER_NAME}"; then
    ID=1
    while echo "${ALL_CONTAINER_NAMES}" | grep -qi "${CONTAINER_NAME}${ID}"; do
        ID=$((ID + 1))
    done
    CONTAINER_NAME="${CONTAINER_NAME}${ID}"
fi
DOCKER_RUN_OPTS+=("--name" "${CONTAINER_NAME}")

## Parse volumes and environment variables from command line
while getopts ":v:e:" opt; do
    case "${opt}" in
        v) DOCKER_VOLUMES+=("${OPTARG}") ;;
        e) DOCKER_ENVIRON+=("${OPTARG}") ;;
        *)
            echo >&2 "Usage: ${0} [-v HOST_DIR:DOCKER_DIR:OPTIONS] [-e ENV=VALUE] [TAG] [CMD]"
            exit 2
            ;;
    esac
done
shift "$((OPTIND - 1))"

## Parse TAG (ROS distro) and forward CMD arguments.
## Defaults to "humble" -- the same default build.bash produces -- since an untagged
## `docker run` falls back to ":latest", which this image never builds as.
if [ "${#}" -gt "0" ] && [[ $("${WITH_SUDO[@]}" docker images --format "{{.Tag}}" "${IMAGE_NAME}") =~ (^|[[:space:]])${1}($|[[:space:]]) ]]; then
    IMAGE_NAME+=":${1}"
    shift
else
    IMAGE_NAME+=":humble"
fi
CMD=("$@")

## GUI (X11), for running rviz2 manually inside the container
if [[ "${WITH_GUI,,}" = true ]]; then
    if [[ -n "${DISPLAY}" ]]; then
        XAUTH="${TMPDIR:-"/tmp"}/xauth_docker_gsmini_ros2_${USER}"
        touch "${XAUTH}"
        chmod a+r "${XAUTH}"
        XAUTH_LIST=$(xauth nlist "${DISPLAY}" 2>/dev/null || true)
        if [ -n "${XAUTH_LIST}" ]; then
            echo "${XAUTH_LIST}" | sed -e 's/^..../ffff/' | xauth -f "${XAUTH}" nmerge -
        fi
        DOCKER_VOLUMES+=(
            "${XAUTH}:${XAUTH}"
            "/tmp/.X11-unix:/tmp/.X11-unix"
        )
        DOCKER_ENVIRON+=(
            DISPLAY="${DISPLAY}"
            XAUTHORITY="${XAUTH}"
        )
    else
        echo >&2 -e "\033[1;33m[WARNING] DISPLAY variable is not set. rviz2 will not be usable in the container.\033[0m"
    fi
fi

## Group access to /dev/video*.
## --group-add resolves a *name* against the container image's own /etc/group, not
## the host's -- Ubuntu 22.04 base doesn't define every group the host has (e.g. no
## "render" at all, see below), and even where a name exists in both, what the kernel
## actually checks against the device inode is the numeric GID, which can differ. So
## resolve the host's GID and pass that number directly -- --group-add accepts a
## numeric GID even with no matching name inside the container.
VIDEO_GID="$(getent group video | cut -d: -f3)"
if [[ -n "${VIDEO_GID}" ]]; then
    DOCKER_RUN_OPTS+=("--group-add" "${VIDEO_GID}")
fi

## GPU passthrough for rviz2 (falls back to software rendering (llvmpipe) without
## this, which is slower and has been observed to segfault Ogre/Qt on SIGINT/exit)
if [[ -e /dev/dri ]]; then
    DOCKER_RUN_OPTS+=("--device=/dev/dri:/dev/dri")
    RENDER_GID="$(getent group render | cut -d: -f3)"
    if [[ -n "${RENDER_GID}" ]]; then
        DOCKER_RUN_OPTS+=("--group-add" "${RENDER_GID}")
    fi
fi

## Run the container
VOL_ARGS=()
for vol in "${DOCKER_VOLUMES[@]}"; do
    VOL_ARGS+=("--volume" "${vol}")
done
ENV_ARGS=()
for env_var in "${DOCKER_ENVIRON[@]}"; do
    ENV_ARGS+=("--env" "${env_var}")
done
DOCKER_RUN_CMD=(
    "${WITH_SUDO[@]}"
    docker run
    "${DOCKER_RUN_OPTS[@]}"
    "${VOL_ARGS[@]}"
    "${ENV_ARGS[@]}"
    "${IMAGE_NAME}"
    "${CMD[@]}"
)
printf "\033[1;90m[TRACE] "
printf "%q " "${DOCKER_RUN_CMD[@]}"
printf "\033[0m\n"
exec "${DOCKER_RUN_CMD[@]}"
