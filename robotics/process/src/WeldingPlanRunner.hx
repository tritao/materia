package materia.process;

import materia.motion.MotionOptions;
import materia.motion.event.EventValue;
import materia.motion.kinematics.IkTolerance;
import materia.motion.path.FixedWeaveFrame;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PosePrimitive;
import materia.motion.path.PoseWaypoint;
import materia.motion.path.WeavePath;
import materia.motion.program.Blend;
import materia.motion.program.MotionOp;
import materia.motion.program.MotionProgram;
import materia.motion.program.MoveTarget;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.ManipulatorMotion;
import materia.motion.robot.PlanningLimits;
import materia.motion.robot.ProgramCompiler;
import materia.process.WeldCorner.WristLimits;
import materia.process.WeldPathPlanner.PlannedWeld;
import materia.process.WeldPathPlanner.WeldEntry;
import materia.process.WelderProcessDevice.WelderChannels;
import materia.process.skill.WeldPlan;
import materia.process.tool.WeldFault;
import materia.process.tool.WeldSensor.WeldReading;
import materia.process.tool.WeldSensor;
import materia.robot.core.Robot;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

private enum WeldingPhase {
  Idle;
  /** The run has started and the device is being prepared. */
  Preparing;
  /** The program is running. */
  Welding;
  /** The arc was lost: the arm is stopping and the device clearing, before the restart. */
  Stopping;
  Done;
  Failed;
}

/** The welder's latest reading, which the device and the program's input wait both read. */
private class LatestReading implements WelderFeedback {
  public var value:WeldReading = WeldSensor.idle();

  public function new() {}

  public function reading():WeldReading return value;
}

private class RankedWeldDirection {
  public var cost:Float;
  public var resolution:Float;
  public var settled:Bool;

  public function new(public final problem:WeldPathProblem, public final index:Int) {
    this.cost = Math.POSITIVE_INFINITY;
    this.resolution = 0.0;
    this.settled = false;
  }
}

/** Complete welding motion checks shared by CAD station planning and runtime execution. */
class WeldPlanning {
  final clearance:Null<ClearanceWorld>;
  public function new(public final compiler:ProgramCompiler, public final wrist:WristLimits,
      public final planner:WeldPathPlanner, ?clearance:ClearanceWorld) {
    this.clearance = clearance;
  }

  /** Offline station verification uses execution's geometric choice and the
   * same retained, timed program checks, without submitting a device command. */
  public function checked(requested:WeldPlan, start:Array<Float>, ?orientationPolicy:OrientationPolicy,
      ?viewRolls:Array<Float>,
      ?configuration:materia.motion.kinematics.SixAxisConfiguration):materia.process.WeldPathProblem.WeldPathSelection {
    final alternatives = viewRolls ?? [0.0];
    if (alternatives.length == 0) throw "Weld verification requires an allowed viewing orientation";
    final reasons:Array<String> = [];
    for (roll in alternatives) {
      try {
        final selected = WeldingPlanRunner.selectWeld(compiler, wrist, clearance,
          roll == 0 ? requested : requested.rolled(roll), start, configuration, orientationPolicy);
        final group = WeldingPlanRunner.requireKinematics(compiler).manipulator;
        final program = WeldPathProgram(selected.problem,
          selected.curves,
          {arc: "station.arc", wireSpeed: "station.wire", voltage: "station.voltage"});
        final compiled = program.compile(compiler, group, start, std.Int64.ofInt(1), clearance, configuration);
        compiled.dispose();
        return selected;
      } catch (error:Exception) {
        reasons.push('view roll $roll: ${error}');
      }
    }
    throw 'No checked welding view: ${reasons.join("; ")}';
  }

  /** Prove the whole pass and its run-to-run handoffs before any ignition.
   * Partition the derived geometry, so cuts cannot regenerate pass offsets. */
  public function checkedRuns(requested:WeldPlan, start:Array<Float>, ?orientationPolicy:OrientationPolicy,
      ?viewRolls:Array<Float>, ?configuration:materia.motion.kinematics.SixAxisConfiguration,
      ?prepareRun:(WeldPlan) -> WeldPlan):Array<materia.process.WeldRunPlanner.CheckedWeldRun> {
    final prepare:(WeldPlan) -> WeldPlan = prepareRun ?? (p -> p);
    return WeldRunPlanner.partition(requested.segments.length, start, (from, to, entry) -> {
      final portion = requested.portion(from, to);
      final selection = checked(prepare(portion), entry, orientationPolicy, viewRolls, configuration);
      final last = selection.curves[selection.curves.length - 1];
      return last.q[last.q.length - 1];
    });
  }
}

/**
 * Welds one seam with an arm: a MotionKit program, run by `ManipulatorMotion`, whose process is driven by a
 * `ProcessRun` over a `WelderProcessDevice`. It works through the robot alone: the torch's channels and the arm's
 * motion, and the welder's `tool_weld` reading, which the caller hands in each tick (`WeldSeam` takes it from the
 * robot's sensor), so the same runner welds on a fixed arm or a mobile base, simulated or real.
 *
 * The program is: a joint move to the approach pose (`approach` out along the wire from the start), a straight move
 * to the start, then the process run's - the arc strikes there (voltage and wire speed set, arc on) and the program
 * waits on the welder's established arc, or gives the seam up after `IGNITION_TIMEOUT`; it dwells `startDwell`; the
 * torch follows the seam at the travel speed with the wire speed that keeps the deposit per length constant; it dwells
 * `craterDwell` at the end with the arc up; the wire stops and the torch lifts `LIFT` over the burnback time while the
 * arc, with nothing feeding it, burns back, and the arc command ends; the torch retracts to the approach pose. The
 * process run's engagement (`ProcessEngagement`) carries the arc and the crater.
 *
 * If the welder faults mid-seam - the arc is lost, or never strikes - the process run interrupts, the arm stops, and
 * once the fault has cleared the run restarts `BACKOFF` metres before where it stopped, so the new bead overlaps the
 * old; at most `maxRestarts` times, after which the weld fails.
 */
class WeldingPlanRunner implements materia.process.skill.WeldRunner {
  public static inline final FRAME:String = "arm-base";
  /** The name the program's input wait reads the established arc under. */
  public static inline final ARC_ESTABLISHED:String = WeldEngagementPolicy.ARC_ESTABLISHED;
  /** How long the program waits for the arc to establish, in seconds. */
  public static inline final IGNITION_TIMEOUT:Float = WeldEngagementPolicy.IGNITION_TIMEOUT;
  /** How far before the stop a restart begins, in metres. */
  public static inline final BACKOFF:Float = 0.002;
  /** How far the torch lifts while the arc burns back, in metres. */
  public static inline final LIFT:Float = WeldPathPlanner.LIFT;
  /** Speed of the approach to the start and of the retract, in metres per second. */
  public static inline final APPROACH_SPEED:Float = 0.08;
  /** How long the welder may take to become ready before the weld is given up, in seconds. */
  public static inline final PREPARE_TIMEOUT:Float = 2.0;
  /** How long a fault may stay up after the arm has stopped before the weld is given up, in seconds. */
  public static inline final CLEAR_TIMEOUT:Float = 5.0;
  /** The most the torch turns within one straight piece of a corner's turn, in radians. */
  public static inline final TURN_STEP:Float = 0.2;
  /** Cartesian accuracy the seam is followed to, in metres. */
  public static inline final PATH_TOLERANCE:Float = 0.0005;
  public final motion:ManipulatorMotion;
  public var configuration:Null<materia.motion.kinematics.SixAxisConfiguration> = null;
  public final channels:WelderChannels;
  public final maxRestarts:Int;
  /** The process run of the weld in progress. */
  public private(set) var current:Null<ProcessRun> = null;

  final wrist:WristLimits;
  final clearance:Null<ClearanceWorld>;
  var selectedProblem:Null<WeldPathProblem> = null;
  var selectedProgram:Null<WeldPathProgram> = null;
  var selectedCompilation:Null<materia.motion.robot.CompiledProgram> = null;
  var selectedActive:Bool = false;
  final outputs:ChannelWelderOutputs;
  final latest:LatestReading;
  var phase:WeldingPhase = Idle;
  var failureMessage:Null<String> = null;
  var plan:Null<WeldPlan> = null;
  var restartCount:Int = 0;
  var waiting:Float = 0.0;
  /** Index, in the program, of the wait for the arc to establish. */
  var igniteIndex:Int = -1;
  var seam:Null<PosePath> = null;
  var planned:Null<PlannedWeld> = null;
  /** How long the last weld took to plan, in seconds, and what the plan is (for reports). */
  public private(set) var planningSeconds:Float = 0.0;
  /** Numeric pose queries used by the complete geometric and compiled-motion check. */
  public private(set) var planningIkSolves:Int = 0;
  public function lastPlan():Null<PlannedWeld> return planned;

  /** The weld's complete motion, validated without arc outputs or robot submission. Exact stops match the process program. */
  static function compileWeld(compiler:ProgramCompiler,
      wrist:WristLimits, planned:PlannedWeld, start:Array<Float>):materia.motion.robot.CompiledProgram {
    final plan = planned.plan;
    final ops:Array<MotionOp> = [MotionOp.MoveJ(MoveTarget.JointTarget(planned.entry.joints),
      MotionOptions(),
      Blend.ExactStop)];
    for (move in planned.entry.moves) {
      ops.push(MotionOp.MoveL(move,
        FRAME,
        APPROACH_SPEED,
        Blend.ExactStop,
        OrientationPolicy.FreeAboutTool));
    }
    ops.push(MotionOp.MoveL(plan.start(),
      FRAME, APPROACH_SPEED, Blend.ExactStop, OrientationPolicy.FreeAboutTool));
    if (plan.parameters.startDwell > 0) ops.push(MotionOp.Dwell(plan.parameters.startDwell));
    ops.push(MotionOp.FollowPath(PosePath(FRAME, pathOf(plan, plan.parameters.travelSpeed, wrist, planned.styles)),
      FRAME,
      plan.parameters.travelSpeed,
      []));
    if (plan.parameters.craterDwell > 0) ops.push(MotionOp.Dwell(plan.parameters.craterDwell));
    ops.push(MotionOp.MoveL(along(plan.stop(), plan.stop(), -LIFT),
      FRAME,
      Math.max(LIFT / plan.parameters.burnback, 0.01),
      Blend.ExactStop,
      OrientationPolicy.FreeAboutTool));
    ops.push(MotionOp.MoveL(planned.retreat, FRAME, APPROACH_SPEED, Blend.ExactStop, OrientationPolicy.FreeAboutTool));
    return compiler.compile(MotionProgram(ops), start, std.Int64.ofInt(1));
  }

  /** The same complete-motion planner used by execution, without a robot or channel owner. */
  public static function planning(manipulator:KinematicGroup,
      maxAcceleration:Float, ?clearance:ClearanceWorld):WeldPlanning {
    return planningWithLimits(manipulator,
      PlanningLimits.ofGroup(manipulator, materia.robot.model.SteadyLoads(), maxAcceleration),
      clearance);
  }

  public static function planningWithLimits(manipulator:KinematicGroup,
      planning:PlanningLimits, ?clearance:ClearanceWorld):WeldPlanning {
    planning.requireGroup(manipulator);
    final limits = planning.validation();
    final solver = ManipulatorKinematics(manipulator, 1e-8) {
      preferTargetOrientation = true,
      limitClearance = WeldPathPlanner.limitClearance(manipulator)
    };
    final compiler = ProgramCompiler(solver,
      limits,
      FRAME,
      {
        maxVelocity: planning.velocity,
        maxAcceleration: planning.acceleration,
        maxJerk: planning.jerk,
        jerkProvenance: planning.jerkProvenance,
        startTolerances: planning.startTolerances(0.005)
      },
      {
        cartesianResolution: 0.002,
        maxJointJump: 0.2,
        positionTolerance: PATH_TOLERANCE,
        orientationTolerance: 0.02,
        ikTolerance: IkTolerance(5e-5, 1e-3, 300, 0.03)
      }) {
        planningAssumptions = planning.assumptions.copy(),
        planCheck = planning.check()
      };
    // Corner turns use the nearest rotary joints on the tool chain, in angular units.
    // A fixed torch has no angular cap to add; IK still rejects any change
    // of its hard wire axis. Linear drive limits are never angular limits.
    var wristSpeed = Math.POSITIVE_INFINITY;
    var wristAcceleration = Math.POSITIVE_INFINITY;
    for (joint in wristJointIndices(manipulator)) {
      wristSpeed = Math.min(wristSpeed, planning.velocity[joint]);
      wristAcceleration = Math.min(wristAcceleration, planning.acceleration[joint]);
    }
    final wrist = WristLimits(wristSpeed, wristAcceleration);
    final planner = WeldPathPlanner(compiler.solver,
      compiler.ikTolerance,
      compiler.maxVelocity,
      wrist,
      clearance,
      compiler.perJointMaxJump,
      (planned, start) -> compileWeld(compiler, wrist, planned, start));
    return WeldPlanning(compiler, wrist, planner, clearance);
  }

  /**
   * An arm's welding runner. `channels` are the torch's; `limits` supplies the drive-derived caps in joint order.
   * `clearance`, when given, is what the welds are planned to be clear of the work with (`WeldPathPlanner`).
   */
  public static function create(robot:Robot,
      manipulator:KinematicGroup,
      eventSource:() -> {events:Array<FiredProcessEvent>, overflow:Bool},
      channels:WelderChannels,
      limits:PlanningLimits,
      maxRestarts:Int = 3,
      ?clearance:ClearanceWorld):WeldingPlanRunner {
    final checked = planningWithLimits(manipulator, limits, clearance);
    final count = manipulator.group.count();
    final compiler = checked.compiler;
    final indices = [for (target in manipulator.toJointTargets([for (_ in 0...count) 0.0])) target.joint];
    // External axes bring the seam to the arm's working posture. Carry the
    // preference through point IK and the whole-path redundancy search.
    if (manipulator.external.contains(true)) {
      final positions = robot.snapshot().setpointPositions;
      requireKinematics(compiler).preferredPosture = [for (index in indices) positions.get(index)];
    }
    // The program waits on the established arc, which the welder's reading says.
    final latest = LatestReading();
    final motion = ManipulatorMotion(robot,
      compiler,
      channel -> channel == ARC_ESTABLISHED ? EventValue.Digital(latest.reading().arc) : null,
      eventSource,
      indices);
    return WeldingPlanRunner(motion, channels, latest, maxRestarts, checked.wrist, clearance);
  }

  /** Up to three rotary drivers nearest the tool; work-positioner joints are excluded. */
  public static function wristJointIndices(manipulator:KinematicGroup):Array<Int> {
    final ids = [for (id in manipulator.jointIds()) '$id'];
    final path = KinematicGroup.walk(manipulator.robot,
      manipulator.rootLink,
      manipulator.flangeLink);
    path.reverse();
    final indices:Array<Int> = [];
    for (joint in path) {
      if (joint.type != materia.robot.model.JointType.Revolute
        && joint.type != materia.robot.model.JointType.Continuous) {
        continue;
      }
      final index = ids.indexOf('${joint.id}');
      if (index < 0) continue;
      indices.push(index);
      if (indices.length == 3) break;
    }
    return indices;
  }

  /** Over an existing motion, whose input wait reads the established arc from `latest`. */
  function new(motion:ManipulatorMotion,
      channels:WelderChannels,
      latest:LatestReading,
      maxRestarts:Int,
      wrist:WristLimits,
      ?clearance:ClearanceWorld) {
    if (motion == null || channels == null || latest == null || maxRestarts < 0 || wrist
      == null) {
      throw "WeldingPlanRunner needs motion, the torch's channels, a restart limit of zero or more, the wrist's limits";
    }
    this.wrist = wrist;
    this.clearance = clearance;
    this.motion = motion;
    this.channels = channels;
    this.maxRestarts = maxRestarts;
    this.outputs = ChannelWelderOutputs(channels);
    this.latest = latest;
  }

  public function restarts():Int return restartCount;
  public function running():Bool return phase == Preparing || phase == Welding || phase == Stopping;
  public function completed():Bool return phase == Done;
  public function failure():Null<String> return failureMessage;

  public function run(requested:WeldPlan):Void {
    if (running()) throw "A weld is already running";
    releaseSelected();
    final began = std.time.Clock.unixTime();
    final group = requireKinematics(motion.compiler).manipulator;
    final before = group.numericSolveCount();
    final start = startPositions();
    final chosen = selectWeld(motion.compiler, wrist, clearance, requested, start, configuration);
    runSelected(chosen.problem, chosen.curves);
    planningSeconds = std.time.Clock.unixTime() - began;
    planningIkSolves = group.numericSolveCount() - before;
  }

  /** Shared geometry and air policy for runtime and offline cell verification. */
  public static function selectWeld(compiler:ProgramCompiler,
      wrist:WristLimits,
      clearance:Null<ClearanceWorld>,
      requested:WeldPlan,
      start:Array<Float>,
      ?configuration:materia.motion.kinematics.SixAxisConfiguration,
      ?orientationPolicy:OrientationPolicy):materia.process.WeldPathProblem.WeldPathSelection {
    final problem = WeldPathProblem(requested,
      wrist,
      [for (_ in requested.segments) WeldCorner.AROUND],
      FRAME,
      {
        approachSpeed: APPROACH_SPEED,
        startDistance: 0.0,
        airClearance: 0.0,
        orientationPolicy: orientationPolicy
      });
    var best:Null<materia.process.WeldPathProblem.WeldPathSelection> = null;
    final reasons:Array<String> = [];
    // A checked cell needs an air departure before another run can cross the
    // work. The same geometry owns entry and retreat; both directions use DP.
    final airDistance = 2 * requested.parameters.approach;
    final alternatives = clearance == null ? [0.0] : [airDistance, 0.0];
    final auditDirections = (#if wasm (null:Null<String>) #else std.process.Environment
      .variable("PROCESS_PATH_VERIFY_DIRECTIONS") #end) == "1";
    for (clearanceDistance in alternatives) {
      final directions = [problem, problem.reversed()];
      final ranked:Array<RankedWeldDirection> = [];
      for (index in 0...directions.length) {
        try {
          final alternative = clearanceDistance
            == 0 ? directions[index] : directions[index].withAirClearance(clearanceDistance);
          ranked.push(RankedWeldDirection(alternative, index));
        } catch (error:Exception) {
          reasons.push('$error');
        }
      }
      if (ranked.length == 0) continue;
      // Keep the physical jump limit. Each direction densifies on its own,
      // and only while a jump or sweep disconnects its sparse ladder: a
      // feasible ranking is kept, and a point of the path that no candidate
      // reaches stays unreachable at every spacing.
      function rank(direction:RankedWeldDirection, resolution:Float):Void {
        try {
          final coarse = coarseCost(compiler, clearance, direction.problem, start, configuration, resolution);
          direction.cost = coarse.cost;
          direction.resolution = resolution;
          direction.settled = Math.isFinite(coarse.cost) || coarse.unreachable;
        } catch (error:Exception) {
          direction.cost = Math.POSITIVE_INFINITY;
          reasons.push('$error');
        }
      }
      final resolutions = [0.02, 0.01, 0.005, 0.0025, WeldPathPlanner.STEP];
      for (resolution in resolutions) {
        final pending = [for (direction in ranked) if (!direction.settled) direction];
        if (pending.length == 0) break;
        for (direction in pending) rank(direction, resolution);
      }
      // Costs are compared at one spacing: when both directions are feasible
      // but needed different densities, re-rank the sparser one at the finer.
      final feasible = [for (direction in ranked) if (Math.isFinite(direction.cost)) direction];
      if (feasible.length == 2 && feasible[0].resolution != feasible[1].resolution) {
        final sparser = feasible[0].resolution > feasible[1].resolution ? feasible[0] : feasible[1];
        rank(sparser, Math.min(feasible[0].resolution, feasible[1].resolution));
      }
      ranked.sort((a, b) -> if (a.cost < b.cost) -1 else if (a.cost > b.cost) 1 else a.index - b.index);
      var chosen:Null<materia.process.WeldPathProblem.WeldPathSelection> = null;
      var chosenIndex = -1;
      var bestIndex = -1;
      for (rankIndex in 0...ranked.length) {
        final direction = ranked[rankIndex];
        try {
          final selected = selectProblem(compiler, clearance, direction.problem, start, configuration);
          if (auditDirections) {
            println("PROCESS_PATH_DIRECTION_FINE "
              + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
                std.json.JsonField("direction", std.json.JsonValue.Integer(std.Int64.ofInt(direction.index))),
                std.json.JsonField("cost", std.json.JsonValue.Number(selected.cost))
              ]))));
          }
          if (chosen == null) {
            chosen = selected;
            chosenIndex = direction.index;
          }
          if (best == null || selected.cost < best.cost || (selected.cost == best.cost && direction.index < bestIndex))
            {
            best = selected;
            bestIndex = direction.index;
          }
          if (!auditDirections) break;
        } catch (error:Exception) {
          reasons.push('$error');
          if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
            == "1") {
            println("PROCESS_PATH_ALTERNATIVE_REJECTED "
              + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
                std.json.JsonField("reversed", std.json.JsonValue.Bool(direction.index == 1)),
                std.json.JsonField("airClearance", std.json.JsonValue.Number(clearanceDistance)),
                std.json.JsonField("reason", std.json.JsonValue.Text('$error'))
              ]))));
          }
        }
      }
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1"
        || auditDirections) {
        println("PROCESS_PATH_DIRECTION "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("coarseFirst", std.json.JsonValue.Integer(std.Int64.ofInt(ranked[0].index))),
            std.json.JsonField("coarseCosts",
              std.json.JsonValue.List([for (direction in ranked) std.json.JsonValue.Number(direction.cost)])),
            std.json.JsonField("coarseDirections",
              std.json.JsonValue.List([
                for (direction in ranked) std.json.JsonValue.Integer(std.Int64.ofInt(direction.index))
              ])),
            std.json.JsonField("segments",
              std.json.JsonValue.List([for (segment in requested.segments) std.json.JsonValue.Text(segment.name)])),
            std.json.JsonField("selected", std.json.JsonValue.Integer(std.Int64.ofInt(chosenIndex))),
            std.json.JsonField("audited", std.json.JsonValue.Bool(auditDirections)),
            std.json.JsonField("agrees",
              !auditDirections || chosen == null ? std.json.JsonValue.Null : std.json.JsonValue.Bool(best != null
              && chosen.problem == best.problem)),
            std.json.JsonField("airClearance", std.json.JsonValue.Number(clearanceDistance))
          ]))));
      }
      if (auditDirections && chosen != null && best != null
        && chosen.problem != best.problem) {
        throw "Coarse weld direction differs from full two-direction selection";
      }
      if (best != null) break;
    }
    if (best == null) throw 'Cannot select either weld travel direction: ${reasons.join("; ")}';
    return best;
  }

  /** Execute a global selection without running the legacy roll/entry search.
   * The selected geometry is compiled once before preparing the device. */
  public function runSelected(problem:WeldPathProblem, curves:Array<materia.motion.planner.JointPathSamples>):Void {
    if (running()) throw "A weld is already running";
    if (problem == null || problem.path.frameId != FRAME) throw "Selected weld must use the runner's task frame";
    releaseSelected();
    final group = requireKinematics(motion.compiler).manipulator;
    final began = std.time.Clock.unixTime();
    final before = group.numericSolveCount();
    final program = WeldPathProgram(problem, curves, channels);
    final compiled = program.compile(motion.compiler,
      group,
      startPositions(),
      motion.compilationPlanId(),
      clearance,
      configuration);
    try {
      selectedProblem = problem;
      selectedProgram = program;
      selectedCompilation = compiled;
      final last = curves[curves.length - 1];
      var checked = 0;
      for (curve in curves) checked += curve.q.length;
      planned = PlannedWeld({
        plan: problem.plan,
        rolls: [],
        styles: problem.cornerStyles(),
        entry: WeldEntry("globally selected joint entry", curves[0].q[0].copy(), []),
        retreat: problem.retreat,
        exitName: "along the wire",
        checked: checked,
        endJoints: last.q[last.q.length - 1],
        selected: true
      });
      prepareWeld(problem.plan, problem.seam, problem.retreat);
      planningSeconds = std.time.Clock.unixTime() - began;
      planningIkSolves = group.numericSolveCount() - before;
    } catch (error:Exception) {
      releaseSelected();
      throw error;
    }
  }

  /** A sparse geometric ladder ranks directions without refinement or timing.
   * Fine selection still owns entry, drive and continuous-clearance acceptance.
   * `unreachable` reports a path point without any candidate, before jump
   * pruning: the candidate options do not depend on the spacing, so a denser
   * ladder cannot reach it either. */
  static function coarseCost(compiler:ProgramCompiler,
      clearance:Null<ClearanceWorld>,
      problem:WeldPathProblem,
      start:Array<Float>,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>,
      resolution:Float):{
        cost:Float,
        unreachable:Bool
      } {
    final began = std.time.Clock.unixTime(),
      kinematics = requireKinematics(compiler),
      group = kinematics.manipulator;
    final inputs = selectionInputs(compiler, problem, start, configuration, resolution);
    final candidates = materia.motion.robot.CandidateProblem(group, inputs.request, inputs.sampling, true);
    var unreachable = false;
    for (sample in candidates.samples) {
      if (sample.candidates.length == 0) unreachable = true;
    }
    if (unreachable) {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
        println("PROCESS_PATH_COARSE_DIRECTION "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(candidates.samples.length))),
            std.json.JsonField("resolution", std.json.JsonValue.Number(resolution)),
            std.json.JsonField("cost", std.json.JsonValue.Null),
            std.json.JsonField("unreachable", std.json.JsonValue.Bool(true)),
            std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began))
          ]))));
      }
      return {cost: Math.POSITIVE_INFINITY, unreachable: true};
    }
    candidates.pruneUnreachableBounds();
    final preferences = materia.motion.robot.JointPathPreferences(kinematics);
    final cost = preferences.forProblem(group, candidates);
    // Weight each sparse state by its nearest fine-grid samples. Curved
    // primitives can retain the fine density even at a coarse resolution.
    var weights = [for (_ in candidates.samples) 0.0], offset = 0.0, nearest = 0;
    for (section in problem.sections) {
      for (primitive in section.primitives) {
        final pieces = materia.motion.path.PoseSampling.pieces(primitive, WeldPathPlanner.STEP),
          length = primitive.length();
        for (piece in 0...pieces) {
          final distance = offset + length * piece / pieces;
          while (nearest < candidates.samples.length - 1 && distance
            > (candidates.samples[nearest].distance + candidates.samples[nearest + 1].distance) * 0.5) {
            nearest++;
          }
          weights[nearest]++;
        }
        offset += length;
      }
    }
    weights[weights.length - 1]++;
    final weighted:(Int,
      materia.motion.robot.CartesianCandidateSampler.LatticeCandidate) -> Float = (sample, candidate) -> cost(sample,
      candidate) * weights[sample];
    final contactAt:(Array<Float>) -> Bool = q -> problem.contact(compiler.solver.forward(q));
    final selected = if (clearance == null) {
      materia.motion.robot.StructuredLadder.search(candidates, null, 0, weighted);
    } else {
      final activeClearance = clearance;
      materia.motion.robot.LazyCollisionLadder.selectWithChecks(candidates,
        q -> activeClearance.violation(q, contactAt(q)),
        8,
        {
          sweep: (from, to) -> activeClearance.sweep(from, to, false, 0.02, null, contactAt, true),
          stateCost: weighted,
          entrySweep: (from, to) -> entryFailure(compiler, activeClearance, problem, from, to),
          exitCheck: q -> activeClearance.violation(q, false)
        });
    };
    if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
      println("PROCESS_PATH_COARSE_DIRECTION "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(candidates.samples.length))),
          std.json.JsonField("resolution", std.json.JsonValue.Number(resolution)),
          std.json.JsonField("cost", std.json.JsonValue.Number(selected.cost)),
          std.json.JsonField("unreachable", std.json.JsonValue.Bool(unreachable)),
          std.json.JsonField("seconds", std.json.JsonValue.Number(std.time.Clock.unixTime() - began)),
          std.json.JsonField("diagnostic",
            selected.diagnostic == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(selected.diagnostic))
        ]))));
    }
    return {cost: selected.cost, unreachable: unreachable};
  }

  static function selectionInputs(compiler:ProgramCompiler,
      problem:WeldPathProblem,
      start:Array<Float>,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>,
      resolution:Float):{
        request:materia.motion.kinematics.PathRequest,
        sampling:materia.motion.robot.CandidateProblem.CandidateSamplingOptions
      } {
    final solver = requireKinematics(compiler), group = solver.manipulator;
    final cartesian = (materia.motion.robot.BranchIk.of(group) is materia.motion.robot.CartesianAnalyticIk);
    final request = problem.request(start,
      compiler.ikTolerance,
      compiler.perJointMaxJump,
      compiler.maxVelocity,
      resolution,
      compiler.maxAcceleration,
      !cartesian);
    // A weld searches the physical range of its rail or positioner instead of
    // holding it at the seed. A Cartesian head solves all its axes directly;
    // its linear axes are not external coordinates around a serial-arm solution.
    final sampling = materia.motion.robot.CandidateProblem.CandidateSamplingOptions(8,
      3,
      8,
      false,
      {configuration: configuration, searchExternals: !cartesian});
    return {request: request, sampling: sampling};
  }

  public static function selectProblem(compiler:ProgramCompiler,
      clearance:Null<ClearanceWorld>,
      problem:WeldPathProblem,
      start:Array<Float>,
      configuration:Null<materia.motion.kinematics.SixAxisConfiguration>):materia.process.WeldPathProblem.WeldPathSelection {
    final solver = requireKinematics(compiler);
    final group = solver.manipulator;
    final inputs = selectionInputs(compiler, problem, start, configuration, WeldPathPlanner.STEP);
    final request = inputs.request;
    final sampling = inputs.sampling;
    var exitCheck:Null<(Array<Float>) -> Null<ClearanceViolation>> = null;
    if (clearance != null) {
      final activeClearance = clearance;
      exitCheck = q -> activeClearance.violation(q, false);
    }
    return problem.selectWithCost(group, request, {
      sampling: sampling,
      clearance: clearance,
      entryCheck: (from, to) -> entryFailure(compiler, clearance, problem, from, to),
      exitCheck: exitCheck,
      rollWeight: 0.0,
      preferences: solver
    });
  }

  static function entryFailure(compiler:ProgramCompiler,
      clearance:Null<ClearanceWorld>,
      problem:WeldPathProblem,
      from:Array<Float>,
      to:Array<Float>):Null<ClearanceViolation> {
    final entry = compiler.generateEntry(from, to);
    defer entry.dispose();
    final violation = clearance == null ? null : materia.motion.robot.TrajectoryClearance.violation(clearance,
      entry,
      false,
      0.01,
      q -> problem.contact(compiler.solver.forward(q)));
    return violation;
  }

  function prepareWeld(prepared:WeldPlan, path:PosePath, _exitPose:Transform3):Void {
    final plan = prepared;
    this.plan = plan;
    final parameters = plan.parameters;
    final stop = plan.stop();
    final travel = parameters.travelSpeed;
    seam = path;
    // Arc on with the wire at the weld speed, held until the arc is established, then the start dwell.
    final entry = WeldEngagementPolicy.ignition(parameters, channels);
    // A re-strike is over an existing bead: light at the stable minimum and omit the pooling dwell.
    final recoveryEntry = WeldEngagementPolicy.ignition(parameters, channels, true);
    // Crater fill with the arc up, then the wire stops; the torch lifts while the arc burns back, and the command ends.
    final exit = WeldEngagementPolicy.crater(parameters, channels);
    if (parameters.burnback > 0) {
      exit.push(MotionOp.MoveL(along(stop, plan.stop(), -LIFT),
        FRAME,
        Math.max(LIFT / parameters.burnback, 0.01),
        Blend.ExactStop,
        OrientationPolicy.FreeAboutTool));
    }
    exit.push(MotionOp.SetOutput(channels.arc, EventValue.Digital(false)));
    final recipe = ProcessRecipe({
      minSpeed: travel * 0.5,
      maxSpeed: travel * 2.0,
      nominalSpeed: travel,
      standoff: 0.0,
      orientationPolicy: OrientationPolicy.FreeAboutTool,
      passSpacing: 0.001,
      quantityPerDistance: parameters.wireSpeed / travel,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: BACKOFF,
      feedChangePolicy: FeedChangePolicy.Reject,
      engagement: ProcessEngagement(entry, exit, recoveryEntry),
      approachSpeed: APPROACH_SPEED,
      prepareTimeout: PREPARE_TIMEOUT
    });
    final device = WelderProcessDevice(outputs, latest, channels, {voltage: parameters.voltage});
    final process = ProcessRun(recipe, path, device, channels.wireSpeed,
      materia.process.ProcessMotionState.planned(motion.session));
    current = process;
    process.start();
    restartCount = 0;
    failureMessage = null;
    waiting = 0.0;
    phase = Preparing;
  }

  public function update(dtSeconds:Float, reading:WeldReading):Void {
    latest.value = reading;
    final process = current;
    if (process == null) return;
    try {
      switch phase {
        case Idle | Done | Failed:
        case Preparing:
          // A welder with a fault it holds (a wire stuck to the work) never becomes ready: say so rather than wait for ever.
          process.update(0.0, dtSeconds);
          if (process.state == ProcessRunState.Ready) launch(true);
          else if (process.state == ProcessRunState.Failed) {
            final reason = process.failure;
            fail(reason ?? "weld preparation failed");
          }
        case Welding:
          motion.update(dtSeconds);
          final problem = motion.failure;
          if (problem != null && !motion.running) {
            // The program failed on its own: an arc that never established (it failed waiting for it) is the welder's
            // to retry, anything else is not.
            if (motion.progress().op == igniteIndex || problem.contains(ARC_ESTABLISHED)) {
              process.interruptNow(travelled(), "the arc did not establish");
              beginStop();
            } else {
              fail(problem);
            }
          } else if (problem == null) {
            // Once past the path the seam is welded: a fault in the crater, the burnback or the lift is not a reason to
            // travel it again, only to finish ending the arc, which the rest of the program does and which clears it.
            if (!pastPath()) {
              process.update(travelled());
              if (process.state == ProcessRunState.ControlledInterruption) {
                beginStop();
                return;
              }
            }
            if (motion.completed) {
              process.finish();
              phase = Done;
            }
          }
        case Stopping:
          if (motion.running) motion.update(dtSeconds);
          waiting += dtSeconds;
          process.update(process.interruptedAt);
          if (process.state == ProcessRunState.Recovery && !motion.running) launch(false);
          else if (waiting > CLEAR_TIMEOUT) fail('the welder did not clear: ${WeldSensor.faultMessage(reading.fault)}');
      }
    } catch (error:Exception) {
      fail('$error');
    }
  }

  public function abort():Void {
    if (!running()) return;
    motion.abort();
    releaseSelected();
    phase = Idle;
  }

  /** The arm stops and the weld waits for the welder to clear, to restart. */
  function beginStop():Void {
    restartCount++;
    if (restartCount > maxRestarts) {
      fail('the arc could not be held in $maxRestarts restarts');
      return;
    }
    if (motion.running) motion.abort();
    waiting = 0.0;
    phase = Stopping;
  }

  /** Starts the process run's program, the first time from a joint move to the approach pose. */
  function launch(first:Bool):Void {
    final process = current;
    if (process == null) throw "Weld launch requires an active process run";
    final activeProblem = selectedProblem;
    if (activeProblem != null) {
      final start = process.preparedStart();
      if (!first) {
        final problem = activeProblem.recovery(start);
        final group = requireKinematics(motion.compiler).manipulator;
        // Recovery starts at the measured stopped state, never the prior program's endpoint.
        final positions = motion.robot.snapshot().positions;
        final stopped = [for (index in motion.jointIndices) positions.get(index)];
        final began = std.time.Clock.unixTime();
        final before = group.numericSolveCount();
        final curves = selectProblem(motion.compiler, clearance, problem, stopped, configuration).curves;
        final program = WeldPathProgram(problem, curves, channels, process.interruptedAt);
        final compiled = program.compile(motion.compiler,
          group,
          stopped,
          motion.compilationPlanId(),
          clearance,
          configuration);
        selectedCompilation?.dispose();
        selectedProgram = program;
        selectedCompilation = compiled;
        planningSeconds += std.time.Clock.unixTime() - began;
        planningIkSolves += group.numericSolveCount() - before;
      }
      final activeProgram = selectedProgram;
      final activeCompilation = selectedCompilation;
      if (activeProgram == null || activeCompilation == null)
        throw "Weld execution requires a selected program and retained compilation";
      process.activatePrepared(start);
      outputs.drain();
      selectedActive = true;
      igniteIndex = activeProgram.ignitionOp;
      waiting = 0;
      motion.runCompiled(activeCompilation);
      phase = Welding;
      return;
    }
    selectedActive = false;
    throw "Weld execution requires a selected problem and retained compilation";
  }

  /** Where the running weld program is: its phase and the seam distance the torch has reached; null when none runs. */
  public function progress():Null<materia.process.WeldPathProgram.WeldPathProgress> {
    final activeProgram = selectedProgram;
    final activeCompilation = selectedCompilation;
    return selectedActive && activeProgram != null && activeCompilation != null
      ? activeProgram.progress(activeCompilation, motion.progress(), motion.completed) : null;
  }

  /** The seam distance the torch has reached: where the program is on the path, before and after it the start and the end. */
  function travelled():Float {
    final reached = progress();
    if (reached == null) throw "Weld progress requires its selected compilation";
    return reached.seamDistance;
  }

  /** The program is past the path, in the crater fill, burnback, lift or retreat. */
  function pastPath():Bool {
    final reached = progress();
    return reached != null && switch reached.phase {
      case FillingCrater | BurningBack | Retreating | Complete:
        true;
      default:
        false;
    };
  }

  function fail(message:String):Void {
    try motion.abort() catch (_:Exception) {}
    releaseSelected();
    failureMessage = message;
    phase = Failed;
  }

  function releaseSelected():Void {
    selectedCompilation?.dispose();
    selectedCompilation = null;
    selectedProgram = null;
    selectedProblem = null;
    selectedActive = false;
  }

  /** Where the arm's joints are now, or will be when the program running ends: where the next program starts. */
  function startPositions():Array<Float> {
    final commanded = motion.commandedPositions();
    if (commanded != null) return commanded;
    final positions = motion.robot.snapshot().positions;
    return [for (index in motion.jointIndices) positions.get(index)];
  }

  /**
   * The path the wire tip follows: a straight line per segment, the torch holding its orientation along it. Where
   * the next segment's orientation differs (a corner), the torch turns as it passes: along the last stretch of one
   * segment and the first of the next it turns half the way each, so that it meets the corner at the orientation midway
   * between the two and has the next segment's own orientation once past it. The turn is part of the travel, at the
   * travel speed, so the wire feed that keeps the deposit per length constant stays right, and no metal is piled
   * where the torch would otherwise stand still to turn. How long the stretch is comes from the angle and the wrist's
   * limits (`WeldCorner`), and a corner takes at most `WeldCorner.SHARE` of a segment.
   */
  public static function pathOf(plan:WeldPlan,
      travel:Float, wrist:WristLimits, styles:ReadonlyArray<Int>,
      ?orientationPolicy:OrientationPolicy):Array<PosePrimitive> {
    final segments = plan.segments;
    final policy = orientationPolicy ?? OrientationPolicy.FreeAboutTool;
    final primitives:Array<PosePrimitive> = [];
    function waypoint(point:Vec3,
        rotation:Quat):PoseWaypoint return PoseWaypoint(Transform3(point.x, point.y,
      point.z, rotation.x, rotation.y, rotation.z, rotation.w),
      PATH_TOLERANCE,
      0.01);
    function line(from:Vec3, fromRotation:Quat, to:Vec3,
        toRotation:Quat):Void primitives.push(PoseLine(waypoint(from, fromRotation),
      waypoint(to, toRotation),
      policy,
      0.1,
      travel));
    /** A stretch of a turn from `r1` to `r2` of `angle` radians, taking it from fraction `s0` to `s1`, in steps of at most TURN_STEP radians. */
    function turn(from:Vec3,
        to:Vec3,
        r1:Quat,
        r2:Quat,
        s0:Float,
        s1:Float,
        angle:Float,
        travelA:Vec3,
        travelB:Vec3,
        style:Int):Void {
      final steps = Math.max(1.0, Math.ceil(angle * (s1 - s0) / TURN_STEP)).toInt();
      for (step in 0...steps) {
        final f0 = step / steps;
        final f1 = (step + 1) / steps;
        line(from.add(to.sub(from).scale(f0)),
          WeldCorner.orientationAt(r1, r2, s0 + (s1 - s0) * f0, travelA, travelB, style),
          from.add(to.sub(from).scale(f1)),
          WeldCorner.orientationAt(r1, r2, s0 + (s1 - s0) * f1, travelA, travelB, style));
      }
    }
    var progress = plan.weaveStart;
    for (index in 0...segments.length) {
      final firstPrimitive = primitives.length;
      final segment = segments[index];
      final a = segment.start.translation();
      final b = segment.stop.translation();
      final length = segment.length();
      final direction = b.sub(a).scale(1.0 / length);
      final startRotation = segment.start.rotation();
      final stopRotation = segment.stop.rotation();
      final beforeAngle = index > 0 ? segments[index - 1].stop.rotation().angularDistance(startRotation) : 0.0;
      final afterAngle = index + 1
        < segments.length ? stopRotation.angularDistance(segments[index + 1].start.rotation()) : 0.0;
      final before = beforeAngle > WeldCorner.STRAIGHT;
      final after = afterAngle > WeldCorner.STRAIGHT;
      final rampIn = before ? WeldCorner.given(WeldCorner.turnLength(beforeAngle, travel, wrist), length) : 0.0;
      final rampOut = after ? WeldCorner.given(WeldCorner.turnLength(afterAngle, travel, wrist), length) : 0.0;
      var from = a;
      if (before) {
        // The second half of the turn from the segment before.
        final end = a.add(direction.scale(rampIn));
        turn(a,
          end,
          segments[index - 1].stop.rotation(),
          startRotation,
          0.5,
          1.0,
          beforeAngle,
          directionOf(segments[index - 1]),
          direction,
          styles[index]);
        from = end;
      }
      final until = after ? b.sub(direction.scale(rampOut)) : b;
      if (until.sub(from).norm() > 1e-6) line(from, startRotation, until, stopRotation);
      // The first half of the turn to the segment after.
      if (after) {
        turn(until,
          b,
          stopRotation,
          segments[index + 1].start.rotation(),
          0.0,
          0.5,
          afterAngle,
          direction,
          directionOf(segments[index + 1]),
          styles[index + 1]);
      }
      final weave = plan.parameters.weave;
      if (weave != null && weave.amplitude > 0.0) {
        final open = segment.open;
        if (open == null) throw "A woven weld needs the CAD segment's material frame";
        final lateral = direction.cross(open).normalized();
        final base = PosePath(FRAME, primitives.splice(firstPrimitive, primitives.length - firstPrimitive));
        final woven = WeavePath.apply(base, weave, FixedWeaveFrame([lateral.x, lateral.y, lateral.z]), progress);
        for (primitive in woven.primitives) primitives.push(primitive);
      }
      progress += length;
    }
    return primitives;
  }

  /** The unit direction a segment runs in. */
  static function directionOf(segment:WeldSegment):Vec3 return segment.stop.translation()
    .sub(segment.start.translation())
    .normalized();

  /** `from` moved `distance` metres along its +Z, the wire. */
  static function along(from:Transform3, frame:Transform3, distance:Float):Transform3 {
    final wire = frame.rotation().rotate(Vec3(0.0, 0.0, 1.0));
    return Transform3(from.x + wire.x * distance,
      from.y + wire.y * distance,
      from.z + wire.z * distance,
      from.qx,
      from.qy,
      from.qz,
      from.qw);
  }

  internal static function requireKinematics(compiler:ProgramCompiler):ManipulatorKinematics
    return compiler.solver as? ManipulatorKinematics
      ?? throw Exception("Welding plan runner requires ManipulatorKinematics");
}
