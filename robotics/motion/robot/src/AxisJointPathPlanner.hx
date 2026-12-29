package materia.motion.robot;

import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;

/** Exact affine logical-axis mapping, including motor scales and coupled followers. */
class AxisJointPathPlanner implements JointPathPlanner {
  public function new(public final solver:AxisKinematics) {
    if (solver == null) throw "Axis path planner requires axis kinematics";
  }
  public function withConfiguration(configuration:materia.motion
    .kinematics.SixAxisConfiguration):JointPathPlanner throw "Configuration pin requires a labelled six-axis geometric backend";
  public function withSolver(worker:KinematicsSolver):JointPathPlanner {
    if (!(worker is AxisKinematics)) throw "Axis planner worker requires axis kinematics";
    return AxisJointPathPlanner(worker);
  }
  public function allowsFreeStart():Bool return false;
  public function retreatTarget():Null<Array<Float>> return null;
  public function checkPathClearance(path:JointPathSamples, tolerance:Array<Float>):Bool return false;
  public function checkMotion(trajectory:materia.motion
    .trajectory.Trajectory):Null<materia.robot.manipulation.ClearanceViolation> return null;
  public function proveMotion(trajectory:materia.motion.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof> return null;
  public function clearanceWorld():Null<materia.robot.manipulation.ClearanceWorld> return null;
  public function plan(path:PosePath,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<materia.robot.manipulation.ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<materia.robot.manipulation.ClearanceViolation>):JointPathSamples {
    if (path == null || request == null
      || request.distances.length < 2 || request.distances[0] != 0 || request.distances[request.distances.length - 1]
      != path.length()) {
      throw "Axis path request must span its complete authored path";
    }
    final provider = PosePathRefinement(path);
    final positions:Array<Array<Float>> = [];
    final first:Array<Array<Float>> = [];
    final second:Array<Array<Float>> = [];
    final before:Array<Array<Float>> = [];
    var previous = request.startQ;
    for (i in 0...request.distances.length) {
      final task = provider.at(request.distances[i]);
      if (!StructuredJointPathPlanner.sameFreedom(task.freedom, request.freedoms[i]) || PoseMath.distance(task.pose,
        request.poses[i]) > request.tolerance.position || ToolFreedom.orientationError(task.pose,
        request.poses[i],
        task.freedom) > request.tolerance.orientation) {
        throw 'Axis path request differs from authored geometry or freedom at sample $i';
      }
      final q = i == 0 ? request.startQ.copy() : solver.solvePose(task.pose, previous, request.tolerance, task.freedom);
      if (q == null || PoseMath.distance(solver.forward(q),
        task.pose) > request.tolerance.position || ToolFreedom.orientationError(solver.forward(q),
        task.pose,
        task.freedom) > request.tolerance.orientation || solver.solvePose(task.pose,
        q,
        request.tolerance,
        task.freedom) == null) {
        throw 'Axis path is unreachable at sample $i, distance ${request.distances[i]}';
      }
      // A measured start may differ from the authored pose within task tolerance.
      // Validate its own affine mapping in logical metres, including rotary motor scales.
      final exact = solver.solvePose(solver.forward(q),
        q,
        request.tolerance,
        materia.motion.path.OrientationPolicy.Interpolated);
      if (exact == null) throw 'Axis path start violates joint mapping at sample $i';
      for (axis in [solver.x, solver.y, solver.z]) {
        for (slot in 0...axis.jointIndices.length) {
          final joint = axis.jointIndices[slot];
          if (Math.abs(q[joint] - exact[joint]) / Math.abs(axis.jointScale(slot))
            > request.tolerance.position) {
            throw 'Axis path start violates joint mapping at sample $i';
          }
        }
      }
      // The map is exact and affine: one solution per pose, nothing to jump between, however far the samples are.
      final jointState = q;
      function map(values:Array<Float>):Array<Float> {
        final mapped = solver.solveDifferential(jointState,
          Twist6(values[0], values[1], values[2], values[3], values[4], values[5]),
          null,
          task.freedom);
        if (mapped == null) throw 'Axis path derivatives are unreachable at sample $i';
        return mapped;
      }
      positions.push(q);
      first.push(map(task.velocity));
      second.push(map(task.acceleration));
      before.push(map(task.accelerationBefore));
      previous = q;
    }
    return JointPathSamples(request.distances,
      positions,
      first,
      second,
      before,
      materia.motion.planner.PathPieceMetadata.of(path, request.distances));
  }
}
