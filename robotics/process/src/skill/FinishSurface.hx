package materia.process.skill;

import RobotKitRuntime;
import materia.collision.CollisionDescription;
import materia.process.manipulation.WorkPatch;
import materia.process.manipulation.WorkPatchPlanner;
import materia.process.work.CoverageMap;
import materia.process.work.WorkSurface;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.core.Robot;
import materia.robot.core.RobotSnapshot;
import materia.robot.manipulation.Manipulator;
import materia.robot.manipulation.ToolPlanningContext;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillLifecycle;
import materia.robot.skill.SkillResult;
import materia.robot.skill.SkillStatus;
import materia.robot.spatial.SpatialOps;
import materia.robot.tool.ChannelToolAdapter;
import materia.spatial.Transform3;
import materia.spatial.Vec2;

/**
 * Process parameters for one `FinishSurface` run: raster geometry
 * (`toolWidth`/`overlap`/`standoff`/`feedRate`/`leadInOut`, the same
 * `RasterToolpathGenerator` inputs `WorkPatchPlanner` forwards per patch),
 * `maxPatchWidth`/standoff-search band for `WorkPatchPlanner`, and the
 * Cartesian/IK tolerances used while compiling each patch plan. A
 * pure-data anonymous typedef, per haxeon's structural-typing rules.
 */
typedef FinishSpec = {
  var toolWidth:Float;
  var overlap:Float;
  var standoff:Float;
  var feedRate:Float;
  var leadInOut:Float;
  var maxPatchWidth:Float;
  var standoffDistanceMin:Float;
  var standoffDistanceMax:Float;
  var maxAcceleration:Float;
  var coverageCellSize:Float;
  var footprintRadius:Float;
  /**
   * Largest allowed joint-space step accepted between
   * consecutive samples, *including* the initial move from the seed
   * configuration to a patch's first point — a real repositioning move
   * before a continuous raster starts, not a discontinuity in the raster
   * itself. Callers that seed from a configuration far from the work (a
   * cold start) need this larger than the small per-sample steps a slow
   * feed rate alone would produce.
   */
  var maxJointStep:Float;
}

/** Shared robot, navigation, perception, and motion-runner context for surface-finishing skills. */
typedef FinishPlatform = {
  navigator:Navigator,
  manipulator:Manipulator,
  robot:Robot,
  observePerception:(RobotSnapshot) -> PerceptionSnapshot,
  runner:SurfacePlanRunner,
  seed:Array<Float>
}

/** Surface placement, process spec, and optional collision context for surface-finishing skills. */
typedef FinishTarget = {
  map_T_surface:Transform3,
  surface:WorkSurface,
  spec:FinishSpec,
  ?obstacles:CollisionDescription,
  ?toolPlanning:ToolPlanningContext
}

private enum FinishStage {
  Planning;
  NavigatingToPatch;
  AwaitingBaseStop;
  ExecutingPatch;
}

/**
 * Splits the surface into patches, navigates the base, and runs each patch
 * through a motion plan. Process events drive the tool adapter. Coverage is
 * measured from observed joint positions and the current base localization.
 */
class FinishSurface implements Skill {
  public final navigator:Navigator;
  public final manipulator:Manipulator;
  public final robot:Robot;
  public final map_T_surface:Transform3;
  public final surface:WorkSurface;
  public final spec:FinishSpec;
  public final observePerception:(RobotSnapshot) -> PerceptionSnapshot;
  public final runner:SurfacePlanRunner;
  public final seed:Array<Float>;
  public final obstacles:CollisionDescription;
  public final toolPlanning:Null<ToolPlanningContext>;

  /** Cumulative coverage across every executed patch; available once planning succeeds. */
  public private(set) var coverage:Null<CoverageMap> = null;

  final lifecycle:SkillLifecycle = SkillLifecycle();
  var patches:Array<WorkPatch> = [];
  var patchIndex:Int = 0;
  var stage:FinishStage = Planning;
  var currentGoTo:Null<GoTo> = null;
  var eventIndex:Int = 0;
  var toolOn:Bool = false;

  public function new(platform:FinishPlatform,
      target:FinishTarget,
      public final toolAdapter:ChannelToolAdapter,
      public final processChannel:String) {
    final navigator = platform.navigator;
    final manipulator = platform.manipulator;
    final robot = platform.robot;
    final observePerception = platform.observePerception;
    final runner = platform.runner;
    final seed = platform.seed;
    final map_T_surface = target.map_T_surface;
    final surface = target.surface;
    final spec = target.spec;
    final obstacles = target.obstacles;
    final toolPlanning = target.toolPlanning;
    if (navigator == null || manipulator == null || robot == null || map_T_surface == null || surface == null
      || spec == null || observePerception == null || runner == null || toolAdapter == null || processChannel == null
      || seed == null) {
      throw "FinishSurface requires navigation, a manipulator, a robot, a surface, a spec, and a seed";
    }
    this.navigator = navigator;
    this.manipulator = manipulator;
    this.robot = robot;
    this.map_T_surface = map_T_surface;
    this.surface = surface;
    this.spec = spec;
    this.observePerception = observePerception;
    this.runner = runner;
    this.seed = seed.copy();
    this.obstacles = obstacles ?? CollisionDescription();
    if (toolPlanning != null
      && (toolPlanning.tool.flangeTTcp.translation().sub(manipulator.flangeTTcp.translation()).norm()
      > 1e-6 || toolPlanning.tool.flangeTTcp.rotation().angularDistance(manipulator.flangeTTcp.rotation())
      > 1e-6)) {
      throw "FinishSurface mounted tool TCP does not match the manipulator TCP";
    }
    this.toolPlanning = toolPlanning;
  }

  public function start():Void {
    lifecycle.begin();
    try {
      final result = WorkPatchPlanner.plan(surface, map_T_surface, manipulator, seed, {
        maxPatchWidth: spec.maxPatchWidth,
        toolWidth: spec.toolWidth,
        overlap: spec.overlap,
        standoff: spec.standoff,
        feedRate: spec.feedRate,
        leadInOut: spec.leadInOut,
        standoffDistanceMin: spec.standoffDistanceMin,
        standoffDistanceMax: spec.standoffDistanceMax
      }, {
        standoffSteps: 3,
        lateralSteps: 3,
        clearance: 0.4,
        obstacles: obstacles,
        positionTolerance: 1e-4,
        orientationTolerance: 1e-3,
        toolCollision: toolPlanning?.tool?.collision,
        toolObstacles: toolPlanning?.obstacles,
        toolClearance: toolPlanning?.clearance ?? 0.0,
        toolJointStep: toolPlanning?.maxJointStep,
        maxToolStep: toolPlanning?.maxToolStep ?? 0.005,
        makeWorld: toolPlanning?.makeWorld
      });
      if (result.patches.length == 0) {
        lifecycle.fail("work patch planner produced no patches");
        return;
      }
      if (!result.fullyPlanned) {
        lifecycle.fail("work patch planner could not fully reach every patch");
        return;
      }
      patches = result.patches;
      coverage = CoverageMap(surface, spec.coverageCellSize);
      patchIndex = 0;
      beginPatch(patchIndex);
    } catch (error:Exception) {
      lifecycle.fail('$error');
    }
  }

  public function update(snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    if (snapshot == null || !Math.isFinite(durationSeconds) || durationSeconds <= 0.0) {
      lifecycle.fail("FinishSurface update requires a robot snapshot and positive finite duration");
      return lifecycle.status();
    }
    switch stage {
      case Planning:
        lifecycle.fail("FinishSurface reached update() before a patch was staged");
      case NavigatingToPatch:
        final goTo:Null<GoTo> = currentGoTo;
        if (goTo == null) {
          lifecycle.fail("FinishSurface has no active navigation task");
          return lifecycle.status();
        }
        final navStatus = goTo.update(snapshot, durationSeconds);
        switch navStatus {
          case SkillStatus.Running:
          case SkillStatus.Succeeded:
            awaitBaseStop();
          case SkillStatus.Cancelled:
            lifecycle.cancel();
          case SkillStatus.Failed(message):
            lifecycle.fail(message);
          case SkillStatus.Idle:
            lifecycle.fail("navigation returned to idle");
        }
      case ExecutingPatch:
        try advanceExecution(snapshot, durationSeconds) catch (error:Exception) lifecycle.fail('$error');
      case AwaitingBaseStop:
        if (snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_READY) beginExecution();
    }
    return lifecycle.status();
  }

  public function cancel():Void {
    if (!lifecycle.isRunning()) return;
    currentGoTo?.cancel();
    try runner.abort() catch (_:Exception) {}
    lifecycle.cancel();
  }

  public function hold():Void if (stage == ExecutingPatch) runner.hold();
  public function resume():Void if (stage == ExecutingPatch) runner.resume();

  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();

  function beginPatch(index:Int):Void {
    final patch = patches[index];
    final goTo = GoTo(navigator, NavigationGoal(patch.basePose, surface.frameId, 0.02, 0.02), observePerception);
    currentGoTo = goTo;
    stage = NavigatingToPatch;
    goTo.start();
    switch goTo.status() {
      case SkillStatus.Succeeded:
        awaitBaseStop();
      case SkillStatus.Failed(message):
        lifecycle.fail(message);
      case SkillStatus.Cancelled:
        lifecycle.cancel();
      case _:
    }
  }

  function awaitBaseStop():Void {
    stage = AwaitingBaseStop;
  }

  function beginExecution():Void {
    try {
      final patch = patches[patchIndex];
      final estimate = navigator.navigation.localization.state();
      if (estimate == null) throw "FinishSurface has no localization state to execute a patch from";
      final baseWorld = SpatialOps.fromPose2(estimate.pose, 0.0);
      final base_T_work = baseWorld.inverse().compose(map_T_surface);
      runner.runPatch(patch, base_T_work, seed);
      final runnerFailure = runner.failure();
      if (runnerFailure != null) throw runnerFailure;
      eventIndex = 0;
      toolOn = false;
      stage = ExecutingPatch;
    } catch (error:Exception) {
      lifecycle.fail('$error');
    }
  }

  function advanceExecution(snapshot:RobotSnapshot, dtSeconds:Float):Void {
    runner.update(dtSeconds);
    final fired = runner.firedEvents();
    while (eventIndex < fired.length) {
      final event = fired[eventIndex++];
      toolAdapter.apply(event);
      if (event.channel == processChannel) {
        toolOn = switch event.value {
          case Digital(enabled):
            enabled;
          case Analog(value):
            value > 0.0;
          case Process(_, _):
            false;
        };
      }
    }
    final runnerFailure = runner.failure();
    if (runnerFailure != null) {
      lifecycle.fail(runnerFailure);
      return;
    }
    if (toolOn) {
      final indices = runner.jointIndices();
      final q = [for (index in indices) snapshot.positions.get(index)];
      final estimate = navigator.navigation.localization.state();
      if (estimate != null) {
        final baseWorld = SpatialOps.fromPose2(estimate.pose, 0.0);
        final tcpWorld = baseWorld.compose(manipulator.tcpPose(q));
        final local = map_T_surface.inverse().transformPointVec(tcpWorld.translation());
        coverage?.markFootprint(Vec2(local.x, local.y), spec.footprintRadius);
      }
    }
    if (runner.completed()) {
      patchIndex++;
      if (patchIndex >= patches.length) {
        lifecycle.succeed('finished ${patches.length} patch(es)');
        return;
      }
      beginPatch(patchIndex);
      return;
    }
  }
}
