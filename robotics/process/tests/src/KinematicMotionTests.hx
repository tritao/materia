import materia.process.screwdriving.simulation.KinematicScrewdrivingMotion;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class KinematicMotionTests {
  static function point(x:Float):Transform3 return Transform3.from(Vec3(x, 0, 0), Quat.identity());

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  public static function run():Void {
    var pose = point(0);
    var plans = 0;
    var writes = 0;
    final motion = KinematicScrewdrivingMotion(() -> pose, (next, dt) -> {
      pose = next;
      writes++;
    }, 1, 0.1, target -> {
      plans++;
      if (target.x > 2) throw "Fixture planner refused target";
    });
    motion.move(point(1), false);
    for (_ in 0...10) motion.update(0.1);
    // Planning runs on each requested move, independently of playback ticks.
    check(plans == 1 && writes == 10 && Math.abs(pose.x - 1) < 1e-9,
      "Playback must use the planned move without replanning every tick");
    motion.update(0.1);
    check(motion.completed(), "Planning motion must acknowledge its final pose");
    var refused = false;
    try motion.move(point(3), false) catch (_:Exception) refused = true;
    check(refused && Math.abs(pose.x - 1) < 1e-9, "A refused target must not move the pose owner");
    motion.move(point(1.5), true);
    motion.update(0.1);
    motion.stop();
    final stopped = pose.x;
    motion.update(0.1);
    check(motion.stopped() && pose.x == stopped, "Controlled planning stop must preserve the accepted pose");
    final faulted = KinematicScrewdrivingMotion(() -> point(0), (_, _) -> {
      throw "Collision owner refused sample";
    }, 1, 1);
    faulted.move(point(1), false);
    faulted.update(0.1);
    check(faulted.failure() == "Collision owner refused sample" && !faulted.completed() && !faulted.stopped(),
      "A pose-owner refusal must remain a fault, never successful motion or rest");
    final calibrated = KinematicScrewdrivingMotion(() -> Transform3.from(Vec3(0, 0, 0),
      Quat.fromAxisAngle(Vec3(0, 0, 1), 0.00002)), (_, _) -> {}, 1, 1, null, 0.00005);
    calibrated.move(point(1), true);
    var rotated = false;
    try calibrated.move(Transform3.from(Vec3(1, 0, 0), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.001)), true)
    catch (_:Exception) rotated = true;
    check(rotated, "Measured IK attitude tolerance must not admit an intentional orientation change");
    switch materia.process.screwdriving.openprotocol.OpenProtocolClient.tryConnect("127.0.0.1", 4545, 0) {
      case Err(InvalidConfig(_)):
      case other: throw 'expected InvalidConfig from OpenProtocolClient.tryConnect, got $other';
    }
    switch materia.process.modbus.ModbusTcpClient.tryConnect("127.0.0.1", 502, 0) {
      case Err(InvalidConfig(_)):
      case other: throw 'expected InvalidConfig from ModbusTcpClient.tryConnect, got $other';
    }
    println("Kinematic screwdriving motion: move qualification, attitude guard and fault latching passed.");
  }
}
