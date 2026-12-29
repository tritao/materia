import TrajectoryCore;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.kinematics.ModelBodies;
import materia.collision.native.NativeCollisionWorld;
import materia.kinematics.JointKind;
import materia.kinematics.KinematicModelBuilder;
import materia.kinematics.KinematicState;
import materia.motion.MotionOptions;
import materia.motion.planner.RrtConnect;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.CollisionPlannerSpace;
import materia.motion.robot.JointMotionPolicy.JointMotionRates;
import materia.motion.robot.StructuredJointPathPlanner;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.testing.ArmFixture;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import std.text.StringBuilder;

/** A scene of the OMPL comparison; without bounds of its own it is planned within its space's. */
private typedef BenchmarkScene = {
  final name:String;
  final space:CollisionPlannerSpace;
  final start:Array<Float>;
  final goal:Array<Float>;
  final step:Float;
  final lower:Null<Array<Float>>;
  final upper:Null<Array<Float>>;
}

private class CountingSpace implements materia.motion.planner.PlannerSpace {
  public var points = 0;
  public var edges = 0;
  public var blocked = false;
  public function new() {}
  public function dimension():Int return 1;
  public function lower():Array<Float> return [-2.0];
  public function upper():Array<Float> return [2.0];
  public function invalid(q:Array<Float>):Null<String> {
    points++;
    return q[0] > 1.0 ? "past boundary" : null;
  }
  public function edgesClear(values:Array<Float>, count:Int):Array<Bool> {
    edges += count;
    return [for (i in 0...count) !blocked && Math.max(values[2 * i], values[2 * i + 1]) <= 1.0];
  }
}

/**
 * Free-space planning (COLLISION.md CL-D7, CL7): RRT-Connect over a
 * materia-collision world through a narrow passage; start and goal in collision,
 * named; determinism from a seed; and on main's weld arm, a planned joint
 * move around a post whose timed path runs along the checked edges and
 * passes validation.
 */
class FreeSpacePlannerTests {
  static inline final D6 = 0.0823;
  static final START = [0.0, -1.5708, 1.5708, -1.5708, -1.5708, 0.0];
  static var assertions = 0;

  public static function main():Void {
    RigidCollisionQueryTests.run();
    testNarrowPassage();
    testLargeEdgeBatch();
    testExactQueryCache();
    testRouteCacheLifetime();
    testSavedRoutes();
    testTimingCache();
    testTrajectoryClockBounds();
    testRigidMotionCertificates();
    testRelativeMotionCertificates();
    testScratchRoots();
    testEndpointsInCollision();
    testEndpointRounding();
    testDeterministicFromSeed();
    testPlannedMoveThroughValidation();
    testFlyByThroughGap();
    testCompiledMotionCertificate();
    testConjunctionPlannerSpace();
    final bench = std.process.Environment.variable("PLANNER_BENCH_DIR");
    if (bench != null && bench != "") benchmark(bench);
    println('Planner tests passed ($assertions assertions)');
  }

  static function rigidMotionScene(movable:Bool = false, obstacle:Bool = false,
      follower:Bool = false):{
        space:CollisionPlannerSpace,
        world:NativeCollisionWorld,
        second:Int
      } {
    final builder = KinematicModelBuilder();
    final root = builder.addBody("root"), link = builder.addBody("link"), tool = builder.addBody("tool");
    builder.addJoint("turn", JointKind.Revolute, root, link, Transform3.identity(), Transform3.identity(), {
      axis: Vec3(0, 0, 1),
      lower: -Math.PI,
      upper: Math.PI
    });
    builder.addJoint("tool", movable ? JointKind.Prismatic : JointKind.Fixed, link, tool,
      Transform3.fromTranslation(0.205, 0, 0), Transform3.identity(), {
        axis: Vec3(1, 0, 0),
        lower: movable ? -0.02 : 0,
        upper: movable ? 0.02 : 0
      });
    final model = builder.build(), description = CollisionDescription();
    final bodies = ModelBodies.describe(description, model, "rigid", 0, KinematicState(model), "reference", true);
    final first = description.addObject("first", bodies.bodies[link], Transform3.identity(),
      CollisionGeometry.Sphere(0.1));
    final carried = follower ? bodies.follow(tool, "carried", 0) : bodies.bodies[tool];
    final second = description.addObject("second", carried, Transform3.identity(), CollisionGeometry.Sphere(0.1));
    // Held workpieces deliberately restore checks even against rigid tool members.
    description.setObjectRule(first, second, materia.collision.CollisionPairRule.Check,
      materia.collision.CollisionPairStatus.Checked);
    if (obstacle) {
      description.addFixed("obstacle", Transform3.fromTranslation(0.205, 0, 0),
        CollisionGeometry.Sphere(0.01), 1);
    }
    final world = NativeCollisionWorld(), build = description.build(world);
    return {
      space: CollisionPlannerSpace(description, build, bodies,
        CollisionMargins(description.groupCount(), 0.004)),
      world: world,
      second: build.objects[second]
    };
  }

  static function testRigidMotionCertificates():Void {
    final scene = rigidMotionScene();
    final space = scene.space;
    space.depthLimit = 0;
    space.certifyRigidMotion = false;
    check(!space.edgesClear([-1.0, 1.0], 1)[0],
      "independent swept bounds cannot prove the small rigid tool gap without subdivision");
    space.certifyRigidMotion = true;
    check(space.edgesClear([-1.0, 1.0], 1)[0] && space.boxesClear([0.0], [1.0], 1)[0],
      "fixed-joint motion preserves its checked separation across a whole joint interval");
    for (i in 0...33) {
      check(space.invalid([-1.0 + 2.0 * i / 32]) == null,
        "independent point checks retain the rigid pair's margin");
    }
    scene.world.setInflation(scene.second, 0.002);
    check(!space.edgesClear([-1.0, 1.0], 1)[0],
      "rigid interval certification still rejects geometric uncertainty inside the margin");
    scene.world.dispose();
    final follower = rigidMotionScene(false, false, true);
    follower.space.depthLimit = 0;
    check(follower.space.edgesClear([-1.0, 1.0], 1)[0] && follower.space.boxesClear([0.0], [1.0], 1)[0],
      "a carried follower inherits only its model carrier's rigid co-motion certificate");
    follower.world.dispose();
    final variable = rigidMotionScene(true);
    check(!variable.space.boxesClear([0.0, 0.0], [0.1, 0.01], 1)[0],
      "a movable joint cannot inherit its parent's rigid motion group");
    variable.world.dispose();
    final outside = rigidMotionScene(false, true);
    check(outside.space.invalid([-1.0]) == null && outside.space.invalid([1.0]) == null,
      "foreign obstacle leaves the route's endpoints clear");
    check(!outside.space.edgesClear([-1.0, 1.0], 1)[0],
      "rigid tool certification preserves collisions with a foreign obstacle between endpoints");
    outside.world.dispose();
  }

  static function testRelativeMotionCertificates():Void {
    final scene = rigidMotionScene(true);
    final space = scene.space;
    check(space.boxesClear([0.0, 0.0], [1.0, 0.0002], 1)[0],
      "a movable pair certifies its small relative motion despite a large shared ancestor rotation");
    space.certifyRelativeMotion = false;
    check(!space.boxesClear([0.0, 0.0], [1.0, 0.0002], 1)[0],
      "the independent-bound diagnostic retains its conservative common-motion inflation");
    space.certifyRelativeMotion = true;
    for (i in 0...41) {
      for (j in 0...5) {
        check(space.invalid([i / 20 - 1, 0.0002 * (j / 2 - 1)]) == null,
          "dense actual FK checks agree with the common-frame interval certificate");
      }
    }
    check(!space.boxesClear([0.0, 0.0], [1.0, 0.002], 1)[0],
      "the relative certificate refuses descendant travel which can cross the required margin");
    final edge = [-1.0, -0.0002, 1.0, 0.0002];
    var before = space.queries;
    check(space.edgesClear(edge, 1)[0], "the full common-motion edge is conservatively clear");
    final relativeQueries = space.queries - before;
    space.certifyRelativeMotion = false;
    before = space.queries;
    check(space.edgesClear(edge, 1)[0], "the independent certificate agrees on the complete clear edge");
    final independentQueries = space.queries - before;
    check(relativeQueries * 8 < independentQueries,
      "common-frame bounds eliminate repeated halving while preserving the edge result");
    println('Relative motion certificate: $relativeQueries queries versus $independentQueries independent queries');
    scene.world.dispose();
    final foreign = rigidMotionScene(true, true);
    check(!foreign.space.boxesClear([0.0, 0.0], [1.0, 0.0002], 1)[0],
      "a foreign obstacle remains checked independently of the shared ancestor");
    foreign.world.dispose();
    // CAD bindings may omit a root without geometry; described-body order is not model-body order.
    final source = rigidMotionScene(true);
    final model = source.space.bodies.model;
    final description = CollisionDescription();
    final link = description.addBody("link", 0, false);
    final tool = description.addBody("tool", 0, false);
    final first = description.addObject("bound-link", link, Transform3.identity(), CollisionGeometry.Sphere(0.1));
    final second = description.addObject("bound-tool", tool, Transform3.identity(), CollisionGeometry.Sphere(0.1));
    final bodies = ModelBodies.bind(description, model, KinematicState(model));
    description.setObjectRule(first, second, materia.collision.CollisionPairRule.Check,
      materia.collision.CollisionPairStatus.Checked);
    bodies.declare();
    final world = NativeCollisionWorld();
    final build = description.build(world);
    final sparse = CollisionPlannerSpace(description, build, bodies, CollisionMargins(1, 0.004));
    check(sparse.boxesClear([0.0, 0.0], [1.0, 0.0002], 1)[0],
      "a geometry-only CAD binding maps common-frame coefficients to the actual model bodies");
    check(!sparse.boxesClear([0.0, 0.0], [1.0, 0.002], 1)[0] && sparse.invalid([0.0, -0.01]) != null,
      "omitting a shapeless model root cannot hide a descendant slide or actual penetration");
    world.dispose();
    source.world.dispose();
  }

  static function waypointsKey(waypoints:Null<Array<Array<Float>>>):String {
    if (waypoints == null) return "null";
    return [for (point in waypoints) [for (v in point) '$v'].join(",")].join(";");
  }

  static function testRouteCacheLifetime():Void {
    final raw = CountingSpace();
    final planner = RrtConnect(raw);
    planner.maxIterations = 0;
    check(planner.plan([0.0], [0.5]).found(), "first route uses the current clear scene");
    raw.blocked = true;
    check(!planner.plan([0.0], [0.5]).found(), "the next route cannot inherit clearance after the scene changes");
    raw.blocked = false;
    check(planner.plan([0.0], [0.5]).found(), "a previously blocked route is rechecked in the restored scene");
    final scene = maze();
    final from = [-0.8, 0.6];
    final to = [0.8, 0.5];
    final baseline = RrtConnect(scene.space, 17);
    baseline.cacheQueries = false;
    final cached = RrtConnect(scene.space, 17);
    final expected = baseline.plan(from, to);
    final actual = cached.plan(from, to);
    check(expected.found() && actual.found() && waypointsKey(expected.waypoints) == waypointsKey(actual.waypoints),
      "exact query reuse preserves the seeded checked route");
    scene.world.dispose();
  }

  static function testTrajectoryClockBounds():Void {
    final epoch = Int64.parseString("9000000000000000000");
    final at = epoch + Int64.ofInt(123456789);
    final motion = materia.motion.trajectory.Trajectory.fromSegments([{
      timeFromStartNs: epoch,
      durationNs: Int64.ofInt(1000000000),
      coefficients: [[0.0, 1.0]]
    }]);
    final first = motion.evaluateNanoseconds(at).positions[0];
    final second = motion.evaluateNanoseconds(at + Int64.ofInt(1)).positions[0];
    check(Math.abs(first - 0.123456789) < 1e-16 && second > first,
      "executor evaluation preserves adjacent nanoseconds at a long epoch");
    final bounds = motion.positionBounds(at, at + Int64.ofInt(1));
    check(bounds != null && bounds.lower[0] <= first && bounds.upper[0] >= second,
      "closed polynomial enclosure contains both adjacent executor ticks");
    check(bounds != null && bounds.upper[0] - bounds.lower[0] < 1.01e-9,
      "a small motion interval stays tightly bounded independently of its epoch");
    motion.dispose();
  }

  /** A compiled handling route must certify its interior, even when both endpoint poses clear. */
  static function testCompiledMotionCertificate():Void {
    final scene = maze();
    final start = [-0.8, 0.6];
    final goal = [0.8, 0.5];
    final speed = [0.5, 0.5];
    final timing = materia.motion.robot.JointPathTiming([for (v in speed) JointMotionRates(velocity: v,
      acceleration: 2.0, jerk: 20.0)]);
    check(scene.space.invalid(start) == null && scene.space.invalid(goal) == null,
      "handling certificate fixture has clear endpoints");
    final blocked = timing.trajectory([start, goal]);
    var reason = "";
    check(!materia.motion.robot.JointPathTiming.certified(scene.space, blocked, speed, 16, value -> reason = value),
      "compiled motion rejects a fixture between clear pickup endpoints");
    check(reason.contains("wall-high") && reason.contains("ns:"),
      "motion certificate identifies the obstructing member and its time interval");
    var badDimension = false;
    var badSpeed = false;
    try materia.motion.robot.JointPathTiming.certified(scene.space, blocked, [0.5],
      16) catch (_:Exception) badDimension = true;
    try materia.motion.robot.JointPathTiming.certified(scene.space, blocked, [Math.NaN, 0.5],
      16) catch (_:Exception) badSpeed = true;
    check(badDimension, "motion certificate refuses mismatched joint bounds");
    check(badSpeed, "motion certificate refuses nonfinite joint bounds");
    blocked.dispose();
    final routed = timing.trajectory([start, [-0.1, 0.0], [0.1, 0.0], goal]);
    check(materia.motion.robot.JointPathTiming.certified(scene.space, routed, speed, 16),
      "compiled motion accepts the complete route around the fixture through its gap");
    final limits = materia.motion.trajectory.ValidationLimits(2, Int64.ofInt(1), Int64.ofInt(1));
    for (joint in 0...2) {
      limits.position(joint, -2.0, 2.0);
      limits.velocity(joint, speed[joint]);
      limits.acceleration(joint, 2.0);
      limits.jerk(joint, 20.0);
    }
    final plan = materia.motion.trajectory.ExecutionPlan.create(routed,
      limits,
      Int64.ofInt(97),
      {positions: start, velocities: [0.0, 0.0], accelerations: [0.0, 0.0]},
      {position: [0.00001, 0.00001], velocity: [0.00001, 0.00001], acceleration: [0.00001, 0.00001]});
    final copied = materia.motion.trajectory.Trajectory.fromSegments(plan.segments());
    check(materia.motion.robot.JointPathTiming.certified(scene.space, copied, speed, 16),
      "immutable compiled-plan coefficients retain the complete clearance certificate");
    copied.dispose();
    plan.dispose();
    routed.dispose();
    scene.world.dispose();
  }

  static function testExactQueryCache():Void {
    final raw = CountingSpace();
    final cached = materia.motion.planner.CachedPlannerSpace(raw, 2);
    check(cached.invalid([1.0]) == null && cached.invalid([1.0]) == null && raw.points == 1,
      "valid point answers are cached");
    check(cached.invalid([1.0 + 2.220446049250313e-16]) != null && raw.points == 2,
      "adjacent floating-point values have distinct cache keys");
    final flags = cached.edgesClear([0.0, 0.5, 0.0, 0.5, 0.0, 1.5], 3);
    check(flags[0] && flags[1] && !flags[2] && raw.edges == 2,
      "duplicate edges are checked once, including blocked results");
    cached.edgesClear([0.0, 1.5], 1);
    check(raw.edges == 2, "blocked edge answer is cached");
    raw.blocked = true;
    cached.clear();
    check(!cached.edgesClear([0.0, 0.5], 1)[0], "clearing the context discards old answers");
    final fresh = materia.motion.planner.CachedPlannerSpace(raw);
    check(!fresh.edgesClear([0.0, 0.5], 1)[0], "another scene instance cannot inherit cached clearance");
    cached.invalid([-1.0]);
    cached.invalid([-0.5]);
    cached.invalid([0.0]);
    check(cached.invalid([1.5]) != null, "bounded cache eviction preserves query semantics");
  }

  static function testSavedRoutes():Void {
    final scene = maze();
    final from = [-0.8, 0.6];
    final to = [0.8, 0.5];
    final path = [from, [-0.1, 0.0], [0.1, 0.0], to];
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, path, from, to) == null,
      "saved complete route through the gap is recertified");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, [from, to], from, to) != null,
      "valid endpoints cannot hide an interior wall crossing");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, path, from, [0.8, 0.4]) != null,
      "changed route endpoint is rejected");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, [from, [0.0, 0.6], to], from, to) != null,
      "colliding saved waypoint is rejected");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, [from, [2.0, 0.0], to], from, to) != null,
      "saved overtravel is rejected");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, [from, [Math.NaN, 0.0], to], from,
      to) != null,
      "nonfinite route is rejected");
    check(materia.motion.planner.SavedPathValidation.failure(scene.space, null, from, to) != null,
      "missing route requires planning");
    scene.world.dispose();
  }

  static function testTimingCache():Void {
    final rates = [for (_ in 0...2) JointMotionRates(velocity: 0.7,
      acceleration: 1.5, jerk: 5.0)];
    final timing = materia.motion.robot.JointPathTiming(rates);
    final path = [[0.0, 0.0], [0.2, 0.3], [0.2, 0.3], [-0.3, 0.8], [0.0, 0.0]];
    final original = timing.trajectory(path);
    final expected = original.durationSeconds();
    original.dispose();
    check(timing.duration(path) == expected && timing.duration(path) == expected,
      "cached duration exactly matches the original nanosecond trajectory");
    check(timing.durationCacheHits > 0, "repeated edge timings reuse native results");
    final lower = timing.lowerBound(path[0], path[1]);
    check(timing.lowerBound(path[0], path[1]) == lower && timing.lowerBoundCacheHits > 0,
      "repeated lower bounds are cached");
    final slower = materia.motion.robot.JointPathTiming([for (_ in 0...2) JointMotionRates(velocity: 0.1,
      acceleration: 0.2, jerk: 0.5)]);
    check(slower.duration(path) > expected, "timing caches do not cross rate configurations");
  }

  static function testScratchRoots():Void {
    final scene = maze();
    final q = [-0.8, 0.0];
    check(scene.space.invalid(q) == null, "scratch FK starts at the reference root");
    scene.space.bodies.reference.setRootPose(0, Transform3.fromTranslation(0.8, 0.6, 0));
    check(scene.space.invalid(q) != null, "scratch FK observes an updated reference root");
    scene.space.bodies.reference.setRootPose(0, Transform3.identity());
    check(scene.space.invalid(q) == null, "scratch FK clears after restoring the root");
    final expected = scene.space.bodies.poses(scene.space.bodies.state(q));
    final out:Array<Float> = [42.0];
    scene.space.bodies.posesInto(scene.space.bodies.state(q), out);
    check(expected.join(",") == out.join(","), "caller-owned FK output matches allocating FK");
    scene.world.dispose();
  }

  static function testLargeEdgeBatch():Void {
    final scene = maze();
    var edges:Array<Float> = [];
    // More edges than the bounded native buffers, interleaving wall crossings,
    // same-side travel and travel through the gap. Clear chunks must not end
    // the query early, and one blocked edge must not discard another edge.
    for (i in 0...257) {
      final a = i % 3 == 2 ? [-0.8, 0.0] : [-0.8, 0.6];
      final b = if (i % 3 == 0) [-0.8, -0.6] else if (i % 3 == 1) [0.8, 0.6] else [0.8, 0.0];
      edges = edges.concat(a).concat(b);
    }
    final checked = scene.space.edgesClear(edges, 257);
    check(checked.length == 257, "all large-batch edges have a result");
    for (i in 0...257) check(checked[i] == (i % 3 != 1), 'large-batch edge $i agrees with the wall and gap');
    check(scene.space.boxesClear([0.0, 0.6], [0.01, 0.01], 1)[0] == false, "reused box buffer detects the wall");
    check(scene.space.edgesClear([-0.8, 0.0, 0.8, 0.0], 1)[0], "small edge batch clears after a large blocked batch");
    check(scene.space.boxesClear([-0.8, 0.0], [0.01, 0.01], 1)[0], "reused box buffer clears after the blocked query");
    check(!scene.space.edgesClear([-0.8, 0.6, 0.8, 0.6], 1)[0], "reused edge buffer still rejects a later crossing");
    scene.world.dispose();
  }

  static function testEndpointRounding():Void {
    final scene = maze();
    final planner = RrtConnect(scene.space);
    final start = [-1.0 - 2e-16, 0.0];
    final goal = [-0.8, 1.0 + 2e-16];
    final plan = planner.plan(start, goal);
    check(plan.found(), "One-ULP endpoint residue is snapped to the physical stop");
    check(start[0] < -1.0 && goal[1] > 1.0, "Endpoint snapping preserves caller coordinates");
    check(!planner.plan([-1.000001, 0.0], [-0.8, 0.0]).found(), "Real start overtravel remains invalid");
    check(!planner.plan([-0.8, 0.0], [-0.8, 1.000001]).found(), "Real goal overtravel remains invalid");
    scene.world.dispose();
  }

  /** A 10 cm sphere carried by x and y slides, and a wall across x = 0 with a 16 cm gap at y = 0. */
  static function maze():{space:CollisionPlannerSpace, world:NativeCollisionWorld} {
    final builder = KinematicModelBuilder();
    final base = builder.addBody("base"), slideX = builder.addBody("x"), slideY = builder.addBody("y");
    builder.addJoint("x",
      JointKind.Prismatic,
      base,
      slideX,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(1, 0, 0), lower: -1, upper: 1});
    builder.addJoint("y",
      JointKind.Prismatic,
      slideX,
      slideY,
      Transform3.identity(),
      Transform3.identity(), {axis: Vec3(0, 1, 0), lower: -1, upper: 1});
    final model = builder.build();
    final description = CollisionDescription();
    final bodies = ModelBodies.describe(description,
      model,
      "point",
      0,
      KinematicState(model, [-0.8, 0.5]),
      "start",
      true);
    description.addObject("ball", bodies.bodies[2], Transform3.identity(), CollisionGeometry.Sphere(0.05));
    bodies.declare();
    description.addFixed("wall-low", Transform3.fromTranslation(0, -0.58, 0), CollisionGeometry.Box(0.02, 0.5, 0.2), 1);
    description.addFixed("wall-high", Transform3.fromTranslation(0, 0.58, 0), CollisionGeometry.Box(0.02, 0.5, 0.2), 1);
    final world = NativeCollisionWorld();
    final build = description.build(world);
    // ds 5 mm, with a 2 mm planning slack.
    return {space: CollisionPlannerSpace(description, build, bodies, CollisionMargins(2, 0.007)), world: world};
  }

  static function onSegment(p:Array<Float>, a:Array<Float>, b:Array<Float>):Float {
    var ab = 0.0;
    var ap = 0.0;
    for (k in 0...p.length) {
      ab += (b[k] - a[k]) * (b[k] - a[k]);
      ap += (p[k] - a[k]) * (b[k] - a[k]);
    }
    final t = ab == 0 ? 0.0 : Math.min(1, Math.max(0, ap / ab));
    var d = 0.0;
    for (k in 0...p.length) d += Math.pow(p[k] - (a[k] + t * (b[k] - a[k])), 2);
    return Math.sqrt(d);
  }

  /**
   * Through the wall's gap without stopping: the corners before and after the gap are passed
   * moving where the curve can be covered by clear boxes, and every point of the timed motion
   * stays clear. Stopping at the corners is the certified fallback, so fly-by is never slower.
   */
  static function testFlyByThroughGap():Void {
    final scene = maze();
    final path = [[-0.8, 0.6], [-0.1, 0.0], [0.1, 0.0], [0.8, 0.5]];
    var edges:Array<Float> = [];
    for (k in 1...path.length) edges = edges.concat(path[k - 1]).concat(path[k]);
    for (clear in scene.space.edgesClear(edges, path.length - 1)) {
      check(clear,
        "the gap path's straight edges are clear");
    }
    final rates = [for (_ in 0...2) JointMotionRates(velocity: 0.5,
      acceleration: 2.0, jerk: 20.0)];
    final timing = materia.motion.robot.JointPathTiming(rates);
    final stopped = timing.trajectory(path);
    final blended = timing.blended(path, scene.space);
    check(blended.durationSeconds() < stopped.durationSeconds() - 0.1,
      'fly-by through the gap is faster than stopping at its corners (${blended.durationSeconds()} vs ${stopped.durationSeconds()} s)');
    var worst = "";
    for (i in 0...2001) {
      final q = blended.evaluate(blended.durationSeconds() * i / 2000).positions.copy();
      final found = scene.space.invalid(q);
      if (found != null && worst == "") worst = '$found at $q';
    }
    check(worst == "", 'the fly-by motion stays clear of the wall: $worst');
    // The runtime admits a plan only if its segments join within 1e-9 in position.
    final pieces = blended.segments();
    var jump = 0.0;
    for (k in 1...pieces.length) {
      final before = pieces[k - 1];
      final seconds = Int64.toInt(before.durationNs) * 1e-9;
      for (joint in 0...2) {
        var reached = 0.0;
        var power = 1.0;
        for (c in before.coefficients[joint]) {
          reached += c * power;
          power *= seconds;
        }
        jump = Math.max(jump, Math.abs(reached - pieces[k].coefficients[joint][0]));
      }
    }
    check(jump <= 1e-9, 'fly-by segments join in position (worst jump $jump)');
    final end = blended.evaluate(blended.durationSeconds());
    check(Math.abs(end.positions[0] - 0.8) < 1e-9 && Math.abs(end.positions[1] - 0.5) < 1e-9
      && Math.abs(end.velocities[0]) < 1e-9 && Math.abs(end.velocities[1]) < 1e-9,
      "the fly-by motion stops at its goal");
    println('Fly-by gap: ${blended.durationSeconds()} s, stopping at each corner ${stopped.durationSeconds()} s');
    stopped.dispose();
    blended.dispose();
    scene.world.dispose();
  }

  static function testNarrowPassage():Void {
    final scene = maze();
    final start = [-0.8, 0.6];
    final goal = [0.8, 0.5];
    check(scene.space.edgesClear(start.concat(goal), 1)[0] == false, "the straight way is blocked by the wall");
    final planner = RrtConnect(scene.space, 11);
    planner.step = 0.2;
    final plan = planner.plan(start, goal);
    check(plan.found(), 'a path through the gap is found (${plan.failure})');
    final path:Array<Array<Float>> = plan.waypoints ?? throw Exception("Missing path");
    check(path[0].join(",") == start.join(",") && path[path.length - 1].join(",") == goal.join(","),
      "from start to goal");
    // Every edge is clear (rechecked) and the path goes through the gap.
    var edges:Array<Float> = [];
    for (i in 1...path.length) edges = edges.concat(path[i - 1]).concat(path[i]);
    check(!scene.space.edgesClear(edges, path.length - 1).contains(false), "its edges are clear");
    var shortcuts:Array<Float> = [];
    var shortcutCount = 0;
    for (i in 0...path.length - 2) {
      for (j in i + 2...path.length) {
        shortcuts = shortcuts.concat(path[i]).concat(path[j]);
        shortcutCount++;
      }
    }
    check(shortcutCount == 0 || !scene.space.edgesClear(shortcuts, shortcutCount).contains(true),
      "the certified path has no avoidable intermediate stops");
    var crossing = false;
    for (i in 1...path.length) {
      if ((path[i - 1][0] < 0) != (path[i][0] < 0)) {
        final t = -path[i - 1][0] / (path[i][0] - path[i - 1][0]);
        final y = path[i - 1][1] + t * (path[i][1] - path[i - 1][1]);
        crossing = crossing || Math.abs(y) < 0.08;
      }
    }
    check(crossing, "it crosses the wall in the gap");
    println('CL7 narrow passage: ${path.length} waypoints, length ${plan.length()}, ${plan.iterations} iterations, ${plan.nodes} nodes, ${plan.edgeChecks} edge checks, ${Math.round(100 * plan.checkSeconds / Math.max(plan.totalSeconds, 1e-9))}% of ${plan.totalSeconds} s in checks');
    scene.world.dispose();
  }

  static function testEndpointsInCollision():Void {
    final scene = maze();
    final planner = RrtConnect(scene.space, 3);
    final inWall = [0.0, 0.6];
    final a = planner.plan(inWall, [0.8, 0.5]);
    check(!a.found() && a.failure.contains("start in collision")
      && a.failure.contains("ball") && a.failure.contains("wall-high"),
      'a start in the wall is named, not planned (${a.failure})');
    final b = planner.plan([-0.8, 0.6], inWall);
    check(!b.found() && b.failure.contains("goal in collision"), 'so is a goal (${b.failure})');
    scene.world.dispose();
  }

  static function testDeterministicFromSeed():Void {
    final scene = maze();
    function path(seed:Int):String {
      final planner = RrtConnect(scene.space, seed);
      planner.step = 0.2;
      final plan = planner.plan([-0.8, 0.6], [0.8, 0.5]);
      final waypoints = plan.waypoints;
      return waypoints == null ? "none" : [for (q in waypoints) q.join(",")].join(";");
    }
    final first = path(5);
    final again = path(5);
    final other = path(6);
    check(first != "none" && first == again, "the same seed plans the same path");
    check(other != first, "another seed plans another");
    scene.world.dispose();
  }

  /**
   * The OMPL comparison (CL-D7), our side: each scene written out for the
   * out-of-tree OMPL benchmark (the same model, world, margins and motion
   * bound, so its checker is ours), and our planner run on it from 20
   * seeds: success, time, path length and the share of time in checks.
   */
  static function benchmark(dir:String):Void {
    final maze = maze();
    final scenes:Array<BenchmarkScene> = [{
      name: "maze",
      space: maze.space,
      start: [-0.8, 0.6],
      goal: [0.8, 0.5],
      step: 0.2,
      lower: null,
      upper: null
    }];
    final post = postScene();
    scenes.push({
      name: "weld-arm-post",
      space: post.space,
      start: START,
      goal: post.goal,
      step: 0.3,
      lower: post.lower,
      upper: post.upper
    });
    for (scene in scenes) {
      final lower:Array<Float> = scene.lower ?? scene.space.lower();
      final upper:Array<Float> = scene.upper ?? scene.space.upper();
      writeScene('$dir/${scene.name}.scene', scene.space, scene.start, scene.goal, scene.step, lower, upper);
      final rows:Array<String> = [];
      for (seed in 1...21) {
        final planner = RrtConnect(BoundedSpace(scene.space, lower, upper), seed);
        planner.step = scene.step;
        final plan = planner.plan(scene.start, scene.goal);
        rows.push('$seed ${plan.found() ? 1 : 0} ${plan.totalSeconds} ${plan.found() ? plan.length() : -1} ${plan.checkSeconds} ${plan.edgeChecks} ${plan.nodes}');
      }
      std.fs.Files.writeText('$dir/${scene.name}.ours',
        "seed found seconds length checkSeconds edgeChecks nodes\n" + rows.join("\n") + "\n").unwrap();
      println('CL7 benchmark scene ${scene.name} written');
    }
    maze.world.dispose();
    post.world.dispose();
  }

  /** The weld arm and a post its torch would sweep through, for the benchmark. */
  static function postScene():{
    space:CollisionPlannerSpace,
    world:NativeCollisionWorld,
    goal:Array<Float>,
    lower:Array<Float>,
    upper:Array<Float>
  } {
    final arm:Manipulator = ArmFixture.arm().arm;
    final model = arm.model;
    final goal = START.copy();
    goal[0] += 1.2;
    final halfway = START.copy();
    halfway[0] += 0.6;
    final tip = arm.linkPoses(halfway, ["wrist_3_link"])[0].transformPointVec(Vec3(0, D6, -0.09));
    final description = CollisionDescription();
    final bodies = ModelBodies.describe(description, model, "ur", 0, arm.stateOf(START), "start", true);
    description.addObject("torch",
      bodies.bodies[model.bodyIndex("wrist_3_link")],
      Transform3.identity(),
      CollisionGeometry.Convex(ArmFixture.box(-0.012, 0.012, D6 - 0.012, D6 + 0.012, -0.14, -0.03)));
    bodies.declare();
    description.addFixed("table",
      Transform3.identity(),
      CollisionGeometry.Convex(ArmFixture.box(-0.8, 0.8, -0.8, 0.8, -0.1, 0.0)),
      1);
    description.addFixed("post",
      Transform3.identity(),
      CollisionGeometry.Convex(ArmFixture.box(tip.x - 0.03,
      tip.x + 0.03,
      tip.y - 0.03,
      tip.y + 0.03,
      0.0,
      tip.z + 0.05)),
      1);
    final world = NativeCollisionWorld();
    final build = description.build(world);
    return {
      space: CollisionPlannerSpace(description, build, bodies, CollisionMargins(2, 0.007)),
      world: world,
      goal: goal,
      lower: [for (j in 0...6) Math.min(START[j], goal[j]) - 0.8],
      upper: [for (j in 0...6) Math.max(START[j], goal[j]) + 0.8]
    };
  }

  /** A scene as whitespace-separated numbers and words (read by the benchmark). */
  static function writeScene(path:String,
      space:CollisionPlannerSpace,
      start:Array<Float>,
      goal:Array<Float>,
      step:Float,
      lower:Array<Float>,
      upper:Array<Float>):Void {
    final out = StringBuilder();
    function line(label:String, values:Array<String>):Void out.append('$label ${values.length} ${values.join(" ")}\n');
    function reals(values:Array<Float>):Array<String> return [for (v in values) '$v'];
    final model = space.bodies.model;
    final description = space.description;
    line("ints", [for (v in materia.kinematics.native.NativeKinematics.packInts(model)) '$v']);
    line("reals", reals(materia.kinematics.native.NativeKinematics.packReals(model)));
    final reference = space.bodies.reference;
    var roots:Array<Float> = [];
    for (body in 0...model.bodyCount()) {
      final pose = model.bodyParentJoint[body] < 0 ? reference.rootPose(body) : Transform3.identity();
      roots = roots.concat([pose.x, pose.y, pose.z, pose.qx, pose.qy, pose.qz, pose.qw]);
    }
    line("roots", reals(roots));
    final all = space.bodies.all();
    out.append('bodies ${description.bodies.length}\n');
    for (d in 0...description.bodies.length) {
      final b = description.bodies[d];
      final p = b.pose;
      final index = all.indexOf(d);
      final follows = if (index < 0) -1 else if (index < space.bodies.bodies.length) index
        else space.bodies.followed[index - space.bodies.bodies.length];
      out.append('${b.group} ${b.fixed ? 1 : 0} ${p.x} ${p.y} ${p.z} ${p.qx} ${p.qy} ${p.qz} ${p.qw} $follows ${index < 0 ? 0 : description.bodyRadius(d)}\n');
    }
    out.append('objects ${description.objects.length}\n');
    for (o in description.objects) {
      final f = o.offset;
      final shape = switch o.geometry {
        case Box(x, y, z):
          'box 3 $x $y $z';
        case Sphere(r):
          'sphere 1 $r';
        case Capsule(r, h):
          'capsule 2 $r $h';
        case Cylinder(r, h):
          'cylinder 2 $r $h';
        case Convex(points):
          'convex ${points.length} ${points.join(" ")}';
        case _:
          throw "benchmark scenes hold primitives and convex sets only";
      }
      out.append('${o.body} $shape ${f.x} ${f.y} ${f.z} ${f.qx} ${f.qy} ${f.qz} ${f.qw} ${o.inflation}\n');
    }
    out.append('rules ${description.bodyRules.length}\n');
    for (r in description.bodyRules) out.append('${r.a} ${r.b} ${(r.rule : Int)} ${(r.reason : Int)}\n');
    out.append('articulations ${description.articulations.length}\n');
    for (a in description.articulations) out.append('${a.bodies.length} ${a.bodies.join(" ")}\n');
    line("margins", reals(space.margins.flat()));
    line("distance", reals(space.reach.distance));
    line("angular", reals(space.reach.angular));
    line("lower", reals(lower));
    line("upper", reals(upper));
    line("start", reals(start));
    line("goal", reals(goal));
    out.append('step $step\ndepth ${space.depthLimit}\n');
    std.fs.Files.writeText(path, out.toString()).unwrap();
  }

  /** Main's weld arm turns its base 1.2 rad past a post its torch would sweep through: planned, timed and validated. */
  static function testPlannedMoveThroughValidation():Void {
    final arm:Manipulator = ArmFixture.arm().arm;
    final model = arm.model;
    final goal = START.copy();
    goal[0] += 1.2;
    final torch:CollisionDescription = CollisionClearance.convex("torch",
      "wrist_3_link",
      ArmFixture.box(-0.012, 0.012, D6 - 0.012, D6 + 0.012, -0.14, -0.03),
      true);
    final table:CollisionDescription = CollisionClearance.convex("table",
      "base_link",
      ArmFixture.box(-0.8, 0.8, -0.8, 0.8, -0.1, 0.0),
      false);
    // The post stands where the torch passes halfway round.
    final halfway = START.copy();
    halfway[0] += 0.6;
    final tip = arm.linkPoses(halfway, ["wrist_3_link"])[0].transformPointVec(Vec3(0, D6, -0.09));
    final post:CollisionDescription = CollisionClearance.convex("post",
      "base_link",
      ArmFixture.box(tip.x - 0.03, tip.x + 0.03, tip.y - 0.03, tip.y + 0.03, 0.0, tip.z + 0.05),
      false);
    // The planner's world: the arm's bodies from its model, the same hulls.
    final description = CollisionDescription(0.005);
    final bodies = ModelBodies.describe(description, model, "ur", 0, arm.stateOf(START), "start", true);
    description.addObject("torch",
      bodies.bodies[model.bodyIndex("wrist_3_link")],
      Transform3.identity(),
      CollisionGeometry.Convex(CollisionClearance.vertices(torch.objects[0])));
    bodies.declare();
    description.addFixed("table",
      Transform3.identity(),
      CollisionGeometry.Convex(CollisionClearance.vertices(table.objects[0])),
      1);
    description.addFixed("post",
      Transform3.identity(),
      CollisionGeometry.Convex(CollisionClearance.vertices(post.objects[0])),
      1);
    final world = NativeCollisionWorld();
    final build = description.build(world);
    final space = CollisionPlannerSpace(description, build, bodies, CollisionMargins(2, 0.007));
    // Bound the search to a neighbourhood of the move.
    final planner = RrtConnect(BoundedSpace(space,
      [for (j in 0...6) Math.min(START[j], goal[j]) - 0.8],
      [for (j in 0...6) Math.max(START[j], goal[j]) + 0.8]),
      2);
    // Validation: the adapter on the same hulls, with CollisionClearance's margins.
    final clearance = CollisionClearance(arm, description, START, () -> NativeCollisionWorld(), bodies);
    check(clearance.sweep(START, goal) != null, "the direct turn sweeps the torch through the post");
    final compiler = materia.process.WeldingPlanRunner.planning(arm,
      2.0).compiler.withJointPathPlanner(StructuredJointPathPlanner(arm, null, null, clearance));
    compiler.motionPlanner = planner;
    final compiled = compiler.compile(MotionProgram([MotionOp.MoveJ(MoveTarget.JointTarget(goal),
      MotionOptions(0, 0, 0, true), Blend.ExactStop)]),
      START,
      Int64.ofInt(1));
    final plan = compiled.blocks[0].plans[0];
    check(plan.report.collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the planned move passes validation");
    // The timed path runs along the planned edges: replan with the same seed and compare.
    final replay = planner.plan(START, goal);
    final path:Array<Array<Float>> = replay.waypoints ?? throw Exception("Missing path");
    final motion = materia.motion.trajectory.Trajectory.fromSegments(plan.segments());
    var worst = 0.0;
    for (i in 0...200) {
      final q = motion.evaluate(motion.durationSeconds() * i / 199).positions;
      var nearest = Math.POSITIVE_INFINITY;
      for (k in 1...path.length) nearest = Math.min(nearest, onSegment(q, path[k - 1], path[k]));
      worst = Math.max(worst, nearest);
    }
    motion.dispose();
    check(path.length > 2 && worst < 1e-6,
      'the timed path follows the ${path.length - 1} checked edges (worst ${worst} rad)');
    println('CL7 planned move: ${path.length - 1} edges, ${plan.report.collisionPair.nameA}/${plan.report.collisionPair.nameB} ${plan.report.collision.value} m, method ${plan.report.collision.method}');
    // The same route as planned joint moves joined by fly-bys: one motion through the detour, validated, faster.
    compiler.flyByCertificate = space;
    final ops = [for (k in 1...path.length) MotionOp.MoveJ(MoveTarget.JointTarget(path[k]),
      MotionOptions(0, 0, 0, true),
      k + 1 < path.length ? Blend.FlyBy : Blend.ExactStop)];
    final flown = compiler.compile(MotionProgram(ops), START, Int64.ofInt(2));
    final flownPlans = [for (block in flown.blocks) for (each in block.plans) each];
    check(flownPlans.length == 1 && flownPlans[0].report.collision.status == TrajectoryCoreConstants.MK_CHECK_PASSED,
      "the fly-by route compiles to one validated motion");
    final flownMotion = materia.motion.trajectory.Trajectory.fromSegments(flownPlans[0].segments());
    final stoppedMotion = materia.motion.trajectory.Trajectory.fromSegments(plan.segments());
    check(flownMotion.durationSeconds() <= stoppedMotion.durationSeconds(),
      'flying by the detour is no slower (${flownMotion.durationSeconds()} vs ${stoppedMotion.durationSeconds()} s)');
    println('CL7 fly-by: ${flownMotion.durationSeconds()} s against ${stoppedMotion.durationSeconds()} s stopping at each waypoint');
    flownMotion.dispose();
    stoppedMotion.dispose();
    flown.dispose();
    compiled.dispose();
    world.dispose();
  }

  static function testConjunctionPlannerSpace():Void {
    final first = CountingSpace();
    final second = CountingSpace();
    second.blocked = true;
    var emptyRejected = false;
    try materia.motion.robot.ConjunctionPlannerSpace([]) catch (_:Exception) emptyRejected = true;
    check(emptyRejected, "conjunction planner space rejects empty state list");
    var boundsRejected = false;
    try materia.motion.robot.ConjunctionPlannerSpace([first, BoundedSpace(second, [-1.0], [1.0])])
    catch (_:Exception) boundsRejected = true;
    check(boundsRejected, "conjunction planner space rejects mismatched joint bounds");
    final combined = materia.motion.robot.ConjunctionPlannerSpace([first, second]);
    check(combined.dimension() == 1, "conjunction preserves dimension");
    check(combined.invalid([0.5]) == null, "conjunction accepts mutually valid config");
    check(combined.invalid([1.5]) == "past boundary", "conjunction reports first invalid reason");
    final cleared = combined.edgesClear([0.0, 0.5, 0.0, 0.2], 2);
    check(cleared.length == 2 && !cleared[0] && !cleared[1],
      "conjunction marks edge blocked when any member space blocks it");
    second.blocked = false;
    final reopened = combined.edgesClear([0.0, 0.5, 0.0, 1.5], 2);
    check(reopened.length == 2 && reopened[0] && !reopened[1],
      "conjunction ANDs edge clearance across all member spaces");
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

/** A planner space narrowed to joint bounds of its own. */
class BoundedSpace implements materia.motion.planner.PlannerSpace {
  final low:Array<Float>;
  final high:Array<Float>;

  public function new(final inner:materia.motion.planner.PlannerSpace, low:Array<Float>, high:Array<Float>) {
    final outer = [inner.lower(), inner.upper()];
    this.low = [for (k in 0...low.length) Math.max(low[k], outer[0][k])];
    this.high = [for (k in 0...high.length) Math.min(high[k], outer[1][k])];
  }

  public function dimension():Int return inner.dimension();
  public function lower():Array<Float> return low.copy();
  public function upper():Array<Float> return high.copy();
  public function invalid(q:Array<Float>):Null<String> return inner.invalid(q);
  public function edgesClear(edges:Array<Float>, count:Int):Array<Bool> return inner.edgesClear(edges, count);
}
