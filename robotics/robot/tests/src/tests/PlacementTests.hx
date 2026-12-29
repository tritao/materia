package tests;

import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.native.NativeCollisionWorld;
import materia.process.manipulation.ReachabilityChecker;
import materia.process.manipulation.WorkPatchPlanner;
import materia.process.path.Toolpath;
import materia.process.path.ToolpathPoint;
import materia.process.work.Polygon2;
import materia.process.work.WorkSurface;
import materia.robot.collision.CollisionClearance;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.CollisionShape;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** M8 acceptance tests for materia.robot.manipulation: ReachabilityChecker, WorkPatchPlanner. */
class PlacementTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testReachabilityCheckerReportsFractionAndFirstFailure();
    testWallSplitIntoReachablePatches();
    testObstacleForcesADifferentBasePose();
    testConvexToolClearancePreservesEmptyCorner();
    testToolClearanceChecksJointMotion();
    testApproachPoseFarFromTheSeedIsReachable();
    testFirstPointDoesNotCheckSeedApproach();
    testFiveMillimetreObstacleBetweenPoints();
    testWorkPatchPlannerUsesToolObstacles();
    println('RobotKit placement tests passed ($assertions assertions)');
    return assertions;
  }

  /**
   * The pose a path starts from can be far from the seed posture: tracking IK, which steps from a nearby seed, does not reach
   * this one from it in 100 iterations. The planner's reachability check and a plan runner both solve that pose with
   * `solveApproach`, so a path the planner calls reachable is one the runner can start.
   */
  static function testApproachPoseFarFromTheSeedIsReachable():Void {
    final fixture = buildUR5Fixture();
    final manipulator = fixture.arm;
    final seed = [0.3, -0.9, 1.2, -0.3, 0.5, 0.0];
    final target = manipulator.tcpPose([3.0, -1.0, 1.0, 2.0, 1.0, -2.0]);
    final approach = ReachabilityChecker.solveApproach(manipulator, target, seed);
    check(approach.converged,
      'The approach solve reaches a pose far from the seed (${approach.status} after ${approach.iterations} iterations)');
    final toolpath = Toolpath("base", [ToolpathPoint(target, 0.05, true)]);
    final result = ReachabilityChecker.check(manipulator, toolpath, Transform3.identity(), seed);
    check(result.fullyReachable(), "The reachability check solves the first point of a path the way the runner does");
  }

  static function testReachabilityCheckerReportsFractionAndFirstFailure():Void {
    final fixture = buildUR5Fixture();
    final manipulator = fixture.arm;
    final referenceQ = [0.3, -0.9, 1.2, -0.3, 0.5, 0.0];
    final referencePose = manipulator.tcpPose(referenceQ);

    final reachable = ToolpathPoint(referencePose, 0.05, true);
    final unreachable = ToolpathPoint(Transform3.from(Vec3(100.0, 100.0, 100.0), referencePose.rotation()),
      0.05,
      true);
    final toolpath = Toolpath("base", [reachable, unreachable, reachable]);

    final result = ReachabilityChecker.check(manipulator, toolpath, Transform3.identity(), referenceQ);
    check(approx(result.reachableFraction, 2.0 / 3.0, 1e-9),
      'Reachability checker reports the correct reachable fraction (got ${result.reachableFraction})');
    check(result.firstFailureIndex == 1, "Reachability checker reports the index of the first unreachable point");
  }

  static function testWallSplitIntoReachablePatches():Void {
    final scenario = buildWallScenario();
    final plan = WorkPatchPlanner.plan(scenario.design, scenario.map_T_surface, scenario.manipulator, scenario.seed, {
      maxPatchWidth: 0.2,
      toolWidth: 0.08,
      overlap: 0.0,
      standoff: 0.02,
      feedRate: 0.05,
      leadInOut: 0.0,
      standoffDistanceMin: 0.46,
      standoffDistanceMax: 0.5
    }, {
      standoffSteps: 2,
      lateralSteps: 1,
      clearance: 0.05
    });

    check(plan.patches.length >= 2, 'A 6m wall splits into at least two patches (got ${plan.patches.length})');
    check(plan.fullyPlanned, "Every patch is fully reachable from its chosen base pose");
    for (patch in plan.patches) {
      check(patch.reachableFraction == 1.0,
        'Patch reachable fraction is 1.0 (got ${patch.reachableFraction})');
    }
  }

  static function testObstacleForcesADifferentBasePose():Void {
    final scenario = buildWallScenario();
    final withoutObstacle = WorkPatchPlanner.plan(scenario.design,
      scenario.map_T_surface,
      scenario.manipulator,
      scenario.seed,
      {
        maxPatchWidth: 0.2,
        toolWidth: 0.08,
        overlap: 0.0,
        standoff: 0.02,
        feedRate: 0.05,
        leadInOut: 0.0,
        standoffDistanceMin: 0.46,
        standoffDistanceMax: 0.5
      },
      {
        standoffSteps: 2,
        lateralSteps: 1,
        clearance: 0.02
      });
    final originalPose = withoutObstacle.patches[0].basePose;

    final obstacles = obstacle(Transform3.from(Vec3(originalPose.x, originalPose.y, 0), Quat.identity()),
      Vec3(0.01, 0.01, 1));
    final withObstacle = WorkPatchPlanner.plan(scenario.design,
      scenario.map_T_surface,
      scenario.manipulator,
      scenario.seed,
      {
        maxPatchWidth: 0.2,
        toolWidth: 0.08,
        overlap: 0.0,
        standoff: 0.02,
        feedRate: 0.05,
        leadInOut: 0.0,
        standoffDistanceMin: 0.46,
        standoffDistanceMax: 0.5
      },
      {
        standoffSteps: 2,
        lateralSteps: 1,
        clearance: 0.02,
        obstacles: obstacles,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-3,
        toolClearance: 0.0,
        maxToolStep: 0.005,
        makeWorld: () -> NativeCollisionWorld()
      });
    final movedPose = withObstacle.patches[0].basePose;

    final moved = Math.abs(movedPose.x - originalPose.x) > 1e-6 || Math.abs(movedPose.y - originalPose.y) > 1e-6;
    check(moved, "An obstacle at the original candidate forces the planner to choose a different base pose");
    check(withObstacle.patches[0].reachableFraction == 1.0, "The alternate base pose still fully reaches the patch");
  }

  static function obstacle(pose:Transform3, half:Vec3):CollisionDescription {
    final scene = CollisionDescription();
    scene.addFixed("obstacle", pose, Box(half.x, half.y, half.z), 0);
    return scene;
  }

  static function toolClearance(manipulator:Manipulator,
      shapes:Array<CollisionShape>, pose:Transform3, half:Vec3):CollisionClearance {
    final scene = CollisionClearance.shapes(manipulator.flangeLink, shapes, true);
    scene.append(obstacle(pose, half));
    scene.setGroupMargins(materia.collision.CollisionMarginClass.Tool, materia.collision.CollisionMarginClass.Air, 0.0,
      0.0);
    return CollisionClearance(manipulator, scene, [0.0], () -> NativeCollisionWorld());
  }

  static function testConvexToolClearancePreservesEmptyCorner():Void {
    final shape = ToolGeometry.convex([
      boxVertices(Vec3(0.0, 0.0, 0.5), Vec3(0.05, 0.05, 0.5)),
      boxVertices(Vec3(0.45, 0.0, 0.95), Vec3(0.45, 0.05, 0.05))
    ],
      0.0);
    final manipulator = slidingManipulator();
    final gap = toolClearance(manipulator,
      shape,
      Transform3.from(Vec3(0.45, 0.0, 0.45), Quat.identity()),
      Vec3(0.04, 0.04, 0.04));
    check(gap.violation([0.0]) == null, "Tool hulls leave the L-shaped empty corner clear");
    final cup = toolClearance(manipulator,
      shape,
      Transform3.from(Vec3(0.85, 0.0, 0.95), Quat.identity()),
      Vec3(0.04, 0.04, 0.04));
    check(cup.violation([0.0]) != null, "Tool hull detects an obstacle touching the offset cup");
  }

  static function testToolClearanceChecksJointMotion():Void {
    final model = RobotModel("tool-motion");
    final base = model.addLink(Link("base"));
    final moving = model.addLink(Link("moving"));
    final joint = model.addJoint(Joint("slide", JointType.Prismatic, base, moving));
    joint.axis = [1.0, 0.0, 0.0];
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    final flange = model.addFrame(Frame("flange", moving));
    final manipulator = Manipulator(model, base.id, flange.id);
    final checker = toolClearance(manipulator,
      ToolGeometry.convex([boxVertices(Vec3.zero(), Vec3(0.05, 0.05, 0.05))], 0.0),
      Transform3.identity(),
      Vec3(0.1, 0.1, 0.1));
    check(checker.violation([-1.0]) == null, "Motion starts clear");
    check(checker.violation([1.0]) == null, "Motion ends clear");
    check(checker.sweep([-1.0], [1.0], false, checker.jointStep([-1.0], [1.0], 0.005)) != null,
      "Joint motion checks the obstacle between clear endpoints");

    final path = Toolpath("base",
      [
        ToolpathPoint(manipulator.tcpPose([-1.0]), 0.05, true),
        ToolpathPoint(manipulator.tcpPose([1.0]), 0.05, true)
      ]);
    final result = ReachabilityChecker.check(manipulator, path, Transform3.identity(), [-1.0], {
      positionTolerance: 1e-4,
      orientationTolerance: 1e-3,
      maxIterations: 100,
      damping: 0.02,
      toolClearance: checker
    });
    check(result.firstFailureIndex == 1, "Reachability rejects a collision along the joint segment");
  }

  static function testWorkPatchPlannerUsesToolObstacles():Void {
    final scenario = buildWallScenario();
    final small = WorkSurface("small-wall",
      "map",
      Transform3.identity(),
      Polygon2([Vec2(-0.1, 0.0), Vec2(0.1, 0.0), Vec2(0.1, 0.3), Vec2(-0.1, 0.3)]));
    final shape = ToolGeometry.box(Vec3(0.05, 0.05, 0.05));
    final obstacles = obstacle(Transform3.identity(), Vec3(10.0, 10.0, 10.0));
    var worlds = 0;
    final plan = WorkPatchPlanner.plan(small, scenario.map_T_surface, scenario.manipulator, scenario.seed, {
      maxPatchWidth: 0.2,
      toolWidth: 0.08,
      overlap: 0.0,
      standoff: 0.02,
      feedRate: 0.05,
      leadInOut: 0.0,
      standoffDistanceMin: 0.46,
      standoffDistanceMax: 0.5
    }, {standoffSteps: 1,
      lateralSteps: 1,
      clearance: 0.02,
      positionTolerance: 1e-4,
      orientationTolerance: 1e-3,
      toolCollision: shape,
      toolObstacles: obstacles,
      toolClearance: 0.0,
      maxToolStep: 0.005,
      makeWorld: () -> {
        worlds++;
        return NativeCollisionWorld();
      }
    });
    check(!plan.fullyPlanned, "Work patch planner rejects a path blocked by a 3D tool obstacle");
    check(worlds == 1, "Work patch planner builds one collision world for its one candidate");
  }

  static function testFirstPointDoesNotCheckSeedApproach():Void {
    final manipulator = slidingManipulator();
    final checker = toolClearance(manipulator,
      ToolGeometry.box(Vec3(0.001, 0.001, 0.001)),
      Transform3.identity(),
      Vec3(0.01, 0.01, 0.01));
    final path = Toolpath("base",
      [
        ToolpathPoint(manipulator.tcpPose([0.1]), 0.05, true),
        ToolpathPoint(manipulator.tcpPose([0.2]), 0.05, true)
      ]);
    final result = ReachabilityChecker.check(manipulator, path, Transform3.identity(), [-0.1], {
      positionTolerance: 1e-4,
      orientationTolerance: 1e-3,
      maxIterations: 100,
      damping: 0.02,
      toolClearance: checker
    });
    check(result.fullyReachable(), "Seed approach does not count against the first process point");
    final approach = ReachabilityChecker.check(manipulator, path, Transform3.identity(), [-0.1], {
      positionTolerance: 1e-4,
      orientationTolerance: 1e-3,
      maxIterations: 100,
      damping: 0.02,
      toolClearance: checker,
      maxToolStep: 0.005,
      checkApproach: true
    });
    check(approach.firstFailureIndex == 0, "Explicit approach checking catches the seed obstacle");
  }

  static function testFiveMillimetreObstacleBetweenPoints():Void {
    final manipulator = slidingManipulator();
    final checker = toolClearance(manipulator,
      ToolGeometry.box(Vec3(0.001, 0.001, 0.001)),
      Transform3.identity(),
      Vec3(0.0025, 0.0025, 0.0025));
    final path = Toolpath("base",
      [
        ToolpathPoint(manipulator.tcpPose([-0.01]), 0.05, true),
        ToolpathPoint(manipulator.tcpPose([0.01]), 0.05, true)
      ]);
    final result = ReachabilityChecker.check(manipulator, path, Transform3.identity(), [-0.01], {
      positionTolerance: 1e-4,
      orientationTolerance: 1e-3,
      maxIterations: 100,
      damping: 0.02,
      toolClearance: checker
    });
    check(result.firstFailureIndex == 1, "Five millimetre obstacle between process points is detected");
  }

  static function slidingManipulator():Manipulator {
    final model = RobotModel("tool-step");
    final base = model.addLink(Link("base"));
    final moving = model.addLink(Link("moving"));
    final joint = model.addJoint(Joint("slide", JointType.Prismatic, base, moving));
    joint.axis = [1.0, 0.0, 0.0];
    joint.limits.lower = -1.0;
    joint.limits.upper = 1.0;
    final flange = model.addFrame(Frame("flange", moving));
    return Manipulator(model, base.id, flange.id);
  }

  static function boxVertices(centre:Vec3, half:Vec3):Array<Float> {
    final vertices = [];
    for (x in [-1.0, 1.0]) {
      for (y in [-1.0, 1.0]) {
        for (z in [-1.0, 1.0]) {
          vertices.push(centre.x + x * half.x);
          vertices.push(centre.y + y * half.y);
          vertices.push(centre.z + z * half.z);
        }
      }
    }
    return vertices;
  }

  // -- fixtures and helpers ---------------------------------------------

  static function buildWallScenario():{
    design:WorkSurface,
    map_T_surface:Transform3,
    manipulator:Manipulator,
    seed:Array<Float>
  } {
    final boundary = Polygon2([
      Vec2(-3.0, 0.0),
      Vec2(3.0, 0.0),
      Vec2(3.0, 0.3),
      Vec2(-3.0, 0.3)
    ]);
    final design = WorkSurface("finish-wall", "map", Transform3.identity(), boundary);
    // Rotation whose columns send the surface's local X/Y/Z (along-wall,
    // vertical, outward normal) to the map's Y/Z/X axes respectively (a
    // proper rotation: a cyclic axis permutation, determinant +1).
    final rotation = Quat.fromColumnMajorMatrix([0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0]);
    final map_T_surface = Transform3.from(Vec3(-0.47, 0.0, -0.15), rotation);

    final fixture = buildUR5Fixture();
    final manipulator = fixture.arm;
    final seed = [0.2, -1.0, 1.3, -0.3, 0.5, 0.0];
    return {design: design, map_T_surface: map_T_surface, manipulator: manipulator, seed: seed};
  }

  static function buildUR5Fixture():{model:RobotModel, arm:Manipulator} {
    final d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    final model = RobotModel("ur5-fixture");
    final linkNames = [
      "base_link",
      "shoulder_link",
      "upper_arm_link",
      "forearm_link",
      "wrist_1_link",
      "wrist_2_link",
      "wrist_3_link"
    ];
    final links = [for (name in linkNames) model.addLink(Link(name))];
    final offsets = [
      Vec3(0.0, 0.0, d1),
      Vec3(0.0, shoulderOffset, 0.0),
      Vec3(0.0, elbowOffset, a2),
      Vec3(0.0, 0.0, a3),
      Vec3(0.0, d4, 0.0),
      Vec3(0.0, 0.0, d5)
    ];
    final axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    final jointNames = [
      "shoulder_pan_joint",
      "shoulder_lift_joint",
      "elbow_joint",
      "wrist_1_joint",
      "wrist_2_joint",
      "wrist_3_joint"
    ];
    for (i in 0...6) {
      final joint = model.addJoint(Joint(jointNames[i], JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = offsets[i].toArray();
      joint.axis = axes[i];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
      joint.limits.velocity = null;
    }
    final flangeOffset = Vec3(0.0, d6, 0.0);
    final flange = model.addFrame(Frame("flange", links[6]));
    flange.position = flangeOffset.toArray();
    final arm = Manipulator(model, links[0].id, flange.id);
    return {model: model, arm: arm};
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
