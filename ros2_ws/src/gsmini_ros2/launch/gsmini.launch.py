import os

from ament_index_python.packages import get_package_share_directory
from launch import LaunchDescription
from launch.actions import DeclareLaunchArgument
from launch.substitutions import LaunchConfiguration
from launch_ros.actions import Node

# Defaults mirror config/gsmini_params.yaml -- kept in sync by hand since launch
# arguments need string defaults declared here regardless of the YAML file.
_ARGS = (
    ("backend", "ffmpeg"),
    ("device_name", "GelSight Mini"),
    ("device_index", "-1"),
    ("raw_width", "3280"),
    ("raw_height", "2464"),
    ("framerate", "25"),
    ("output_width", "320"),
    ("output_height", "240"),
    ("frame_id", "gsmini"),
    ("topic", "image_raw"),
)


def generate_launch_description():
    default_params = os.path.join(
        get_package_share_directory("gsmini_ros2"), "config", "gsmini_params.yaml"
    )

    declare_args = [
        DeclareLaunchArgument(name, default_value=default) for name, default in _ARGS
    ]
    overrides = {name: LaunchConfiguration(name) for name, _ in _ARGS}

    return LaunchDescription(
        [
            *declare_args,
            Node(
                package="gsmini_ros2",
                executable="gsmini_publisher",
                name="gsmini_publisher",
                output="screen",
                # default_params supplies the base values; overrides (same defaults as
                # the YAML, see _ARGS above) let `ros2 launch gsmini_ros2
                # gsmini.launch.py output_width:=80 output_height:=60` work directly.
                parameters=[default_params, overrides],
            ),
        ]
    )
