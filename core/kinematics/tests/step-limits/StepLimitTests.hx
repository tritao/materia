import materia.kinematics.JointKind;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicState;
import materia.kinematics.StepLimits;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class StepLimitTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function close(a:Float, b:Float,
      message:String):Void check(Math.isFinite(a) && Math.abs(a - b) <= 1e-10 * Math.max(1e-12, Math.abs(b)),
    message);
  public static function main():Void {
    for (distance in [1e-9, 0.001, 1.0]) {
      for (acceleration in [1e-6, 1.0, 1e12, Math.POSITIVE_INFINITY]) {
        final speed = StepLimits.brakingSpeed(acceleration, 0.01, distance);
        close(speed * 0.01 + speed * speed / (2 * acceleration),
          distance,
          "Cyclic speed satisfies travel plus braking across scales");
        final ramped = StepLimits.rampedBrakingSpeed(acceleration, 0.01, 0.0, distance);
        close(ramped * 0.005 + ramped * ramped / (2 * acceleration),
          distance,
          "Ramped speed satisfies travel plus braking across scales");
      }
    }
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base");
    final tip = builder.addBody("tip");
    builder.addJoint("slide",
      JointKind.Prismatic,
      base,
      tip,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(0, 0, 1)});
    final model = builder.build();
    final problem = KinematicProblem(model).setLimits(0, -0.1, 0.1);
    for (ramped in [false, true]) {
      for (acceleration in [0.0, Math.POSITIVE_INFINITY]) {
        final limits = StepLimits {
          velocity = [0.1],
          previousVelocity = [0.0],
          acceleration = [acceleration],
          ramped
        };
        final low = [0.0];
        final high = [0.0];
        limits.bounds(problem, KinematicState(model, [0.0]), 0.01, low, high);
        close(low[0], -0.001, "Unlimited acceleration retains the velocity lower bound");
        close(high[0], 0.001, "Unlimited acceleration retains the velocity upper bound");
        limits.bounds(problem, KinematicState(model, [0.0999]), 0.01, low, high);
        close(high[0], ramped ? 0.0002 : 0.0001, "Unlimited acceleration retains the position stop");
      }
    }
    // An endpoint inside the range is insufficient: a linear ramp may overshoot before turning.
    for (acceleration in [0.0, Math.POSITIVE_INFINITY]) {
      final limits = StepLimits {ramped = true, previousVelocity = [1.0], acceleration = [acceleration]};
      final low = [0.0];
      final high = [0.0];
      limits.bounds(problem, KinematicState(model, [0.099]), 0.01, low, high);
      final endVelocity = high[0] / 0.01;
      final turnTravel = 1.0 * 1.0 * 0.01 / (2 * (1.0 - endVelocity));
      check(turnTravel <= 0.001000000001, "Unlimited ramp constrains the interior turning point");
    }
    final invalid = StepLimits();
    invalid.previousVelocity = [Math.NaN];
    var rejected = false;
    try invalid.bounds(problem, KinematicState(model, [0.0]), 0.01, [0.0],
      [0.0]) catch (_:Exception) rejected = true;
    check(rejected, "Invalid previous velocity fails before producing QP bounds");
    println('Step limits: $checks assertions passed');
  }
}
