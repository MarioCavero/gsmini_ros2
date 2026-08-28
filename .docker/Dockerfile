# syntax=docker/dockerfile:1
## Build context is the repo root (see build.bash) -- this file lives in .docker/.
ARG ROS_DISTRO=humble
ARG UBUNTU_VERSION=22.04

FROM ubuntu:${UBUNTU_VERSION}

ARG ROS_DISTRO
ENV ROS_DISTRO=${ROS_DISTRO} \
    DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

SHELL ["/bin/bash", "-c"]

# --- base system + locale -----------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        locales curl gnupg2 lsb-release ca-certificates software-properties-common \
    && locale-gen en_US en_US.UTF-8 && update-locale LC_ALL=en_US.UTF-8 LANG=en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

# --- ROS2 apt repository --------------------------------------------------------------
RUN curl -sSL https://raw.githubusercontent.com/ros/rosdistro/master/ros.key \
        -o /usr/share/keyrings/ros-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/ros-archive-keyring.gpg] http://packages.ros.org/ros2/ubuntu $(lsb_release -cs) main" \
        > /etc/apt/sources.list.d/ros2.list

# --- ROS2 + rviz2 + cv_bridge + build tooling + camera/streaming deps ----------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        ros-${ROS_DISTRO}-ros-base \
        ros-${ROS_DISTRO}-rviz2 \
        ros-${ROS_DISTRO}-cv-bridge \
        ros-${ROS_DISTRO}-image-transport \
        python3-colcon-common-extensions \
        python3-pip \
        python3-numpy \
        git \
        ffmpeg \
        v4l-utils \
        libgl1-mesa-dri \
        mesa-utils \
    && rm -rf /var/lib/apt/lists/*

# gs_sdk (https://github.com/joehjhuang/gs_sdk, GPLv3) only needed for its gs_device
# module (Camera/FastCamera streaming classes) here -- install with --no-deps to skip
# its full install_requires (torch, matplotlib, nanogui, ...) which this node never
# imports.
RUN pip3 install --no-cache-dir --no-deps "git+https://github.com/joehjhuang/gs_sdk.git" \
    && pip3 install --no-cache-dir ffmpeg-python PyYAML

# --- ROS2 workspace ---------------------------------------------------------------
ENV WS_PATH=/root/ros2_ws
WORKDIR ${WS_PATH}
COPY ros2_ws/src ./src

RUN source /opt/ros/${ROS_DISTRO}/setup.bash \
    && colcon build --symlink-install

COPY rviz /root/rviz

# --- entrypoint ---------------------------------------------------------------
# Sourced both by `docker run` (via ENTRYPOINT below) and by `docker exec ... bash`
# (join.bash) -- the latter bypasses ENTRYPOINT entirely, so it's also appended to
# ~/.bashrc. `source /entrypoint.bash --` sets $1="--" inside the sourced script, so
# its trailing `exec "${@}"` becomes the no-op `exec --` instead of trying (and
# failing) to exec a literal "bash" command from within an already-running shell.
COPY .docker/entrypoint.bash /entrypoint.bash
RUN chmod +x /entrypoint.bash \
    && echo 'source /entrypoint.bash --' >> /root/.bashrc

ENTRYPOINT ["/entrypoint.bash"]
CMD ["bash"]
