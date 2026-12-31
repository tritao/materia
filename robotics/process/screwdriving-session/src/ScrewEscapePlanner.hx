package materia.process.screwdriving.session;

import materia.collision.CollisionWorld;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.planner.MotionPlan;
import materia.motion.planner.MotionPlanner;
import materia.motion.planner.PlannerSpace;
import materia.motion.planner.RrtConnect;
import materia.spatial.Transform3;

typedef ScrewEscapeMargin = {
  var first:Int;
  var second:Int;
  var margin:Float;
  var air:Float;
  var contact:Float;
}

/** Withdraw with measured tool orientation, then restore normal travel clearance and orientation. */
class ScrewEscapePlanner implements MotionPlanner {
  final solver:KinematicsSolver;
  final margins:Array<ScrewEscapeMargin>;

  public function new(final escape:PlannerSpace,
      final normal:PlannerSpace,
      solver:KinematicsSolver,
      final world:CollisionWorld,
      margins:Array<ScrewEscapeMargin>) {
    this.solver = solver.fork();
    this.margins = margins.copy();
  }

  public function plan(start:Array<Float>, goal:Array<Float>):MotionPlan {
    final began = std.time.Clock.unixTime();
    final problem = normal.invalid(goal);
    var checkSeconds = std.time.Clock.unixTime() - began;
    if (problem != null) return failed('retreat has no normal clearance: $problem', began);
    final startProblem = escapeInvalid(start);
    if (startProblem != null) return failed('retreat starts without identified escape clearance: $startProblem', began);
    final from = solver.forward(start);
    final to = solver.forward(goal);
    final dx = to.x - from.x;
    final dy = to.y - from.y;
    final dz = to.z - from.z;
    var count = Math.ceil(Math.sqrt(dx * dx + dy * dy + dz * dz) / 0.001);
    if (count < 1) count = 1;
    final path = [start.copy()];
    final edges:Array<Float> = [];
    var previous = start.copy();
    final tolerance = IkTolerance(0.00005, 0.001, 300, 0.03);
    for (i in 1...count + 1) {
      final t = i / count;
      final target = Transform3(from.x + dx * t, from.y + dy * t, from.z + dz * t, from.qx, from.qy, from.qz,
        from.qw);
      final next = solver.solvePose(target, previous, tolerance);
      if (next == null) return failed('withdrawal is unreachable at sample $i of $count', began);
      final checkBegan = std.time.Clock.unixTime();
      final invalid = escapeInvalid(next);
      checkSeconds += std.time.Clock.unixTime() - checkBegan;
      if (invalid != null) return failed('withdrawal sample $i of $count: $invalid', began);
      for (value in previous) edges.push(value);
      for (value in next) edges.push(value);
      path.push(next);
      previous = next;
    }
    final edgesBegan = std.time.Clock.unixTime();
    final checked = escapeEdgesClear(edges, count);
    checkSeconds += std.time.Clock.unixTime() - edgesBegan;
    for (i in 0...checked.length) {
      if (!checked[i]) {
        return failed('withdrawal edge ${i+1} of $count could not be certified',
          began);
      }
    }
    final endBegan = std.time.Clock.unixTime();
    final clear = normal.invalid(previous);
    checkSeconds += std.time.Clock.unixTime() - endBegan;
    if (clear != null) return failed('withdrawal does not restore normal clearance: $clear', began);
    final finalTravel = RrtConnect(normal, 17).plan(previous, goal);
    final tail = finalTravel.waypoints;
    if (tail == null) return failed('orientation after withdrawal: ${finalTravel.failure}', began);
    for (i in 1...tail.length) path.push(tail[i]);
    return MotionPlan(path,
      "",
      finalTravel.iterations,
      path.length,
      count + finalTravel.edgeChecks,
      checkSeconds + finalTravel.checkSeconds,
      std.time.Clock.unixTime() - began);
  }

  function escapeInvalid(q:Array<Float>):Null<String> {
    enableEscapeMargins(true);
    var result:Null<String> = null;
    try {
      result = escape.invalid(q);
    } catch (error:Exception) {
      enableEscapeMargins(false);
      throw error;
    }
    enableEscapeMargins(false);
    return result;
  }

  function escapeEdgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    enableEscapeMargins(true);
    var result:Array<Bool> = [];
    try {
      result = escape.edgesClear(edges, count);
    } catch (error:Exception) {
      enableEscapeMargins(false);
      throw error;
    }
    enableEscapeMargins(false);
    return result;
  }

  function enableEscapeMargins(enabled:Bool):Void {
    for (pair in margins) {
      world.setObjectMargins(pair.first,
        pair.second,
        enabled ? pair.margin : pair.air,
        enabled ? pair.margin : pair.contact);
    }
  }

  function failed(reason:String, began:Float):MotionPlan return MotionPlan(null,
    'lost-screw $reason',
    0,
    0,
    0,
    0,
    std.time.Clock.unixTime() - began);
}
