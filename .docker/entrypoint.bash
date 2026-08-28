#!/usr/bin/env bash
set -e

source /opt/ros/${ROS_DISTRO}/setup.bash
[ -f /root/ros2_ws/install/setup.bash ] && source /root/ros2_ws/install/setup.bash

exec "$@"
