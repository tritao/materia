package materia.motion.robot;

import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.RuledKinematics;
import materia.motion.path.PoseMath;
import materia.motion.path.PosePath;
import materia.motion.path.RuledPathPrimitive;
import materia.motion.planner.JointPathSamples;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;

/**
 * Exact station-coordinate affine mapping. Both faces and their incoming
 * derivatives stay explicit; a pose never substitutes for station B.
 */
class RuledJointPathPlanner implements JointPathPlanner {
  final map:AffineJointMap;

  public function new(public final solver:RuledKinematics) {
    if (solver == null) throw "Ruled planner requires station kinematics";
    final affine = solver.affineMap();
    if (affine == null || affine.coordinates != RuledStations)
      throw "Ruled planner requires an exact station-coordinate map";
    map = affine;
  }

  public function withConfiguration(configuration:materia.motion.kinematics.SixAxisConfiguration):JointPathPlanner
    throw "A wire has no six-axis arm configuration";

  public function withSolver(worker:KinematicsSolver):JointPathPlanner {
    if (!(worker is RuledKinematics)) throw "Ruled planner worker requires station kinematics";
    return RuledJointPathPlanner(worker);
  }

  public function allowsFreeStart():Bool return false;
  public function retreatTarget():Null<Array<Float>> return null;
  public function checkPathClearance(path:JointPathSamples, tolerance:Array<Float>):Bool return false;
  public function checkMotion(trajectory:materia.motion
    .trajectory.Trajectory):Null<materia.robot.manipulation.ClearanceViolation>
    return null;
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
    if (path == null || request == null || request.distances.length < 2 || request.distances[0] != 0
      || request.distances[request.distances.length - 1] != path.length() || !PathSampler.ruled(path)) {
      throw "Ruled request must span a complete station path";
    }
    final positions:Array<Array<Float>> = [];
    final first:Array<Array<Float>> = [];
    final second:Array<Array<Float>> = [];
    final before:Array<Array<Float>> = [];
    for (i in 0...request.distances.length) {
      final distance = request.distances[i];
      final index = path.indexAfter(distance);
      final primitive = path.primitives[index] as? RuledPathPrimitive
        ?? throw Exception("Ruled joint path planner requires RuledPathPrimitive");
      final local = Math.max(0.0, Math.min(primitive.length(), distance - path.startOf(index)));
      final waypoint = primitive.waypointAt(local);
      if (!StructuredJointPathPlanner.sameFreedom(primitive.orientationPolicy(), request.freedoms[i])
        || PoseMath.distance(waypoint.pose, request.poses[i]) > request.tolerance.position
        || ToolFreedom.orientationError(waypoint.pose, request.poses[i], primitive.orientationPolicy())
        > request.tolerance.orientation) {
        throw 'Ruled request differs from authored pose at sample $i';
      }
      final wanted = PathSampler.stationValues(primitive.stationCoordinatesAt(local));
      final q = i == 0 ? request.startQ.copy() : map.mapCoordinates(wanted, true);
      final problem = solver.ruledProblem(q);
      if (problem != null) throw 'Ruled path sample $i: $problem';
      final pose = solver.forward(q);
      if (PoseMath.distance(pose, waypoint.pose) > request.tolerance.position
        || ToolFreedom.orientationError(pose, waypoint.pose, primitive.orientationPolicy())
        > request.tolerance.orientation
        || solver.solvePose(waypoint.pose, q, request.tolerance, primitive.orientationPolicy()) == null) {
        throw 'Ruled station path is unreachable at sample $i';
      }
      final actual = PathSampler.stationValues(solver.stationPoints(q));
      for (offset in [0, 3]) {
        var squared = 0.0;
        for (axis in offset...offset + 3) squared += (actual[axis] - wanted[axis]) * (actual[axis] - wanted[axis]);
        if (Math.sqrt(squared) > request.tolerance.position) throw 'Ruled station geometry differs at sample $i';
      }
      // The measured start must obey the map, including all driven followers.
      final exact = map.mapCoordinates(actual, true);
      for (joint in 0...q.length) {
        var scale = 0.0;
        for (column in map.columns) scale += Math.abs(column[joint]);
        if (Math.abs(q[joint] - exact[joint]) > request.tolerance.position * scale + 1e-9)
          throw 'Ruled start violates joint mapping at sample $i';
      }
      positions.push(q);
      first.push(map.mapCoordinates(PathSampler.stationValues(primitive.stationRatesAt(local))));
      second.push(map.mapCoordinates(PathSampler.stationValues(primitive.stationSecondAt(local))));
      if (index > 0 && local == 0) {
        final previous = path.primitives[index - 1] as? RuledPathPrimitive
          ?? throw Exception("Ruled joint path planner requires RuledPathPrimitive");
        if (PathSampler.stationTurn(previous, primitive) > 1e-6)
          throw "Ruled refinement must stop at a station-rate discontinuity";
        before.push(map.mapCoordinates(PathSampler.stationValues(previous.stationSecondAt(previous.length()))));
      } else {
        before.push(second[i]);
      }
      if (i > 0) {
        final middle = (request.distances[i - 1] + distance) * 0.5;
        final span = path.primitives[path.indexAfter(middle)] as? RuledPathPrimitive
          ?? throw Exception("Ruled joint path planner requires RuledPathPrimitive");
        if (span.stationsLinear()) {
          final failure = solver.linearSpanProblem(positions[i - 1], q);
          if (failure != null) throw 'Ruled path span $i: $failure';
        }
      }
    }
    return JointPathSamples(request.distances, positions, first, second, before);
  }
}
