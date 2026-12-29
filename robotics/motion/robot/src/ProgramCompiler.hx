package materia.motion.robot;

import materia.motion.event.TimedEvent;
import materia.motion.kinematics.AffineJointMap.AffineCoordinates;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.RuledKinematics;
import materia.motion.path.PosePath;
import materia.motion.planner.AffinePathTiming;
import materia.motion.planner.JointPathSamples;
import materia.motion.planner.PathTimingBackend;
import materia.motion.planner.ToppraPathTiming;
import materia.motion.program.MotionProgram;
import materia.motion.robot.TimedMotionTransforms.MotionFilterSettings;
import materia.motion.robot.TrajectoryClearanceProof.ClearanceEvent;
import materia.motion.trajectory.ExecutionPlan;
import materia.motion.trajectory.InputShaper;
import materia.motion.trajectory.ShaperImpulses;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.ValidationLimits;
import materia.robot.model.JointCoupling;
import materia.spatial.Transform3;
import std.Int64;
import std.collections.ReadonlyArray;

/** Per-joint velocity, acceleration, jerk limits, jerk provenance and start tolerances for `ProgramCompiler`. */
typedef ProgramCompilerLimits = {
  maxVelocity:Array<Float>,
  maxAcceleration:Array<Float>,
  maxJerk:Array<Float>,
  jerkProvenance:Array<String>,
  startTolerances:StartTolerances
}

/** Optional timing backend, resolutions, tolerances, planner and couplings for `ProgramCompiler`. */
typedef ProgramCompilerOptions = {
  ?timing:PathTimingBackend,
  ?cartesianResolution:Float,
  ?maxJointJump:Float,
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?ikTolerance:IkTolerance,
  ?jointPathPlanner:JointPathPlanner,
  ?perJointMaxJump:Array<Float>,
  ?jointIds:Array<String>,
  ?couplings:Array<JointCoupling>,
  ?controllerPeriodSeconds:Float
}

/** Lowers an authored program to validated, exact-stop plans. */
class ProgramCompiler {
  public final cartesianResolution:Float;
  public final positionTolerance:Float;
  public final orientationTolerance:Float;
  internal final controllerPeriodSeconds:Float;
  public final timing:PathTimingBackend;
  public final maxVelocity:Array<Float>;
  public final maxAcceleration:Array<Float>;
  public final maxJerk:Array<Float>;
  /** One stated source per planning jerk ceiling; required by jerk-bounded path timing. */
  public final jerkProvenance:Array<String>;
  /** Planning defaults exposed to callers alongside the drive check's physical assumptions. */
  public var planningAssumptions:Array<String> = [];
  public final startTolerances:StartTolerances;
  /** The speed scale of the program being compiled. */

  public final maxJointJump:Float;
  public final perJointMaxJump:Array<Float>;
  /** The couplings as one projection (a follower is the sum of its terms, each after the joints it follows), or null for none. */
  internal final projection:Null<CouplingProjection>;
  public final ikTolerance:IkTolerance;
  public final jointPathPlanner:Null<JointPathPlanner>;
  internal final jointIds:Null<Array<String>>;
  internal final couplings:Null<Array<JointCoupling>>;
  internal var configurationConstraint:Null<ConfigurationConstraint> = null;
  /**
   * The plan check every compiled program goes through, or null for none, for simulation and device.
   * Its findings are on `ExecutionPlan.checked`. Direct MotionSystem moves and live ServoSession
   * plan chunks run their checks at their submission boundaries.
   */
  public var planCheck:Null<PlanCheck> = null;
  /** Linear motor sums for machines whose axis velocities use the single-axis envelope. */
  public var motorSpace:Null<MotorSpaceConstraints> = null;
  /**
    When positive, runs of a lowered path's segments are merged into one quintic each, up to this long, where the
    quintic stays inside the path's remaining approximation budget. A printer's curves lower to thousands of segments a second, which would
    fill the robot's queue and a device's link; the default of zero leaves a path as it was lowered.
   **/
  public var mergeSegmentsSeconds:Float = 0.0;
  /** Maximum continuous path publication duration, supplied by the owning planner. Null leaves it unbounded. */
  public var maximumPathPlanSeconds:Null<Float> = null;
  /** Transient control reserve; never retained as generating-limit provenance. */
  public var publicationClock:Null<PublishedPathClockSettings> = null;
  /** Optional pure, worker-safe budget factory for other kinematics; affine XYZ paths derive theirs from geometry. */
  public var mergeBudgetForMotion:Null<(PendingMotion) -> Null<MergeErrorBudget>> = null;
  /** Requested merges retained as authored because no positive geometric remainder could be proved. */
  public var mergeBudgetRefusals:Int = 0;
  /**
    How many plans were built from the lowered path because their merged form broke a limit, and why the last one did. A
    plan that was not merged (merging off, a joint move) is not a refusal.
   **/
  public var mergeRefusals:Int = 0;
  public var lastMergeRefusal:String = "";
  /**
    The impulses each joint's motion is convolved with (see `shapeJoints`), in joint order; null shapes nothing. Their
    amplitudes are positive and add up to one, so shaping blends delayed copies of a plan's motion and cannot raise a
    velocity or an acceleration past the limits the plan was timed for.
   **/
  internal var shaping:Null<Array<ShaperImpulses>> = null;
  /** Unaligned, snapshotted families; each immutable path chooses its active support. */
  internal var shapingSources:Null<Array<Null<ShaperImpulses>>> = null;
  /** How far the shaped motion lags the lowered one on average, seconds: every joint is lined up to this. */
  internal var shapingDelay:Float = 0.0;
  /** The shaped plan's extra length: the longest impulse delay, seconds. */
  internal var shapingTail:Float = 0.0;
  /** Bound on how far shaping can move the tool from the lowered motion delayed by `shapingDelay`, metres. */
  internal var shapingDeviation:Float = 0.0;
  /** Seconds a path's distance-driven joint (an extruder) runs ahead of the flow it feeds; 0 is off. */
  public var pressureAdvance:Float = 0.0;
  /** The window, seconds, over which the driven joint's velocity is averaged for the advance. */
  public var pressureAdvanceWindow:Float = 0.04;
  /** Pure, worker-safe event scheduling on the actual timed path section.
   * Distances/events use whole-operation coordinates; times are section-local. */
  public var pathEventSchedule:Null<(Int,
    Float, Bool, Array<Float>, Array<Float>,
    Array<materia.motion.event.PathEvent>) -> Array<materia.motion.event.PathEvent>> = null;

  /** Process sections reject a time-law retry or stretch after refinement. */
  public var requireFeasiblePath:Null<(Int) -> Bool> = null;

  /**
   * Changes to the cell during the program, per op (grasps, places, contact windows; COLLISION.md
   * CL-D9). Validation replays them in time order through the planner's clearance world, which must
   * then be a `ClearanceScene`.
   */
  public var clearanceEvents:Array<ClearanceEvent> = [];
  /** How deep the conservative clearance check of a joint or generated move bisects (CL4b). */
  public var clearanceDepthLimit:Int = 16;
  /** Maximum task rotation per selection sample, in radians; clearance is certified separately. */
  public var angularResolution:Float = 0.25;
  /** Plans the path of a joint move whose options ask for it (`MotionOptions.planned`; COLLISION.md CL7). */
  public var motionPlanner:Null<materia.motion.planner.MotionPlanner> = null;
  /**
   * Certifies the curved motion of planned joint moves joined by `Blend.FlyBy`; it must be the
   * space `motionPlanner` checks its edges in. Without it a fly-by stops at its target.
   */
  public var flyByCertificate:Null<materia.motion.planner.BoxClearanceSpace> = null;

  /** Sampling budgets retained here for callers of the compiler's existing API. */
  public static inline final MAX_SECTION_SAMPLES = PathSampler.MAX_SECTION_SAMPLES;
  public static inline final MAX_AFFINE_SECTION_SAMPLES = PathSampler.MAX_AFFINE_SECTION_SAMPLES;

  /** Split a path at authored task-velocity discontinuities, preserving section distances. */
  public static function timingSections(path:PosePath):Array<{path:PosePath,
    offset:Float}> return PathSampler.timingSections(path);

  public function shapeJoints(shapers:Null<Array<Null<InputShaper>>>):Void {
    final coordinated = ProgramShaping.coordinate(shapers,
      maxVelocity,
      maxAcceleration,
      ProgramPathLowering.toolPointMap(this));
    shapingSources = coordinated.sources;
    shaping = coordinated.impulses;
    shapingDelay = coordinated.delay;
    shapingTail = coordinated.tail;
    shapingDeviation = coordinated.deviation;
  }

  /**
    Gives `into` (a compiler of the same machine: a worker's, or one with another joint path planner) every setting of
    this one that is not a constructor argument, so the two cannot plan differently. Every such setting is copied here
    and only here: a setting left out of one factory once planned every print on the planner thread without pressure
    advance.
   **/
  function copySettings(into:ProgramCompiler):Void {
    into.planningAssumptions = planningAssumptions.copy();
    into.planCheck = planCheck?.fork();
    into.motorSpace = motorSpace;
    into.mergeSegmentsSeconds = mergeSegmentsSeconds;
    into.maximumPathPlanSeconds = maximumPathPlanSeconds;
    into.publicationClock = publicationClock;
    into.mergeBudgetForMotion = mergeBudgetForMotion;
    into.shaping = shaping;
    into.shapingDelay = shapingDelay;
    into.shapingTail = shapingTail;
    into.shapingDeviation = shapingDeviation;
    into.shapingSources = shapingSources;
    into.pressureAdvance = pressureAdvance;
    into.pressureAdvanceWindow = pressureAdvanceWindow;
    into.pathEventSchedule = pathEventSchedule;
    into.requireFeasiblePath = requireFeasiblePath;
    into.clearanceEvents = clearanceEvents.copy();
    into.clearanceDepthLimit = clearanceDepthLimit;
    into.motionPlanner = motionPlanner;
    into.flyByCertificate = flyByCertificate;
    into.angularResolution = angularResolution;
  }

  /** Preserve compiler limits/checks while timing an already selected route. */
  public function withJointPathPlanner(planner:JointPathPlanner):ProgramCompiler {
    if (planner == null) throw "A replacement joint path planner is required";
    final result = ProgramCompiler(solver,
      limits,
      frameId,
      {
        maxVelocity: maxVelocity,
        maxAcceleration: maxAcceleration,
        maxJerk: maxJerk,
        jerkProvenance: jerkProvenance,
        startTolerances: startTolerances
      },
      {
        timing: timing,
        cartesianResolution: cartesianResolution,
        maxJointJump: maxJointJump,
        positionTolerance: positionTolerance,
        orientationTolerance: orientationTolerance,
        ikTolerance: ikTolerance,
        jointPathPlanner: planner,
        perJointMaxJump: perJointMaxJump,
        jointIds: jointIds,
        couplings: couplings,
        controllerPeriodSeconds: controllerPeriodSeconds
      });
    copySettings(result);
    result.configurationConstraint = configurationConstraint;
    return result;
  }

  /**
   * This compiler for a planning thread, on a fork of its solver: the worker never shares solver
   * state with the caller, who keeps using the same kinematics while plans execute.
   */
  public function forWorker():ProgramCompiler {
    final forked = solver.fork();
    // The solver may be immutable, but planner diagnostics and compilation assumptions are worker-owned.
    final worker = ProgramCompiler(forked,
      limits,
      frameId,
      {
        maxVelocity: maxVelocity,
        maxAcceleration: maxAcceleration,
        maxJerk: maxJerk,
        jerkProvenance: jerkProvenance,
        startTolerances: startTolerances
      },
      {
        timing: timing,
        cartesianResolution: cartesianResolution,
        maxJointJump: maxJointJump,
        positionTolerance: positionTolerance,
        orientationTolerance: orientationTolerance,
        ikTolerance: ikTolerance,
        jointPathPlanner: jointPathPlanner?.withSolver(forked),
        perJointMaxJump: perJointMaxJump,
        jointIds: jointIds,
        couplings: couplings,
        controllerPeriodSeconds: controllerPeriodSeconds
      });
    // The worker plans one program in order, so it remembers which way each axis last moved (`planningAssumptions`).
    copySettings(worker);
    worker.configurationConstraint = configurationConstraint == null ? null : ConfigurationConstraint(forked,
      configurationConstraint.configuration);
    return worker;
  }

  public function new(public final solver:KinematicsSolver,
      public final limits:ValidationLimits,
      public final frameId:String,
      jointLimits:ProgramCompilerLimits,
      ?options:ProgramCompilerOptions) {
    if (jointLimits == null) throw "Program compiler joint limits are required";
    final maxVelocity = jointLimits.maxVelocity;
    final maxAcceleration = jointLimits.maxAcceleration;
    final maxJerk = jointLimits.maxJerk;
    final jerkProvenance = jointLimits.jerkProvenance;
    final startTolerances = jointLimits.startTolerances;
    final timing = options?.timing;
    final cartesianResolution = options?.cartesianResolution ?? 0.01;
    final maxJointJump = options?.maxJointJump ?? 0.5;
    final positionTolerance = options?.positionTolerance ?? 0.005;
    final orientationTolerance = options?.orientationTolerance ?? 0.02;
    final ikTolerance = options?.ikTolerance;
    final jointPathPlanner = options?.jointPathPlanner;
    final perJointMaxJump = options?.perJointMaxJump;
    final jointIds = options?.jointIds;
    final couplings = options?.couplings;
    final controllerPeriodSeconds = options?.controllerPeriodSeconds ?? 0.01;
    this.cartesianResolution = cartesianResolution;
    this.positionTolerance = positionTolerance;
    this.orientationTolerance = orientationTolerance;
    this.controllerPeriodSeconds = controllerPeriodSeconds;
    if (solver == null || limits == null || solver.jointCount()
      != limits.jointCount) {
      throw "Program compiler needs matching kinematics and validation limits";
    }
    if (frameId == null || frameId.trim() == "") throw "Program compiler needs a frame ID";
    if (!Math.isFinite(controllerPeriodSeconds)
      || controllerPeriodSeconds <= 0.0) {
      throw "Program compiler controller period must be finite and positive";
    }
    final count = limits.jointCount;
    if (startTolerances == null) throw "Program compiler start tolerances are required";
    startTolerances.validate(count);
    for (vector in [maxVelocity, maxAcceleration, maxJerk]) {
      if (vector == null || vector.length != count) throw "Program compiler joint-limit counts must match";
      for (value in vector) {
        if (!Math.isFinite(value)
          || value <= 0.0) {
          throw "Program compiler joint limits must be finite and positive";
        }
      }
    }
    for (value in [cartesianResolution,
      maxJointJump, positionTolerance, orientationTolerance]) {
      if (!Math.isFinite(value)
        || value <= 0.0) {
        throw "Program compiler resolution and tolerances must be finite and positive";
      }
    }
    this.maxVelocity = maxVelocity.copy();
    this.maxAcceleration = maxAcceleration.copy();
    if (jerkProvenance == null
      || jerkProvenance.length != count) {
      throw "Program compiler needs one stated jerk source per joint";
    }
    for (source in jerkProvenance) {
      if (source == null
        || source.trim() == "") {
        throw "Program compiler jerk sources must be nonempty";
      }
    }
    this.maxJerk = maxJerk.copy();
    this.jerkProvenance = jerkProvenance.copy();
    this.startTolerances = StartTolerances(startTolerances.position,
      startTolerances.velocity,
      startTolerances.acceleration);
    final rawMap = solver.affineMap();
    final toolMap = rawMap != null && rawMap.coordinates == AffineCoordinates.ToolPoint ? rawMap : null;
    this.timing = timing ?? (if (toolMap == null) ToppraPathTiming() else AffinePathTiming(1e-6,
      toolMap));
    this.maxJointJump = maxJointJump;
    if (perJointMaxJump != null
      && perJointMaxJump.length != count) {
      throw "Program compiler joint jump limit count must match joints";
    }
    this.perJointMaxJump = perJointMaxJump?.copy() ?? [for (_ in 0...count) maxJointJump];
    for (jump in this.perJointMaxJump) {
      if (!Math.isFinite(jump)
        || jump <= 0.0) {
        throw "Program compiler joint jump limits must be finite and positive";
      }
    }
    var projected:Null<CouplingProjection> = null;
    if (couplings != null) {
      if (jointIds == null
        || jointIds.length != count) {
        throw "Program compiler couplings need joint IDs in solver order";
      }
      final terms:Array<{leader:Int, follower:Int, ratio:Float, offset:Float}> = [];
      for (coupling in couplings) {
        final leader = jointIds.indexOf(coupling.leader);
        final follower = jointIds.indexOf(coupling.follower);
        if (leader < 0 || follower < 0) throw 'Program compiler coupling "${coupling.id}" references an unknown joint';
        terms.push({leader: leader, follower: follower, ratio: coupling.ratio, offset: coupling.offset});
      }
      projected = CouplingProjection.of(terms, count);
      if (projected.isEmpty()) projected = null;
    }
    projection = projected;
    this.jointIds = jointIds?.copy();
    final clock = limits.clockAdmission();
    clock?.validateCoordinates(this.jointIds);
    this.couplings = couplings?.copy();
    this.ikTolerance = ikTolerance ?? IkTolerance();
    this.jointPathPlanner = jointPathPlanner ?? defaultJointPathPlanner(solver);
  }

  static function defaultJointPathPlanner(solver:KinematicsSolver):Null<JointPathPlanner> {
    if (solver is RuledKinematics) return RuledJointPathPlanner(solver);
    if (solver is AxisKinematics) return AxisJointPathPlanner(solver);
    if ((solver is EaikKinematics))
      return StructuredJointPathPlanner.forGroup(solver.manipulator);
    final adapter = solver as? ManipulatorKinematics;
    if (adapter != null) {
      // A seven-joint arm keeps its swivel resolver until the ladder has a
      // swivel coordinate. Any other group with external axes, or a six-axis
      // arm, plans its redundancy through the ladder.
      if (!adapter.manipulator.redundant()
        && (adapter.jointCount() == 6 || adapter.manipulator.external.contains(true))) {
        return StructuredJointPathPlanner.forGroup(adapter.manipulator, adapter);
      }
    }
    return null;
  }

  /**
    Plans `program` from `initialQ`. With `firstOp`, ops before it are taken
    as done and the rest is planned, keeping their op indices.
   **/
  public function compile(program:MotionProgram,
      initialQ:Array<Float>, firstPlanId:Int64, firstOp:Int = 0):CompiledProgram {
    final blocks = ProgramBlocks();
    final compilation = begin(program, initialQ, firstPlanId, firstOp, blocks);
    try {
      while (compilation.step()) {}
    } catch (error:Exception) {
      compilation.dispose();
      blocks.dispose();
      throw error;
    }
    return CompiledProgram(blocks.finishedBlocks(), blocks.notes);
  }

  /** Starts planning `program` one op at a time into `sink`; see `ProgramCompilation`. */
  public function begin(program:MotionProgram,
      initialQ:Array<Float>, firstPlanId:Int64, firstOp:Int, sink:ProgramSink):ProgramCompilation {
    if (program == null || initialQ == null
      || initialQ.length != solver.jointCount()) {
      throw "Program compiler needs a program and complete start position";
    }
    for (value in initialQ) {
      if (!Math.isFinite(value)) throw "Non-finite program start position";
    }
    resetClearanceScene();
    var compiler = this;
    final pin = program.configuration;
    if (pin != null) {
      if (jointPathPlanner == null) throw "Configuration-pinned program requires a joint path planner";
      compiler = withJointPathPlanner(jointPathPlanner.withConfiguration(pin));
      compiler.configurationConstraint = ConfigurationConstraint(solver, pin);
    }
    compiler.configurationConstraint?.require(initialQ);
    return ProgramCompilation(compiler, program, initialQ, firstPlanId, firstOp, sink);
  }

  /** The stopped joint transition used for free path entry/exit checks.
   * Caller owns and must dispose the returned trajectory. */
  public function generateEntry(from:Array<Float>, to:Array<Float>):Trajectory
    return ProgramJointMoves.generateEntry(this, from, to);

  /** Normal-planner rest start of retained materialized publications. */
  public function restartPublished(sources:Array<ExecutionPlan>,
      sourceNs:Int64,
      settings:PublishedPathClockSettings,
      id:Int64):Null<ExecutionPlan>
    return ProgramPlanBuilder.restartPublished(this, sources, sourceNs, settings, id);

  /** Finishes the pending motion as a plan and delivers it. */
  internal function retire(c:ProgramCompilation):Void {
    final pending = c.pending;
    if (pending == null) return;
    final plan = ProgramPlanBuilder.finish(this, pending, c.nextId);
    try {
      final accept = pending.accept;
      if (accept != null) accept(plan);
    } catch (error:Exception) {
      plan.dispose();
      throw error;
    }
    c.sink.plan(plan,
      pending.opIndex,
      ProgramSectionLowering.pathLength(pending),
      pending.opDistances(),
      pending.times.copy());
    c.nextId = Int64.add(c.nextId, Int64.ofInt(1));
    c.pending = null;
  }

  /** Ends the current block at a barrier. */
  internal function barrier(c:ProgramCompilation, barrier:ProgramBarrier):Void {
    retire(c);
    ProgramSectionLowering.retireOutputs(this, c);
    c.sink.barrier(barrier);
  }

  /** Plans the next op of `c`; at the end, finishes its last plan and block. Returns false once done. */
  internal function advance(c:ProgramCompilation):Bool {
    if (c.done) return false;
    final program = c.program;
    try {
      if (c.streaming != null) {
        retire(c);
        ProgramSectionLowering.advanceStreaming(this, c);
        return true;
      }
      if (c.sectionCursor != null || c.sectionIndex < c.sections.length) {
        ProgramSectionLowering.lowerSection(this, c);
        return true;
      }
      c.sectionCurves = null;
      if (c.cursor >= program.ops.length) {
        retire(c);
        ProgramSectionLowering.retireOutputs(this, c);
        c.markDone();
        c.sink.finish(c.nextId);
        return false;
      }
      final index = c.cursor++;
      if (c.skip > 0) {
        c.skip--;
        return true;
      }
      c.currentIndex = index;
      switch program.ops[index] {
        case MoveJ(target, options, blend):
          ProgramSectionLowering.lowerMoveJ(this, c, index, target, options, blend);
        case MoveL(pose, requestedFrame, feed, blend, freedom):
          ProgramSectionLowering.lowerMoveL(this, c, index, pose,
            {requestedFrame: requestedFrame, feed: feed, blend: blend, freedom: freedom});
        case MoveC(via, endPose, requestedFrame, feed, blend, freedom):
          ProgramSectionLowering.lowerMoveC(this, c, index, via, endPose,
            {requestedFrame: requestedFrame, feed: feed, blend: blend, freedom: freedom});
        case FollowPath(path, requestedFrame, feed, events):
          ProgramSectionLowering.lowerFollowPath(this, c, index, path, requestedFrame, feed, events);
        case SetOutput(channel, value):
          final pending = c.pending;
          if (pending == null) c.leadingOutputs.push({channel: channel, value: value});
          else pending.events.push(TimedEvent(Trajectory.nanoseconds(pending.trajectory.durationSeconds()),
            channel,
            value));
        case Dwell(seconds):
          barrier(c, ProgramBarrier.Dwell(seconds));
        case WaitInput(channel, predicate, timeoutSeconds):
          barrier(c, ProgramBarrier.WaitInput(channel, predicate, timeoutSeconds));
      }
      return true;
    } catch (error:Exception) {
      final message = '$error';
      if (message.startsWith("Motion program op ")) throw error;
      throw 'Motion program op ${c.currentIndex}: $message';
    }
  }

  internal function filterSettings(?geometry:JointPathSamples):MotionFilterSettings
    return ProgramShaping.filterSettings(shaping,
      shapingSources,
      shapingDelay,
      pressureAdvance,
      pressureAdvanceWindow,
      geometry);

  internal function retimingBudget():Null<RetimingErrorBudget>
    return ProgramPlanBuilder.retimingBudget(this);

  function resetClearanceScene():Void {
    if (clearanceEvents.length == 0 || jointPathPlanner == null) return;
    final scene = jointPathPlanner.clearanceWorld() as? materia.robot.manipulation.ClearanceScene;
    if (scene != null) {
      scene.reset();
    }
  }

  /** Keep the follower polynomial exact after independent Hermite lowering. */
  internal function projectCouplings(source:Trajectory):Trajectory {
    final couplings = projection;
    return couplings?.trajectory(source) ?? source;
  }

  /** Sets every coupled joint to the sum of its terms, in dependency order. */
  internal function completeCoupled(q:Array<Float>):Void {
    projection?.complete(q);
  }
}

/** A planned motion waiting for the ops that may still add to it (internal to compilation). */
typedef PreparedProgramPath = {
  var jointPath:JointPathSamples;
  var limits:materia.motion.planner.PathTimingLimits;
  var positions:Array<Array<Float>>;
  var distances:Array<Float>;
  var geometryClearance:Bool;
  var refined:Bool;
}

/** Optional path sampling, blend reference and check timelines for a `PendingMotion`. */
typedef PendingMotionDetails = {
  ?distances:Array<Float>,
  ?times:Array<Float>,
  ?authoredPolyline:Array<Transform3>,
  ?blendTolerance:Float,
  ?taskSampleDistances:Array<Float>,
  ?checkDistances:Array<Float>,
  ?checkTimes:Array<Float>
}

class PendingMotion {
  public final startQ:Array<Float>;
  public final endQ:Array<Float>;
  public final distances:Array<Float>;
  public final times:Array<Float>;
  public final taskSampleDistances:Array<Float>;
  /** Path distances the task-space check inspects, and their exact times. */
  public final checkDistances:Array<Float>;
  public final checkTimes:Array<Float>;
  public final authoredPolyline:Null<Array<Transform3>>;
  /** Where this motion starts along its op's path, when the op is split at corners. */
  public var distanceOffset:Float = 0.0;
  /** The programmed speed of a path move in m/s, 0 for a joint move. */
  public var feed:Float = 0.0;
  public var startVelocity:Array<Float>;
  public var startAcceleration:Array<Float>;
  public var continues:Bool = false;
  public var filtered:Bool = false;
  public var filteredShaped:Bool = false;
  public var endDistance:Null<Float> = null;
  public var retainContext:Null<(Trajectory) -> materia.motion.trajectory.ExecutionPlanContext> = null;
  public var accept:Null<(ExecutionPlan) -> Void> = null;
  public var abandon:Null<() -> Void> = null;
  public var geometryClearance:Bool = false;
  public var geometryRefined:Bool = false;
  public var geometryCurve:Null<JointPathSamples> = null;
  public var geometryMergeBudget:Null<PathMergeBudget> = null;

  public final blendTolerance:Float;

  public function new(public final opIndex:Int,
      startQ:ReadonlyArray<Float>,
      endQ:Array<Float>,
      public final trajectory:Trajectory,
      public final events:Array<TimedEvent>,
      public final path:Null<PosePath>,
      ?details:PendingMotionDetails) {
    this.startQ = startQ.copy();
    this.endQ = endQ.copy();
    startVelocity = [for (_ in startQ) 0.0];
    startAcceleration = startVelocity.copy();
    this.distances = details?.distances ?? [];
    this.times = details?.times ?? [];
    this.blendTolerance = details?.blendTolerance ?? 0.0;
    this.taskSampleDistances = details?.taskSampleDistances ?? [];
    this.checkDistances = details?.checkDistances ?? [];
    this.checkTimes = details?.checkTimes ?? [];
    this.authoredPolyline = details?.authoredPolyline?.copy();
  }

  /** Path distances along the whole op. */
  public function opDistances():Array<Float> return [for (distance in distances) distanceOffset + distance];
}
