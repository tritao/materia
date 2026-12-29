package materia.motion.trajectory;

import TrajectoryCore;
import materia.motion.event.EventValue;
import materia.motion.event.HoldPolicy;
import materia.motion.event.TimedEvent;
import materia.motion.trajectory.PlanDiagnostic.PlanCheckResult;
import runtime.memory.NativeSpan;
import runtime.memory.NativeSpanOwner;
import std.Int64;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;

/** Initial joint position, velocity and acceleration for `ExecutionPlan.create`. */
typedef ExecutionPlanStart = {
  positions:Array<Float>,
  velocities:Array<Float>,
  accelerations:Array<Float>
}

/** Per-joint admission tolerances for `ExecutionPlan.create`. */
typedef ExecutionPlanTolerances = {
  position:Array<Float>,
  velocity:Array<Float>,
  acceleration:Array<Float>
}

private typedef ExecutionPlanStartState = {
  var positions:Array<Float>;
  var velocities:Array<Float>;
  var accelerations:Array<Float>;
  var positionTolerances:Array<Float>;
  var velocityTolerances:Array<Float>;
  var accelerationTolerances:Array<Float>;
}

/**
  Validated, immutable native trajectory with explicit start-state
  assumptions. Its segments stay in native memory: the `segment*` spans read
  them in place while the plan is alive, and `segments()` copies them out.
 **/
class ExecutionPlan extends NativeSpanOwner implements TimedJointTrajectory {
  var context:Null<ExecutionPlanContext> = null;
  /** What a plan check found, set by the compiler that made the plan when it ran one. */
  public var checked:Null<PlanCheckResult> = null;
  /** False only for a certified publication cut inside continuous motion. */
  public private(set) var endsAtRest:Bool = true;

  /** Marks this plan as a publication cut inside continuous motion: a successor must follow it, so it does not end
      at rest. Certification calls it once, on the plan it has just created; there is no way back. */
  public function markContinuing():Void endsAtRest = false;
  /** Validation claims carried with this plan's telemetry. */
  public function guarantees():ValidationGuarantees return report.guarantees();
  /** Host identity is shared only by retained owners, independent of caller plan IDs. */
  public private(set) var publicationIdentity:{} = {};
  public final planId:Int64;
  public final modelRevision:Int64;
  public final calibrationRevision:Int64;
  public final trajectoryRevision:Int64;
  public final requiredCapabilities:Int64;
  public final planningAuthority:Int;
  public final durationNs:Int64;
  public final durationSeconds:Float;
  public function duration():Float return durationSeconds;
  public final jointCount:Int;
  final storedEvents:Array<TimedEvent>;
  public var events:ReadonlyArray<TimedEvent> {
    get return storedEvents;
  }
  final storedStartPositions:Array<Float>;
  final storedStartVelocities:Array<Float>;
  final storedStartAccelerations:Array<Float>;
  final storedPositionTolerances:Array<Float>;
  final storedVelocityTolerances:Array<Float>;
  final storedAccelerationTolerances:Array<Float>;

  private function new(final owner:Ownedmk_plan_handle,
      public final report:ValidationReport,
      start:ExecutionPlanStartState) {
    super();
    storedStartPositions = start.positions.copy();
    storedStartVelocities = start.velocities.copy();
    storedStartAccelerations = start.accelerations.copy();
    storedPositionTolerances = start.positionTolerances.copy();
    storedVelocityTolerances = start.velocityTolerances.copy();
    storedAccelerationTolerances = start.accelerationTolerances.copy();
    final info = new mk_plan_info();
    info.set_struct_size(mk_plan_info.byteSize());
    check(TrajectoryCore.mk_plan_get_info(owner.borrow(), info), "plan.info");
    planId = info.get_plan_id();
    modelRevision = info.get_model_revision();
    calibrationRevision = info.get_calibration_revision();
    trajectoryRevision = info.get_trajectory_revision();
    requiredCapabilities = info.get_required_capabilities();
    planningAuthority = info.get_planning_authority();
    durationNs = info.get_duration_ns();
    durationSeconds = Int64.toFloat(durationNs) * 1e-9;
    jointCount = info.get_joint_count();
    storedEvents = [];
    for (index in 0...info.get_event_count()) {
      final nativeEvent = new mk_timed_event();
      check(TrajectoryCore.mk_plan_get_event(owner.borrow(), index, nativeEvent), "plan.event");
      final channel = StringBuilder();
      for (i in 0...TrajectoryCoreConstants.MK_EVENT_CHANNEL_BYTES) {
        final code = nativeEvent.get_channel(i);
        if (code == 0) break;
        channel.appendChar(code);
      }
      final nativeValue = nativeEvent.get_value();
      final value = switch nativeValue.get_kind() {
        case TrajectoryCoreConstants.MK_EVENT_DIGITAL:
          EventValue.Digital(nativeValue.get_digital() != 0);
        case TrajectoryCoreConstants.MK_EVENT_ANALOG:
          EventValue.Analog(nativeValue.get_analog());
        case TrajectoryCoreConstants.MK_EVENT_PROCESS:
          final command = StringBuilder();
          for (i in 0...TrajectoryCoreConstants.MK_EVENT_COMMAND_BYTES) {
            final code = nativeValue.get_command(i);
            if (code == 0) break;
            command.appendChar(code);
          }
          EventValue.Process(command.toString(), nativeValue.get_argument());
        default:
          throw "Unknown native event value";
      };
      final hold = switch nativeEvent.get_hold_policy() {
        case TrajectoryCoreConstants.MK_EVENT_SAFE_WHILE_HELD:
          HoldPolicy.SafeWhileHeld;
        case TrajectoryCoreConstants.MK_EVENT_RESTORE_ON_RESUME:
          HoldPolicy.RestoreOnResume;
        default:
          HoldPolicy.Keep;
      };
      storedEvents.push(TimedEvent(nativeEvent.get_time_ns(), channel.toString(), value, hold));
    }
  }

  /** Coefficients stored per joint and segment in `segmentCoefficients`: degree zero through five. */
  public static inline final COEFFICIENT_STRIDE = TrajectoryCoreConstants.MK_MAX_DEGREE + 1;

  /** Native polynomial snapshot for normal-planner retiming. Plan claims,
   * events and context remain with this immutable source owner.
   */
  public function copyTrajectory():Trajectory {
    final copied = TrajectoryCore.mk_plan_copy_trajectory(live());
    check(copied.status, "plan.copyTrajectory");
    return Trajectory(copied.out_trajectory);
  }
  /** Each segment's start, in nanoseconds from the plan's start. */
  public function segmentStarts():NativeSpan<Int64> return TrajectoryCore.mk_plan_segment_starts(live()).ownedBy(this);

  public function segmentDurations():NativeSpan<Int64> return TrajectoryCore.mk_plan_segment_durations(live())
    .ownedBy(this);

  public function segmentDegrees():NativeSpan<Int> return TrajectoryCore.mk_plan_segment_degrees(live()).ownedBy(this);

  /**
    Joint `j`'s coefficient of power `p` in segment `i` is at
    `(i * jointCount + j) * COEFFICIENT_STRIDE + p`, zero above the segment's degree.
   **/
  public function segmentCoefficients():NativeSpan<Float> return TrajectoryCore.mk_plan_segment_coefficients(live())
    .ownedBy(this);

  /** Copies the segments out of native memory. */
  public function segments():Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> {
    final starts = segmentStarts(),
      durations = segmentDurations(),
      degrees = segmentDegrees(),
      coefficients = segmentCoefficients();
    return [for (index in 0...starts.length()) {
      timeFromStartNs: starts.get(index), durationNs: durations.get(index),
      coefficients: [for (joint in 0...jointCount) [for (power in 0...degrees.get(index)
        + 1) coefficients.get((index * jointCount + joint) * COEFFICIENT_STRIDE + power)]]
    }];
  }

  function live():mk_plan_handle {
    if (isClosed()) throw "Native plan has been disposed";
    return owner.borrow();
  }

  /** Takes independently owned provenance only after all compiler checks pass. */
  public function attachContext(value:ExecutionPlanContext):Void {
    if (isClosed()
      || context != null || value == null) {
      throw "Plan context must be attached once to a live certified plan";
    }
    context = value;
  }

  public function retainContext():Null<ExecutionPlanContext> {
    live();
    return context?.retain();
  }

  /** A separately disposable owner of this same immutable certified plan. */
  public function retain():ExecutionPlan {
    final retained = TrajectoryCore.mk_plan_retain(live());
    check(retained.status, "plan.retain");
    final result = ExecutionPlan(retained.out_retained, report, {
      positions: storedStartPositions,
      velocities: storedStartVelocities,
      accelerations: storedStartAccelerations,
      positionTolerances: storedPositionTolerances,
      velocityTolerances: storedVelocityTolerances,
      accelerationTolerances: storedAccelerationTolerances
    });
    try {
      result.publicationIdentity = publicationIdentity;
      result.endsAtRest = endsAtRest;
      result.checked = checked;
      if (context != null) result.context = context.retain();
      return result;
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
  }

  public function startPositions():ReadonlyArray<Float> return storedStartPositions;
  public function startVelocities():ReadonlyArray<Float> return storedStartVelocities;
  public function startAccelerations():ReadonlyArray<Float> return storedStartAccelerations;
  public function positionTolerances():ReadonlyArray<Float> return storedPositionTolerances;
  public function velocityTolerances():ReadonlyArray<Float> return storedVelocityTolerances;
  public function accelerationTolerances():ReadonlyArray<Float> return storedAccelerationTolerances;

  /** Does not infer derivatives from degree-1 chords; callers supply the authored state. */
  public static function create(trajectory:Trajectory,
      limits:ValidationLimits,
      planId:Int64,
      startState:ExecutionPlanStart,
      tolerances:ExecutionPlanTolerances,
      ?events:Array<TimedEvent>):ExecutionPlan {
    final positions = startState.positions;
    final velocities = startState.velocities;
    final accelerations = startState.accelerations;
    final positionTolerances = tolerances.position;
    final velocityTolerances = tolerances.velocity;
    final accelerationTolerances = tolerances.acceleration;
    final count = trajectory.jointCount();
    if (count != limits.jointCount || positions.length != count || velocities.length != count
      || accelerations.length != count || positionTolerances.length != count || velocityTolerances.length != count
      || accelerationTolerances.length != count) {
      throw "Plan start-state joint count mismatch";
    }
    limits = limits.withStartTolerance(positionTolerances);
    final start = new mk_start_state();
    start.set_struct_size(mk_start_state.byteSize());
    start.set_joint_count(count);
    for (joint in 0...count) {
      start.set_position(joint, positions[joint]);
      start.set_velocity(joint, velocities[joint]);
      start.set_acceleration(joint, accelerations[joint]);
      start.set_position_tolerance(joint, positionTolerances[joint]);
      start.set_velocity_tolerance(joint, velocityTolerances[joint]);
      start.set_acceleration_tolerance(joint, accelerationTolerances[joint]);
    }
    final spec = new mk_plan_spec();
    spec.set_struct_size(mk_plan_spec.byteSize());
    spec.set_plan_id(planId);
    spec.set_model_revision(limits.modelRevision);
    spec.set_calibration_revision(limits.calibrationRevision);
    spec.set_required_capabilities(Int64.ofInt(TrajectoryCoreConstants.MK_CAP_TIMED_TRAJECTORY));
    final authored = events ?? [];
    if (authored.length > TrajectoryCoreConstants.MK_MAX_PLAN_EVENTS) throw "Too many timed events in plan";
    if (authored.length > 0) {
      spec.set_required_capabilities(Int64.ofInt(TrajectoryCoreConstants.MK_CAP_TIMED_TRAJECTORY
        | TrajectoryCoreConstants.MK_CAP_EVENTS));
    }
    spec.set_event_count(authored.length);
    var previous = Int64.ofInt(0);
    for (index in 0...authored.length) {
      final event = authored[index];
      if (event == null || Int64.compare(event.timeNs, previous) < 0) throw "Timed events must be sorted";
      previous = event.timeNs;
      final nativeEvent = new mk_timed_event();
      writeAscii(event.channel,
        TrajectoryCoreConstants.MK_EVENT_CHANNEL_BYTES,
        (i, code) -> nativeEvent.set_channel(i, code));
      nativeEvent.set_time_ns(event.timeNs);
      nativeEvent.set_hold_policy(switch event.holdPolicy {
        case Keep:
          TrajectoryCoreConstants.MK_EVENT_KEEP;
        case SafeWhileHeld:
          TrajectoryCoreConstants.MK_EVENT_SAFE_WHILE_HELD;
        case RestoreOnResume:
          TrajectoryCoreConstants.MK_EVENT_RESTORE_ON_RESUME;
      });
      final nativeValue = new mk_event_value();
      switch event.value {
        case Digital(enabled):
          nativeValue.set_kind(TrajectoryCoreConstants.MK_EVENT_DIGITAL);
          nativeValue.set_digital(enabled ? 1 : 0);
        case Analog(number):
          nativeValue.set_kind(TrajectoryCoreConstants.MK_EVENT_ANALOG);
          nativeValue.set_analog(number);
        case Process(command, argument):
          nativeValue.set_kind(TrajectoryCoreConstants.MK_EVENT_PROCESS);
          writeAscii(command,
            TrajectoryCoreConstants.MK_EVENT_COMMAND_BYTES,
            (i, code) -> nativeValue.set_command(i, code));
          nativeValue.set_argument(argument);
      }
      nativeEvent.set_value(nativeValue);
      spec.set_events(index, nativeEvent);
    }
    spec.set_planning_authority(TrajectoryCoreConstants.MK_AUTHORITY_MATERIA);
    spec.set_start_state(start);
    final nativeReport = new mk_validation_report();
    nativeReport.set_struct_size(mk_validation_report.byteSize());
    final created = TrajectoryCore.mk_plan_create(trajectory.owner.borrow(), spec, limits.nativeValue(), nativeReport);
    if (created.status
      == TrajectoryCoreConstants.MK_ERROR_LIMIT) {
      throw PlanLimitError(ValidationReport(nativeReport));
    }
    check(created.status, "plan.create");
    return ExecutionPlan(created.out_plan, ValidationReport(nativeReport), {
      positions: positions,
      velocities: velocities,
      accelerations: accelerations,
      positionTolerances: positionTolerances,
      velocityTolerances: velocityTolerances,
      accelerationTolerances: accelerationTolerances
    });
  }

  /** Evaluates the same native state while copying only joint positions. */
  public function evaluatePositions(timeSeconds:Float):Array<Float> {
    final positions:Array<Float> = [];
    evaluatePositionsInto(timeSeconds, positions);
    return positions;
  }

  /** Evaluates into caller-owned storage, resized to exactly this plan's joints. */
  public function evaluatePositionsInto(timeSeconds:Float, positions:Array<Float>):Void {
    if (positions == null) throw "Plan position output must not be null";
    if (isClosed()) throw "Native plan has been disposed";
    final state = TrajectoryStateBuffer.acquire();
    defer TrajectoryStateBuffer.release();
    check(TrajectoryCore.mk_plan_evaluate(owner.borrow(), Trajectory.nanoseconds(timeSeconds), state),
      "plan.evaluate");
    TrajectoryStateBuffer.copyPositionsInto(positions);
  }

  public function evaluate(timeSeconds:Float):TrajectoryState {
    if (isClosed()) throw "Native plan has been disposed";
    return evaluateNanoseconds(Trajectory.nanoseconds(timeSeconds));
  }

  /** The same native sampler without a floating-point clock round-trip. */
  public function evaluateNanoseconds(timeNs:Int64):TrajectoryState {
    if (isClosed()) throw "Native plan has been disposed";
    if (Int64.compare(timeNs, Int64.ofInt(0)) < 0) throw "Negative native plan time";
    final state = TrajectoryStateBuffer.acquire();
    defer TrajectoryStateBuffer.release();
    check(TrajectoryCore.mk_plan_evaluate(owner.borrow(), timeNs, state), "plan.evaluate");
    final result = TrajectoryStateBuffer.copyOut();
    return result;
  }

  override function release():Void {
    final previous = context;
    context = null;
    defer owner.close();
    previous?.dispose();
  }

  static function check(status:Int, operation:String):Void {
    if (status != TrajectoryCoreConstants.MK_OK) throw '$operation failed with MotionKit error $status';
  }

  static function writeAscii(value:String, capacity:Int, write:(Int, Int) -> Void):Void {
    if (value == null) throw "Event text does not fit native ABI";
    final bytes = value.utf8Bytes();
    if (bytes.length == 0 || bytes.length >= capacity) throw "Event text does not fit native ABI";
    for (i in 0...bytes.length) {
      final code = bytes.get(i);
      if (code <= ' '.code || code > '~'.code) throw "Native events need printable ASCII text";
      write(i, code);
    }
  }
}
