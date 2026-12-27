package motionkit.robot;

import motionkit.kinematics.AffineJointMap;
import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.PathRequest;
import motionkit.kinematics.RuledKinematics;
import motionkit.path.PoseMath;
import motionkit.path.PosePath;
import motionkit.path.RuledPathPrimitive;
import motionkit.planner.JointPathSamples;
import motionkit.robot.TrajectoryClearanceProof.ClearanceEvent;

/**
 * Exact station-coordinate affine mapping. Both faces and their incoming
 * derivatives stay explicit; a pose never substitutes for station B.
 */
class RuledJointPathPlanner implements JointPathPlanner {
  public final solver:RuledKinematics;
  final map:AffineJointMap;

  public function new(solver:RuledKinematics) {
    if (solver == null) throw "Ruled planner requires station kinematics";
    var affine = solver.affineMap();
    if (affine == null || affine.coordinates != RuledStations)
      throw "Ruled planner requires an exact station-coordinate map";
    this.solver = solver;
    map = affine;
  }

  public function withConfiguration(configuration:motionkit.kinematics.SixAxisConfiguration):JointPathPlanner
    throw "A wire has no six-axis arm configuration";

  public function withSolver(worker:KinematicsSolver):JointPathPlanner {
    if (!(worker is RuledKinematics)) throw "Ruled planner worker requires station kinematics";
    return new RuledJointPathPlanner(worker);
  }

  public function allowsFreeStart():Bool return false;
  public function retreatTarget():Null<Array<Float>> return null;
  public function checkPathClearance(path:JointPathSamples, tolerance:Array<Float>):Bool return false;
  public function checkMotion(trajectory:motionkit.trajectory.Trajectory):Null<robotkit.manipulation.ClearanceViolation>
    return null;
  public function proveMotion(trajectory:motionkit.trajectory.Trajectory,
      velocity:Array<Float>,
      events:Array<ClearanceEvent>,
      depthLimit:Int):Null<TrajectoryClearanceProof> return null;
  public function clearanceWorld():Null<robotkit.manipulation.ClearanceWorld> return null;

  public function plan(path:PosePath,
      request:PathRequest,
      ?pinStart:Bool,
      ?entryCheck:(Array<Float>, Array<Float>) -> Null<robotkit.manipulation.ClearanceViolation>,
      ?exitCheck:(Array<Float>) -> Null<robotkit.manipulation.ClearanceViolation>):JointPathSamples {
    if (path == null || request == null || request.distances.length < 2 || request.distances[0] != 0
      || request.distances[request.distances.length - 1] != path.length() || !PathSampler.ruled(path)) {
      throw "Ruled request must span a complete station path";
    }
    var positions:Array<Array<Float>> = [];
    var first:Array<Array<Float>> = [];
    var second:Array<Array<Float>> = [];
    var before:Array<Array<Float>> = [];
    for (i in 0...request.distances.length) {
      var distance = request.distances[i], index = path.indexAfter(distance);
      var primitive = path.primitives[index] as? RuledPathPrimitive
        ?? throw new Exception("Ruled joint path planner requires RuledPathPrimitive");
      var local = Math.max(0.0, Math.min(primitive.length(), distance - path.startOf(index)));
      var waypoint = primitive.waypointAt(local);
      if (!StructuredJointPathPlanner.sameFreedom(primitive.orientationPolicy(), request.freedoms[i])
        || PoseMath.distance(waypoint.pose, request.poses[i]) > request.tolerance.position
        || ToolFreedom.orientationError(waypoint.pose, request.poses[i], primitive.orientationPolicy())
        > request.tolerance.orientation) {
        throw 'Ruled request differs from authored pose at sample $i';
      }
      var wanted = PathSampler.stationValues(primitive.stationCoordinatesAt(local));
      var q = i == 0 ? request.startQ.copy() : map.mapCoordinates(wanted, true);
      var problem = solver.ruledProblem(q);
      if (problem != null) throw 'Ruled path sample $i: $problem';
      var pose = solver.forward(q);
      if (PoseMath.distance(pose, waypoint.pose) > request.tolerance.position
        || ToolFreedom.orientationError(pose, waypoint.pose, primitive.orientationPolicy())
        > request.tolerance.orientation
        || solver.solvePose(waypoint.pose, q, request.tolerance, primitive.orientationPolicy()) == null) {
        throw 'Ruled station path is unreachable at sample $i';
      }
      var actual = PathSampler.stationValues(solver.stationPoints(q));
      for (offset in [0, 3]) {
        var squared = 0.0;
        for (axis in offset...offset + 3) squared += (actual[axis] - wanted[axis]) * (actual[axis] - wanted[axis]);
        if (Math.sqrt(squared) > request.tolerance.position) throw 'Ruled station geometry differs at sample $i';
      }
      // The measured start must obey the map, including all driven followers.
      var exact = map.mapCoordinates(actual, true);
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
        var previous = path.primitives[index - 1] as? RuledPathPrimitive
          ?? throw new Exception("Ruled joint path planner requires RuledPathPrimitive");
        if (PathSampler.stationTurn(previous, primitive) > 1e-6)
          throw "Ruled refinement must stop at a station-rate discontinuity";
        before.push(map.mapCoordinates(PathSampler.stationValues(previous.stationSecondAt(previous.length()))));
      } else {
        before.push(second[i]);
      }
      if (i > 0) {
        var middle = (request.distances[i - 1] + distance) * 0.5;
        var span = path.primitives[path.indexAfter(middle)] as? RuledPathPrimitive
          ?? throw new Exception("Ruled joint path planner requires RuledPathPrimitive");
        if (span.stationsLinear()) {
          var failure = solver.linearSpanProblem(positions[i - 1], q);
          if (failure != null) throw 'Ruled path span $i: $failure';
        }
      }
    }
    return new JointPathSamples(request.distances, positions, first, second, before);
  }
}
