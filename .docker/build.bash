#!/usr/bin/env bash
### Build the Docker image
### Usage: build.bash [ROS_DISTRO] [BUILD_ARGS...]
set -e

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" &>/dev/null && pwd)"
REPOSITORY_DIR="$(dirname "${SCRIPT_DIR}")"

## If the current user is not in the docker group, all docker commands will be run as root
WITH_SUDO=()
if ! grep -qi /etc/group -e "docker.*${USER}"; then
    echo "[INFO] The current user '${USER}' is not detected in the docker group. All docker commands will be run as root."
    WITH_SUDO=("sudo")
fi

## Determine the name of the image to build
DOCKERHUB_USER="$("${WITH_SUDO[@]}" docker info 2>/dev/null | sed '/Username:/!d;s/.* //')"
IMAGE_NAME="${DOCKERHUB_USER:+${DOCKERHUB_USER}/}gsmini_ros2"

## Parse ROS_DISTRO (tag) and forward additional build arguments
ROS_DISTRO="humble"
if [ "${#}" -gt "0" ] && [[ "${1}" != "-"* ]]; then
    ROS_DISTRO="${1}"
    shift
fi
IMAGE_NAME+=":${ROS_DISTRO}"
BUILD_ARGS=("$@")

## Build the image
DOCKER_BUILD_CMD=(
    "${WITH_SUDO[@]}"
    docker build
    --file "${SCRIPT_DIR}/Dockerfile"
    --build-arg "ROS_DISTRO=${ROS_DISTRO}"
    --tag "${IMAGE_NAME}"
    "${BUILD_ARGS[@]}"
    "${REPOSITORY_DIR}"
)
printf "\033[1;90m[TRACE] "
printf "%q " "${DOCKER_BUILD_CMD[@]}"
printf "\033[0m\n"
exec "${DOCKER_BUILD_CMD[@]}"
