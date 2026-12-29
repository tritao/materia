package tests;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.streams.CameraImage;
import materia.robot.streams.SensorStreamSample;
import materia.robot.streams.SensorStreams;
import std.Int64;
class SensorStreamTests {
  static var assertions:Int = 0;
  static function check(value:Bool):Void {
    assertions++;
    if (!value) throw "Sensor stream contract failed";
  }
  public static function run():Int {
    assertions = 0;
    final imu = SensorFrame("imu", "imu", "base", Int64.ofInt(1), Int64.ofInt(10), [1, 2, 3]);
    final lidar = SensorFrame("scan", "lidar", "base", Int64.ofInt(2), Int64.ofInt(20), [1, 2, 3]);
    final camera = SensorFrame("camera", "camera", "base", Int64.ofInt(3), Int64.ofInt(30), [], {
      receivedTimestampNs: Int64.ofInt(40),
      linkId: "base",
      sourceClockId: "camera.clock",
      receivedClockId: "host.clock",
      image: CameraImage(4, 4, "rgb8", std.bytes.Bytes.alloc(48))
    });
    final snapshot = RobotSnapshot("robot", Int64.ofInt(1), Int64.ofInt(10), {
      positions: [0],
      velocities: [0],
      efforts: [0]
    }, 0, 0, {sensors: [
      imu,
      lidar,
      camera
    ]});
    check(snapshot.sensors.length == 1 && snapshot.sensors.get(0).sensorId == "imu");
    check(snapshot.streamSequences.length == 3);
    final world = materia.robot.world.WorldSnapshot(1, 1, Int64.ofInt(10), ["robot" => snapshot]);
    final published:RobotSnapshot = world.robot("robot") ?? throw Exception("Missing published snapshot");
    check(published.streamSequences.length == 3);
    final streams = SensorStreams();
    var received = 0;
    final subscription = streams.subscribe("camera", value -> {
      received++;
      check(value.sourceClockId == "camera.clock" && value.receivedClockId == "host.clock");
      check(Int64.compare(value.sourceTimestampNs, Int64.ofInt(30)) == 0);
    });
    streams.publish(SensorStreamSample.sensor(camera));
    check(received == 1 && streams.latestFrames().length == 1);
    streams.publish(SensorStreamSample.sensor(camera));
    check(received == 1);
    check(streams.sequences()[0].streamId == "camera");
    subscription.cancel();
    subscription.cancel();
    var latest = 0;
    final replay = streams.subscribe("*", _ -> latest++);
    check(latest == 1);
    replay.cancel();
    streams.clear();
    check(streams.latestFrames().length == 0);
    return assertions;
  }
}
