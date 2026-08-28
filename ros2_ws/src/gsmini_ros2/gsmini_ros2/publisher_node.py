"""ROS2 publisher for a GelSight Mini tactile camera, backed by gs_sdk's Camera/FastCamera.

gs_sdk (https://github.com/joehjhuang/gs_sdk) already crops/resizes to the requested
output resolution internally (`resize_crop`), so this node does no image processing of
its own -- it just wires a Camera/FastCamera instance to a ROS2 timer + publisher.
"""

import rclpy
from cv_bridge import CvBridge
from gs_sdk.gs_device import Camera, FastCamera
from rclpy.node import Node
from rclpy.qos import QoSDurabilityPolicy, QoSHistoryPolicy, QoSProfile, QoSReliabilityPolicy
from sensor_msgs.msg import Image


class GSMiniPublisher(Node):
    def __init__(self):
        super().__init__("gsmini_publisher")

        self.declare_parameter("backend", "ffmpeg")  # "ffmpeg" | "opencv"
        self.declare_parameter("device_name", "GelSight Mini")
        self.declare_parameter("device_index", -1)  # -1 = autodetect by device_name
        self.declare_parameter("raw_width", 3280)
        self.declare_parameter("raw_height", 2464)
        self.declare_parameter("framerate", 25)
        self.declare_parameter("output_width", 320)
        self.declare_parameter("output_height", 240)
        self.declare_parameter("frame_id", "gsmini")
        self.declare_parameter("topic", "image_raw")

        backend = self.get_parameter("backend").value
        device_name = self.get_parameter("device_name").value
        device_index = self.get_parameter("device_index").value
        output_width = self.get_parameter("output_width").value
        output_height = self.get_parameter("output_height").value
        self._frame_id = self.get_parameter("frame_id").value

        if backend == "ffmpeg":
            self._camera = FastCamera(
                dev_type=device_name,
                imgh=output_height,
                imgw=output_width,
                raw_imgh=self.get_parameter("raw_height").value,
                raw_imgw=self.get_parameter("raw_width").value,
                framerate=self.get_parameter("framerate").value,
            )
        elif backend == "opencv":
            self._camera = Camera(dev_type=device_name, imgh=output_height, imgw=output_width)
        else:
            raise ValueError(f"Unknown backend '{backend}', expected 'ffmpeg' or 'opencv'")

        if device_index >= 0:
            self._camera.dev_id = device_index
            if backend == "ffmpeg":
                self._camera.device = f"/dev/video{device_index}"

        self.get_logger().info(
            f"Connecting to '{device_name}' via {backend} backend "
            f"(output {output_width}x{output_height})..."
        )
        self._camera.connect()
        self.get_logger().info("Camera connected.")

        self._bridge = CvBridge()

        # RELIABLE so a plain `rviz2` (or any other tool) subscribing by browsing
        # topics -- which defaults to RELIABLE -- just works without extra setup.
        # A BEST_EFFORT publisher is incompatible with a RELIABLE subscriber by DDS
        # protocol (a hard gate, not a preference), so one of the two sides has to
        # match the other's default; at this image size/rate the RELIABLE tradeoff
        # (occasional retransmit) is a non-issue.
        qos = QoSProfile(
            reliability=QoSReliabilityPolicy.RELIABLE,
            history=QoSHistoryPolicy.KEEP_LAST,
            depth=1,
            durability=QoSDurabilityPolicy.VOLATILE,
        )
        topic = self.get_parameter("topic").value
        self._pub = self.create_publisher(Image, topic, qos)

        framerate = self.get_parameter("framerate").value
        self._timer = self.create_timer(1.0 / framerate, self._tick)

    def _tick(self):
        try:
            frame = self._camera.get_image()
        except Exception as exc:  # noqa: BLE001 - report and keep the node alive
            self.get_logger().warn(f"Failed to read frame: {exc}")
            return
        if frame is None:
            return

        msg = self._bridge.cv2_to_imgmsg(frame, encoding="bgr8")
        msg.header.stamp = self.get_clock().now().to_msg()
        msg.header.frame_id = self._frame_id
        self._pub.publish(msg)

    def destroy_node(self):
        self._camera.release()
        super().destroy_node()


def main(args=None):
    rclpy.init(args=args)
    node = GSMiniPublisher()
    try:
        rclpy.spin(node)
    except KeyboardInterrupt:
        pass
    finally:
        node.destroy_node()
        # rclpy installs its own SIGINT handler that can already call
        # context.shutdown() before this KeyboardInterrupt is even caught above --
        # shutting down an already-shut-down context raises RCLError, so guard it.
        if rclpy.ok():
            rclpy.shutdown()


if __name__ == "__main__":
    main()
