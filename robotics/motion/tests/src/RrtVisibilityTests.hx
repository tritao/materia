import materia.motion.planner.PlannerSpace;
import materia.motion.planner.RrtConnect;
import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.robot.JointPathTiming;
import materia.motion.testing.MotionKitTestSupport;

/** Exact planar wall and gap, independent of the planner's edge subdivision. */
private class WallGapSpace implements PlannerSpace {
  public function new() {}
  public function dimension():Int return 2;
  public function lower():Array<Float> return [-1.0, -1.0];
  public function upper():Array<Float> return [1.0, 1.0];
  public function invalid(q:Array<Float>):Null<String> return (Math.abs(q[0]) <= 0.05
    && Math.abs(q[1]) >= 0.15) ? "wall" : null;
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    final result:Array<Bool> = [];
    for (edge in 0...count) {
      final offset = edge * 4;
      final x = edges[offset];
      final y = edges[offset + 1];
      final dx = edges[offset + 2] - x;
      final dy = edges[offset + 3] - y;
      var clear = true;
      if (dx == 0) {
        if (Math.abs(x) <= 0.05) clear = Math.abs(y) < 0.15 && Math.abs(y + dy) < 0.15;
      } else {
        final a = (-0.05 - x) / dx;
        final b = (0.05 - x) / dx;
        final enter = Math.max(0.0, Math.min(a, b));
        final exit = Math.min(1.0, Math.max(a, b));
        if (enter <= exit) clear = Math.abs(y + dy * enter) < 0.15 && Math.abs(y + dy * exit) < 0.15;
      }
      result.push(clear);
    }
    return result;
  }
}

/** A thin one-dimensional barrier immediately beyond the goal tree's root. */
private class BlockedConnectionSpace implements PlannerSpace {
  public private(set) var checked:Int = 0;
  public function new() {}
  public function dimension():Int return 1;
  public function lower():Array<Float> return [-100.0];
  public function upper():Array<Float> return [100.0];
  public function invalid(q:Array<Float>):Null<String> return q[0] >= 89.75 && q[0] <= 89.85 ? "barrier" : null;
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> {
    checked += count;
    return [for (edge in 0...count) Math.max(edges[2 * edge], edges[2 * edge + 1]) < 89.75 || Math.min(edges[2 * edge],
      edges[2 * edge + 1]) > 89.85];
  }
}

class RrtVisibilityTests extends MotionKitTestSupport {
  public function new() {
    super();
  }
  public function testTimedRefinement():Void {
    final space = WallGapSpace();
    final timing = JointPathTiming([
      JointMotionRates(velocity: 2.0, acceleration: 1.8, jerk: 6.0),
      JointMotionRates(velocity: 2.0, acceleration: 1.8, jerk: 6.0)
    ]);
    final path = [[-0.8, 0.6], [-0.1, 0.05], [0.1, 0.05], [0.8, 0.5]];
    final original = timing.duration(path);
    final refinedPath = timing.refine(space, path);
    if (refinedPath == null) throw "certified bend refinement refused a clear route";
    final refined:Array<Array<Float>> = refinedPath;
    check(timing.duration(refined) < original * 0.99, "certified bend refinement reduces executed motion time");
    near(refined[0][0], -0.8, "refinement preserves the start", 0);
    near(refined[0][1], 0.6, "refinement preserves the start heading coordinate", 0);
    near(refined[refined.length - 1][0], 0.8, "refinement preserves the goal", 0);
    near(refined[refined.length - 1][1], 0.5, "refinement preserves the goal heading coordinate", 0);
    near(path[1][0], -0.1, "refinement does not mutate its caller's certificate", 0);
    near(path[1][1], 0.05, "refinement does not mutate its caller's configuration", 0);
    for (index in 1...refined.length) {
      check(space.edgesClear(refined[index - 1].concat(refined[index]), 1)[0],
        "the exact wall intersection remains clear on every refined edge");
    }
    final unrefined = timing.refine(space, path, 0);
    check(unrefined != null && timing.duration(unrefined) == original, "zero passes retain the original route time");
    var refused = false;
    try {
      timing.refine(space, [[-0.8, 0.6], [0.0, 0.5], [0.8, 0.5]]);
    } catch (_:Exception) refused = true;
    check(refused, "refinement rejects an invalid input waypoint");
    check(timing.refine(space, [[-0.8, 0.6], [0.8, 0.5]]) == null,
      "a wall-crossing edge with valid endpoints is no certificate to refine");
    near(timing.duration([[0.2, 0.3], [0.2, 0.3]]), 0.0, "a stationary route has zero duration", 0);
    refused = false;
    try {
      timing.duration([[0.2], [0.2]]);
    } catch (_:Exception) refused = true;
    check(refused, "stationary timing retains joint-dimension validation");
  }
  public function testBlockedConnection():Void {
    final space = BlockedConnectionSpace();
    final planner = RrtConnect(space, 1);
    planner.step = 0.3;
    planner.maxIterations = 1;
    final plan = planner.plan([-90.0], [90.0]);
    check(!plan.found(), "a thin barrier cannot acquire an unchecked connection");
    check(space.checked < 60,
      'a blocked connection must stop probing its unusable suffix, checked ${space.checked} edges');
  }
  public function testPoseSampling():Void {
    final angle = 0.23;
    final start = materia.spatial.Transform3(0, 0, 0, 0, 0, 0, 1);
    final end = materia.spatial.Transform3(0.003, 0, 0, Math.sin(angle / 2), 0, 0, Math.cos(angle / 2));
    final line = materia.motion.path.PoseLine(materia.motion.path.PoseWaypoint(start, 1e-4, 1e-4),
      materia.motion.path.PoseWaypoint(end, 1e-4, 1e-4),
      materia.motion.path.OrientationPolicy.Interpolated,
      0.1,
      0.08);
    final pieces = materia.motion.path.PoseSampling.pieces(line, 0.0075, 0.1);
    check(pieces >= 3, "short translation retains the tool's rotation in its selection grid");
    for (index in 0...pieces) {
      final from = line.waypointAt(line.length() * index / pieces).pose;
      final to = line.waypointAt(index + 1 == pieces ? line.length() : line.length() * (index + 1) / pieces).pose;
      check(materia.motion.path.PoseMath.angle(from, to) <= 0.1 + 1e-8, "selection samples respect angular spacing");
      check(materia.motion.path.PoseMath.distance(from, to) <= 0.0075 + 1e-8,
        "selection samples retain Cartesian spacing");
    }
    final fixed = materia.motion.path.PoseLine(line.start, line.end, materia.motion.path.OrientationPolicy.Fixed, 0.1,
      0.08);
    check(materia.motion.path.PoseSampling.pieces(fixed, 0.0075, 0.1) == 1,
      "an unused endpoint rotation does not change a fixed-orientation grid");
  }
  public function testVisibility():Void {
    final space = WallGapSpace();
    final start = [-0.8, 0.6];
    final goal = [0.8, 0.5];
    check(!space.edgesClear(start.concat(goal), 1)[0], "direct motion hits the wall");
    for (seed in [3, 11, 17]) {
      final planner = RrtConnect(space, seed);
      planner.step = 0.2;
      final plan = planner.plan(start, goal);
      final path = plan.waypoints;
      if (path == null) throw 'Visibility fixture has no path: ${plan.failure}';
      check(path[0].join(",") == start.join(",") && path[path.length - 1].join(",") == goal.join(","),
        "simplification preserves commanded endpoints");
      for (i in 1...path.length) {
        check(space.edgesClear(path[i - 1].concat(path[i]), 1)[0],
          "retained edge clears the wall");
      }
      for (i in 0...path.length - 2) {
        for (j in i + 2...path.length) {
          check(!space.edgesClear(path[i].concat(path[j]),
            1)[0],
            "no unnecessary intermediate stop remains");
        }
      }
      final rawPlanner = RrtConnect(space, seed) {step = 0.2, visibilityCheckLimit = 0};
      final raw = rawPlanner.plan(start, goal);
      final boundedPlanner = RrtConnect(space, seed) {step = 0.2, visibilityCheckLimit = 1};
      final bounded = boundedPlanner.plan(start, goal);
      final boundedPath = bounded.waypoints;
      if (boundedPath == null) throw "Bounded simplification lost its valid path";
      check(bounded.edgeChecks - raw.edgeChecks <= 1, "visibility work respects its collision-check budget");
      for (i in 1...boundedPath.length) {
        check(space.edgesClear(boundedPath[i - 1].concat(boundedPath[i]), 1)[0],
          "budget exhaustion preserves certified edges");
      }
    }
  }

  public function testJointPathTiming():Void {
    final timing = JointPathTiming([
      JointMotionRates(velocity: 0.7, acceleration: 2.0, jerk: 20.0),
      JointMotionRates(velocity: 1.2, acceleration: 3.0, jerk: 40.0)
    ]);
    final motion = timing.trajectory([[0.0, 0.0], [1.0, 0.0], [1.0, 1.0]]);
    final duration = motion.durationSeconds();
    final bound = timing.lowerBound([0.0, 0.0], [1.0, 1.0]);
    check(bound > 1.0 / 0.7 && bound <= duration, "independent joint timing bounds a certified detour");
    near(bound, timing.lowerBound([1.0, 1.0], [0.0, 0.0]), "rest-to-rest bound is symmetric", 1e-8);
    near(timing.lowerBound([0.0, 0.0], [0.0, 0.0]), 0.0, "a stationary path has zero lower bound", 1e-8);
    check(duration > 1.0 / 0.7 + 1.0 / 1.2, "timing includes acceleration and stops, not just distance over speed");
    final corner = motion.evaluate(timing.duration([[0.0, 0.0], [1.0, 0.0]]));
    near(corner.positions[0], 1.0, "the first certified edge ends at the corner", 1e-8);
    near(corner.positions[1], 0.0, "the second edge starts at the same corner", 1e-8);
    for (velocity in corner.velocities) near(velocity, 0.0, "the corner is a rest-to-rest stop", 1e-8);
    for (sample in 0...101) {
      final state = motion.evaluate(duration * sample / 100);
      check(Math.abs(state.positions[1]) < 1e-8 || Math.abs(state.positions[0] - 1.0) < 1e-8,
        "the timed path follows its certified edges without cutting the corner");
      check(Math.abs(state.velocities[0]) <= 0.7 + 1e-8 && Math.abs(state.velocities[1]) <= 1.2 + 1e-8,
        "timing respects each joint's velocity ceiling");
    }
    final end = motion.evaluate(duration);
    for (position in end.positions) near(position, 1.0, "the timed path reaches its endpoint", 1e-8);
    for (velocity in end.velocities) near(velocity, 0.0, "the endpoint is stopped", 1e-8);
    motion.dispose();
    // Unequal signed displacements and unequal limits distinguish phase
    // synchronization from merely arriving at the same time.
    final diagonal = timing.trajectory([[0.25, -0.75], [1.25, -2.75]]);
    for (sample in 0...101) {
      final state = diagonal.evaluate(diagonal.durationSeconds() * sample / 100);
      near(2 * (state.positions[0] - 0.25) + state.positions[1] + 0.75,
        0.0,
        "the timed diagonal remains on its certified straight edge",
        1e-8);
      near(2 * state.velocities[0] + state.velocities[1],
        0.0,
        "joints follow the same scaled phase rather than independent time profiles",
        1e-8);
      check(Math.abs(state.velocities[0]) <= 0.7 + 1e-8 && Math.abs(state.velocities[1]) <= 1.2 + 1e-8
        && Math.abs(state.accelerations[0]) <= 2.0 + 1e-8 && Math.abs(state.accelerations[1]) <= 3.0 + 1e-8
        && Math.abs(state.jerks[0]) <= 20.0 + 1e-8 && Math.abs(state.jerks[1]) <= 40.0 + 1e-8,
        "phase timing respects each joint's velocity, acceleration and jerk limits");
    }
    diagonal.dispose();
  }
}
