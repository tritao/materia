package motionkit.trajectory;


import TrajectoryCore;
import motionkit.event.EventValue;
import motionkit.event.HoldPolicy;
import motionkit.event.TimedEvent;
import motionkit.trajectory.PlanDiagnostic.PlanCheckResult;
import runtime.memory.NativeSpan;
import runtime.memory.NativeSpanOwner;
import std.Int64;
import std.text.StringBuilder;

/**
  Validated, immutable native trajectory with explicit start-state
  assumptions. Its segments stay in native memory: the `segment*` spans read
  them in place while the plan is alive, and `segments()` copies them out.
**/
class ExecutionPlan extends NativeSpanOwner implements TimedJointTrajectory {
  final owner:Ownedmk_plan_handle;
  var context:Null<ExecutionPlanContext> = null;
  public final report:ValidationReport;
  /** What a plan check found, set by the compiler that made the plan when it ran one. */
  public var checked:Null<PlanCheckResult> = null;
  /** False only for a certified publication cut inside continuous motion. */
  public var endsAtRest(default, null):Bool = true;

  /** Marks this plan as a publication cut inside continuous motion: a successor must follow it, so it does not end
      at rest. Certification calls it once, on the plan it has just created; there is no way back. */
  public function markContinuing():Void endsAtRest = false;
  /** Validation claims carried with this plan's telemetry. */
  public function guarantees():ValidationGuarantees return report.guarantees();
  /** Host identity is shared only by retained owners, independent of caller plan IDs. */
  public var publicationIdentity(default, null):{} = {};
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
  public var events(get, never):Array<TimedEvent>;
  final storedStartPositions:Array<Float>;
  final storedStartVelocities:Array<Float>;
  final storedStartAccelerations:Array<Float>;
  final storedPositionTolerances:Array<Float>;
  final storedVelocityTolerances:Array<Float>;
  final storedAccelerationTolerances:Array<Float>;

  private function new(owner:Ownedmk_plan_handle,
      report:ValidationReport,
      positions:Array<Float>,
      velocities:Array<Float>,
      accelerations:Array<Float>,
      pTol:Array<Float>,
      vTol:Array<Float>,
      aTol:Array<Float>) {
    super();
    this.owner = owner;
    this.report = report;
    storedStartPositions = positions.copy();
    storedStartVelocities = velocities.copy();
    storedStartAccelerations = accelerations.copy();
    storedPositionTolerances = pTol.copy();
    storedVelocityTolerances = vTol.copy();
    storedAccelerationTolerances = aTol.copy();
    var info = new mk_plan_info();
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
      var nativeEvent = new mk_timed_event();
      check(TrajectoryCore.mk_plan_get_event(owner.borrow(), index, nativeEvent), "plan.event");
      var channel = new StringBuilder();
      for (i in 0...TrajectoryCoreConstants.MK_EVENT_CHANNEL_BYTES) {
        var code = nativeEvent.get_channel(i);
        if (code == 0) break;
        channel.appendChar(code);
      }
      var nativeValue = nativeEvent.get_value();
      var value = switch nativeValue.get_kind() {
        case TrajectoryCoreConstants.MK_EVENT_DIGITAL:
          EventValue.Digital(nativeValue.get_digital() != 0);
        case TrajectoryCoreConstants.MK_EVENT_ANALOG:
          EventValue.Analog(nativeValue.get_analog());
        case TrajectoryCoreConstants.MK_EVENT_PROCESS:
          var command = new StringBuilder();
          for (i in 0...TrajectoryCoreConstants.MK_EVENT_COMMAND_BYTES) {
            var code = nativeValue.get_command(i);
            if (code == 0) break;
            command.appendChar(code);
          }
          EventValue.Process(command.toString(), nativeValue.get_argument());
        default:
          throw "Unknown native event value";
      };
      var hold = switch nativeEvent.get_hold_policy() {
        case TrajectoryCoreConstants.MK_EVENT_SAFE_WHILE_HELD:
          HoldPolicy.SafeWhileHeld;
        case TrajectoryCoreConstants.MK_EVENT_RESTORE_ON_RESUME:
          HoldPolicy.RestoreOnResume;
        default:
          HoldPolicy.Keep;
      };
      storedEvents.push(new TimedEvent(nativeEvent.get_time_ns(), channel.toString(), value, hold));
    }
  }

  function get_events():Array<TimedEvent> return storedEvents.copy();

  /** Coefficients stored per joint and segment in `segmentCoefficients`: degree zero through five. */
  public static inline final COEFFICIENT_STRIDE = TrajectoryCoreConstants.MK_MAX_DEGREE + 1;

  /** Native polynomial snapshot for normal-planner retiming. Plan claims,
   * events and context remain with this immutable source owner.
   */
  public function copyTrajectory():Trajectory {
    var copied = TrajectoryCore.mk_plan_copy_trajectory(live());
    check(copied.status, "plan.copyTrajectory");
    return new Trajectory(copied.out_trajectory);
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
    var starts = segmentStarts(),
      durations = segmentDurations(),
      degrees = segmentDegrees(),
      coefficients = segmentCoefficients();
    return [for (index in 0...starts.length()) {
      timeFromStartNs: starts.get(index), durationNs: durations.get(index),
      coefficients: [for (joint in 0...jointCount)[for (power in 0...degrees.get(index)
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
      || context != null || value == null) throw "Plan context must be attached once to a live certified plan";
    context = value;
  }

  public function retainContext():Null<ExecutionPlanContext> {
    live();
    return context == null ? null : context.retain();
  }

  /** A separately disposable owner of this same immutable certified plan. */
  public function retain():ExecutionPlan {
    var retained = TrajectoryCore.mk_plan_retain(live());
    check(retained.status, "plan.retain");
    var result = new ExecutionPlan(retained.out_retained,
      report,
      storedStartPositions,
      storedStartVelocities,
      storedStartAccelerations,
      storedPositionTolerances,
      storedVelocityTolerances,
      storedAccelerationTolerances);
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

  public function copyStartPositions():Array<Float> return storedStartPositions.copy();
  public function copyStartVelocities():Array<Float> return storedStartVelocities.copy();
  public function copyStartAccelerations():Array<Float> return storedStartAccelerations.copy();
  public function copyPositionTolerances():Array<Float> return storedPositionTolerances.copy();
  public function copyVelocityTolerances():Array<Float> return storedVelocityTolerances.copy();
  public function copyAccelerationTolerances():Array<Float> return storedAccelerationTolerances.copy();

  /** Does not infer derivatives from degree-1 chords; callers supply the authored state. */
  public static function create(trajectory:Trajectory,
      limits:ValidationLimits,
      planId:Int64,
      positions:Array<Float>,
      velocities:Array<Float>,
      accelerations:Array<Float>,
      positionTolerances:Array<Float>,
      velocityTolerances:Array<Float>,
      accelerationTolerances:Array<Float>,
      ?events:Array<TimedEvent>):ExecutionPlan {
    var count = trajectory.jointCount();
    if (count != limits.jointCount || positions.length != count || velocities.length != count
      || accelerations.length != count || positionTolerances.length != count || velocityTolerances.length != count
      || accelerationTolerances.length != count) throw "Plan start-state joint count mismatch";
    limits = limits.withStartTolerance(positionTolerances);
    var start = new mk_start_state();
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
    var spec = new mk_plan_spec();
    spec.set_struct_size(mk_plan_spec.byteSize());
    spec.set_plan_id(planId);
    spec.set_model_revision(limits.modelRevision);
    spec.set_calibration_revision(limits.calibrationRevision);
    spec.set_required_capabilities(Int64.ofInt(TrajectoryCoreConstants.MK_CAP_TIMED_TRAJECTORY));
    var authored = events == null ? [] : events;
    if (authored.length > TrajectoryCoreConstants.MK_MAX_PLAN_EVENTS) throw "Too many timed events in plan";
    if (authored.length > 0) spec.set_required_capabilities(Int64.ofInt(TrajectoryCoreConstants.MK_CAP_TIMED_TRAJECTORY
      | TrajectoryCoreConstants.MK_CAP_EVENTS));
    spec.set_event_count(authored.length);
    var previous = Int64.ofInt(0);
    for (index in 0...authored.length) {
      var event = authored[index];
      if (event == null || Int64.compare(event.timeNs, previous) < 0) throw "Timed events must be sorted";
      previous = event.timeNs;
      var nativeEvent = new mk_timed_event();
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
      var nativeValue = new mk_event_value();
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
    var nativeReport = new mk_validation_report();
    nativeReport.set_struct_size(mk_validation_report.byteSize());
    var created = TrajectoryCore.mk_plan_create(trajectory.owner.borrow(), spec, limits.nativeValue(), nativeReport);
    if (created.status
      == TrajectoryCoreConstants.MK_ERROR_LIMIT) throw new PlanLimitError(new ValidationReport(nativeReport));
    check(created.status, "plan.create");
    return new ExecutionPlan(created.out_plan,
      new ValidationReport(nativeReport),
      positions,
      velocities,
      accelerations,
      positionTolerances,
      velocityTolerances,
      accelerationTolerances);
  }

  /** Evaluates the same native state while copying only joint positions. */
  public function evaluatePositions(timeSeconds:Float):Array<Float> {
    var positions:Array<Float> = [];
    evaluatePositionsInto(timeSeconds, positions);
    return positions;
  }

  /** Evaluates into caller-owned storage, resized to exactly this plan's joints. */
  public function evaluatePositionsInto(timeSeconds:Float, positions:Array<Float>):Void {
    if (positions == null) throw "Plan position output must not be null";
    if (isClosed()) throw "Native plan has been disposed";
    var state = TrajectoryStateBuffer.acquire();
    try {
      check(TrajectoryCore.mk_plan_evaluate(owner.borrow(), Trajectory.nanoseconds(timeSeconds), state),
        "plan.evaluate");
      TrajectoryStateBuffer.copyPositionsInto(positions);
      TrajectoryStateBuffer.release();
    } catch (error:Exception) {
      TrajectoryStateBuffer.release();
      throw error;
    }
  }

  public function evaluate(timeSeconds:Float):TrajectoryState {
    if (isClosed()) throw "Native plan has been disposed";
    return evaluateNanoseconds(Trajectory.nanoseconds(timeSeconds));
  }

  /** The same native sampler without a floating-point clock round-trip. */
  public function evaluateNanoseconds(timeNs:Int64):TrajectoryState {
    if (isClosed()) throw "Native plan has been disposed";
    if (Int64.compare(timeNs, Int64.ofInt(0)) < 0) throw "Negative native plan time";
    var state = TrajectoryStateBuffer.acquire();
    try {
      check(TrajectoryCore.mk_plan_evaluate(owner.borrow(), timeNs, state), "plan.evaluate");
      var result = TrajectoryStateBuffer.copyOut();
      TrajectoryStateBuffer.release();
      return result;
    } catch (error:Exception) {
      TrajectoryStateBuffer.release();
      throw error;
    }
  }

  override function release():Void {
    var previous = context;
    context = null;
    try {
      if (previous != null) previous.dispose();
    } catch (error:Exception) {
      owner.close();
      throw error;
    }
    owner.close();
  }

  static function check(status:Int, operation:String):Void {
    if (status != TrajectoryCoreConstants.MK_OK) throw '$operation failed with MotionKit error $status';
  }

  static function writeAscii(value:String, capacity:Int, write:Int->Int->Void):Void {
    if (value == null || value.length == 0 || value.length >= capacity) throw "Event text does not fit native ABI";
    for (i in 0...value.length) {
      var code = value.charCodeAt(i);
      if (code <= ' '.code || code > '~'.code) throw "Native events need printable ASCII text";
      write(i, code);
    }
  }
}
