package materia.robot.manipulation;

import materia.kinematics.KinematicStatus;
import materia.spatial.Transform3;

/** Outcome of one `Manipulator` IK solve; never thrown for non-convergence. */
class IKResult {
  public final q:Array<Float>;
  /** Why the solver stopped (see `materia.kinematics.KinematicStatus`). */
  public final status:KinematicStatus;
  /** World pose of the robot's root after a solve that moved the base (`IkOptions.movingBase`); null otherwise. */
  public final rootPose:Null<Transform3>;

  public function new(public final converged:Bool,
      q:Array<Float>,
      public final positionError:Float,
      public final orientationError:Float,
      public final iterations:Int,
      status:KinematicStatus,
      ?rootPose:Transform3) {
    this.q = q.copy();
    this.status = status;
    this.rootPose = rootPose;
  }
}
