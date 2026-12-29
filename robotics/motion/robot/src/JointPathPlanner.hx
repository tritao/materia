package materia.motion.robot;

import materia.motion.kinematics.PathRequest;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;

/** Select/refine geometry. The caller owns the returned curve and may apply process columns before timing. */
interface JointPathPlanner {
  function withConfiguration(configuration:materia.motion.kinematics.SixAxisConfiguration):JointPathPlanner;
  function withSolver(solver:materia.motion.kinematics.KinematicsSolver):JointPathPlanner;
  function allowsFreeStart():Bool;
  function retreatTarget():Null<Array<Float>>;
  function checkPathClearance(path:JointPathSamples, tolerance:Array<Float>):Bool;
  function checkMotion(trajectory:materia.motion
    .trajectory.Trajectory):Null<materia.robot.manipulation.ClearanceViolation>;
  /**
   * The conservative clearance check of a timed motion (`TrajectoryClearanceProof`), or null
   * without a clearance world. `velocity` bounds each joint's speed over the motion.
   */
  function proveMotion(trajectory:materia.motion.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof>;
  /** The clearance world the planner checks with, or null. */
  function clearanceWorld():Null<materia.robot.manipulation.ClearanceWorld>;
  function plan(path:PosePath,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<materia.robot.manipulation.ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<materia.robot.manipulation.ClearanceViolation>):JointPathSamples;
}
