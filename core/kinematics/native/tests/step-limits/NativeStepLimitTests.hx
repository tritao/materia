import materia.kinematics.FrameVelocityTask;
import materia.kinematics.JointKind;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicState;
import materia.kinematics.StepLimits;
import materia.kinematics.native.DifferentialIk;
import materia.kinematics.native.NativeQpStep;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class NativeStepLimitTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Void {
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
    final task = FrameVelocityTask(model, tip);
    final problem = KinematicProblem(model).setLimits(0, -0.1, 0.1).add(task);
    final qp = NativeQpStep(1);
    for (ramped in [false, true]) {
      for (mode in 0...4) {
        final limits = StepLimits {ramped, velocity = [0.1], previousVelocity = [0.0]};
        if (mode > 0) limits.acceleration = [if (mode == 1) 0.0 else if (mode == 2) Math.POSITIVE_INFINITY else 1.0];
        task.setTwist([0.0, 0.0, -0.005, 0.0, 0.0, 0.0], 0.01);
        var step = DifferentialIk.step(problem, KinematicState(model, [0.0]), 0.01, qp, {limits: limits});
        check(!step.fallback && step.status == 0,
          "Native QP solves with absent, zero, infinite or finite acceleration");
        check(Math.isFinite(step.velocity[0]) && Math.abs(step.velocity[0] + 0.005) < 5e-8,
          "Missing acceleration retains a finite accurate differential-IK velocity");
        task.setTwist([0.0, 0.0, 0.1, 0.0, 0.0, 0.0], 0.01);
        step = DifferentialIk.step(problem, KinematicState(model, [0.0999]), 0.01, qp, {limits: limits});
        final travel = step.velocity[0] * (ramped ? 0.005 : 0.01);
        check(Math.isFinite(travel) && travel >= 0 && 0.0999 + travel <= 0.10000000001,
          "Native steps retain the position stop with unlimited acceleration");
        step = DifferentialIk.step(problem, KinematicState(model, [0.0999]), 0.01, qp, {
          limits: limits,
          gain: 1.0,
          damping: 1e-3,
          maxIterations: 0
        });
        check(step.fallback
          && Math.isFinite(step.velocity[0]) && 0.0999 + step.velocity[0] * (ramped ? 0.005 : 0.01) <= 0.10000000001,
          "A failed QP returns a finite damped step within the same travel bounds");
      }
    }
    qp.dispose();
    println('Native step limits: $checks assertions passed');
  }
}
