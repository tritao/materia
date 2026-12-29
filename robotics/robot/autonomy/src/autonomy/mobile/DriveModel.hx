package materia.robot.autonomy.mobile;

import materia.robot.core.JointTarget;
import materia.robot.mobile.Twist2;

/** Kinematic mapping from a planar body twist to one atomic joint target batch. */
interface DriveModel {
  function constrain(twist:Twist2):Twist2;
  /** Largest feasible magnitude of yaw rate divided by signed body speed. */
  function maxCurvature():Float;
  function targets(twist:Twist2):Array<JointTarget>;
  function createOdometry():Null<DifferentialOdometry>;
  function supportsInPlaceRotation():Bool;
}
