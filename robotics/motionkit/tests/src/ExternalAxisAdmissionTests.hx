import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import spatialkit.Transform3;

/** Stop admission is derived from the counter cell, not an example margin. */
class ExternalAxisAdmissionTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(value:Float, expected:Float, message:String, tolerance:Float):Void check(Math.abs(value
    - expected) <= tolerance,
    message);

  public static function main():Void {
    run();
    println("External axis admission passed");
  }

  public static function run():Void {
    final model = RobotModel("counter-stop");
    final root = model.addLink(Link("base"));
    final carriage = model.addLink(Link("carriage"));
    final track = model.addJoint(Joint("track", JointType.Prismatic, root, carriage));
    track.axis = [1, 0, 0];
    track.limits.lower = 0;
    track.limits.upper = 1;
    final motor = robotkit.model.Actuator("motor", 1, 10,
      robotkit.model.Transmission.SimpleTransmission(track.id, 50, 0)) {
        fullStepsPerRevolution = 200,
        microsteps = 16
      };
    model.addActuator(motor);
    final flange = model.addFrame(Frame("flange", carriage));
    final group = robotkit.manipulation.KinematicGroup(model, root.id, flange.id, null, Transform3.identity(),
      {externalAxes: ["track"]});
    final halfStep = Math.PI / (200 * 16 * 50);
    final lower = [-halfStep];
    final upper = [1 + halfStep];
    near(motionkit.robot.ExternalAxisGrid.normalizeSeed(group, lower)[0], 0, "counter cell admits lower stop", 1e-12);
    near(motionkit.robot.ExternalAxisGrid.normalizeSeed(group, upper)[0], 1, "counter cell admits upper stop", 1e-12);
    near(lower[0], -halfStep, "IK normalization preserves measured physical start", 1e-12);
    for (outside in [-halfStep * 1.01, 1 + halfStep * 1.01]) {
      var rejected = false;
      try motionkit.robot.ExternalAxisGrid.normalizeSeed(group, [outside]) catch (_:Exception) rejected = true;
      check(rejected, "external seed rejects overtravel beyond counter cell");
    }
    var rejected = false;
    try motionkit.robot.ExternalAxisGrid.describe(group, [0],
      [motionkit.robot.ExternalAxisGrid.ExternalAxisRange(0, -halfStep, 0.1, 2)]) catch (_:Exception) rejected =
      true;
    check(rejected, "counter admission never expands authored search ranges");
    motor.fullStepsPerRevolution = 0;
    rejected = false;
    try motionkit.robot.ExternalAxisGrid.normalizeSeed(group, [-halfStep]) catch (_:Exception) rejected = true;
    check(rejected, "unmodelled resolution keeps strict external seed limits");
  }
}
