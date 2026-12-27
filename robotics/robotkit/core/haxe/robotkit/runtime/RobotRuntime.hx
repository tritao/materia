package robotkit.runtime;

import RobotKitRuntime;
import TrajectoryCore;
import nativekit.ffi.NativeKit;
import robotkit.core.ImmutableFloatArray;
import robotkit.core.RobotStatus;
import robotkit.core.SensorFrame;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.FiredProcessEvent;
import robotkit.execution.ProcessChannelDeclaration;
import robotkit.execution.ProcessEventCodec;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessHoldPolicy;
import robotkit.execution.ProcessTimedEvent;
import robotkit.execution.TrajectorySegment;
import robotkit.streams.CameraImage;
import runtime.memory.NativeArena;
import runtime.memory.NativeSpan;
import runtime.memory.RawPtr;
import std.Int64;
import std.collections.ReadonlyArray;
import std.thread.AtomicInt;
import std.thread.Guarded;
import std.thread.Mutex;
import trajectorykit.validation.ValidationGuarantee;

/**
 * Per-robot realtime execution boundary.
 *
 * A `RobotRuntime` owns one command mailbox and one immutable state stream.
 * Standalone runtimes own a worker lifecycle; runtimes created by a
 * `Simulation` are externally driven and advance only through that shared
 * simulation so all robots observe one physics tick.
 */
class RobotRuntime implements std.Disposable {
  public final endpoint:RuntimeEndpoint;
  /** Current identity of the endpoint timeline, including its reset epoch. */
  public var sourceClockId:String {
    get return endpoint.sourceClockId();
  }
  final references:Guarded<ReferenceStateBox>;
  final defaultMaxRates:Array<Null<Float>>;
  final defaultMaxEfforts:Array<Null<Float>>;
  final sensorLayout:Array<RobotRuntimeSensorBlueprint>;
  public final channels:Array<ProcessChannelDeclaration>;
  /** The blueprint's joint couplings: a joint a plan leaves out follows its leader. */
  public final couplings:Array<robotkit.core.CoupledJoint>;
  final externalSensorLayout:Array<RobotRuntimeSensorBlueprint>;
  final externalState:Guarded<ExternalSensorState>;
  final externalVersion = new AtomicInt(0);
  var cachedSnapshot:Null<RobotSnapshot> = null;
  var cachedSourceClockId:String = "";
  var cachedExternalVersion:Int = -1;
  var cachedNativeSensorCount:Int = 0;
  final sensorPoll = new Guarded(new SensorPollState());
  final hasSensorPoller = new AtomicInt(0);

  /**
   * Native output buffers reused across calls. `rk_robot_snapshot` is 17 KB and `rk_event_record_batch` 10 KB
   * because their arrays are sized for the largest robot, and allocating and zeroing them on every simulation
   * tick was a large share of the tick. The native calls overwrite everything the readers use (`snapshot_full`
   * the whole struct, `poll_events` resets its count first), and readers copy values out before the lock is
   * released, so nothing retains a reference to the shared storage.
   */
  @:processWide("guards the shared native scratch buffers")
  static final scratchMutex = new Mutex();
  static final snapshotScratch = new rk_robot_snapshot();
  static final eventBatchScratch = new rk_event_record_batch();
  static final planHeaderScratch = new rk_plan_header();
  static final jointMapScratch = new NativeArena(256);
  static final EMPTY_FLOATS:ReadonlyArray<Float> = ReadonlyArray.fromArray([]);
  var disposed:Bool = false;

  private function new(endpoint:RuntimeEndpoint, blueprint:RobotRuntimeBlueprint) {
    this.endpoint = endpoint;
    defaultMaxRates = [for (joint in blueprint.joints) joint.maxRate];
    defaultMaxEfforts = [for (joint in blueprint.joints) joint.maxEffort];
    sensorLayout = blueprint.nativeSensorLayout();
    channels = blueprint.channels.copy();
    couplings = [for (coupling in blueprint.couplings) new robotkit.core.CoupledJoint(coupling.follower,
      coupling.leader,
      coupling.ratio,
      coupling.offset)];
    externalSensorLayout = blueprint.externalSensorLayout();
    final initialReferences = new JointReferenceState(blueprint);
    final initialLimits = new LimitInputs(blueprint.switches, id -> {
      var index = -1;
      for (joint in 0...blueprint.jointCount) {
        if (blueprint.identity != null
          && blueprint.identity.jointId(joint) == id) {
          index = joint;
        }
      }
      index;
    });
    references = new Guarded(new ReferenceStateBox(initialReferences));
    externalState = new Guarded(new ExternalSensorState(initialLimits, initialReferences));
    // Configure before any worker or shared simulation tick can admit motion.
    for (joint in 0...blueprint.jointCount) {
      if (initialReferences.requiresHome(joint)) {
        check(endpoint.requireReference(joint,
          true),
          'runtime.requireReference[$joint]');
      }
    }
  }

  /** Contacts from the latest simulation tick. Standalone runtimes have none. */
  public function contacts():Array<RobotContact> {
    ensureLive();
    return endpoint.contacts();
  }

  /** Inactive proximity contacts on attached tool pieces. */
  public function toolProximity():Array<RobotContact> return contacts().filter(contact -> contact.toolPieceIndex >= 0
    && !contact.active);

  public function hasExternalSensor(id:String, kind:String):Bool {
    for (sensor in externalSensorLayout) {
      if (sensor.id == id && sensor.kind == kind) return true;
    }
    return false;
  }

  /** Creates a runtime from a compiled model and an endpoint factory's result. */
  public static function create(blueprint:RobotRuntimeBlueprint, ?endpoint:RuntimeEndpoint):RobotRuntime {
    if (blueprint == null) throw "Runtime requires a compiled blueprint";
    if (endpoint == null) endpoint = RuntimeEndpoints.inMemory(blueprint);
    try return new RobotRuntime(endpoint, blueprint) catch (error:Exception) {
      endpoint.close();
      throw error;
    }
  }

  /** Starts a standalone runtime worker; Simulation-owned runtimes reject this. */
  public function start():Void {
    ensureLive();
    check(endpoint.start(), "runtime.start");
  }

  /** Stops a standalone worker; it never advances a shared Simulation. */
  public function stop():Void {
    if (disposed) return;
    check(endpoint.stop(), "runtime.stop");
  }

  /** Reads the endpoint's supported modes and bounded plan contracts. */
  public function capabilities(id:robotkit.core.RobotId):robotkit.core.RobotCapabilities {
    ensureLive();
    var value = new rk_robot_capabilities();
    value.set_struct_size(rk_robot_capabilities.byteSize());
    check(endpoint.capabilities(value), "runtime.capabilities");
    var modes:Array<robotkit.core.JointTargetMode> = [];
    if (value.get_supports_position_targets() != 0) modes.push(Position);
    if (value.get_supports_velocity_targets() != 0) modes.push(Velocity);
    if (value.get_supports_effort_targets() != 0) modes.push(Effort);
    if (value.get_supports_position_targets() != 0 && value.get_supports_effort_targets() != 0) modes.push(Servo);
    var execution = value.get_supports_execution_plans() != 0 ? new robotkit.core.ExecutionCapabilities(true,
      TrajectoryCoreConstants.MK_MAX_DEGREE,
      RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_JOINTS,
      RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_QUEUE_POINTS,
      true,
      true,
      true,
      Proven) : robotkit.core.ExecutionCapabilities.unavailable();
    return new robotkit.core.RobotCapabilities(id,
      value.get_joint_count(),
      modes,
      execution,
      new robotkit.core.TimingCapabilities(true, true, Unchecked));
  }

  /**
   * Submits a complete heterogeneous joint-target batch in one native call.
   * `expiresAtNs` (robot source clock, as in snapshots) makes the batch's
   * velocity targets lapse then: the runtime brakes those joints to zero.
   */
  public function submitTargets(targets:Array<robotkit.core.JointTarget>,
      sequence:Int,
      ?timestampNs:Int64,
      ?expiresAtNs:Int64):Void {
    submitTargets64(targets, Int64.ofInt(sequence), timestampNs, expiresAtNs);
  }

  public function submitTargets64(targets:Array<robotkit.core.JointTarget>,
      sequence:Int64,
      ?timestampNs:Int64,
      ?expiresAtNs:Int64):Void {
    ensureLive();
    var batch = robotkit.core.JointTarget.copyBatch(targets);
    var command = new rk_robot_command();
    command.set_struct_size(rk_robot_command.byteSize());
    command.set_sequence(sequence);
    command.set_timestamp_ns(timestampNs ?? Int64.ofInt(0));
    command.set_kind(RobotKitRuntimeConstants.RK_COMMAND_JOINT_TARGETS);
    command.set_expires_at_ns(expiresAtNs ?? Int64.ofInt(0));
    command.set_target_count(batch.length);
    for (index in 0...batch.length) {
      var targetValue = batch[index];
      var target = new rk_joint_target();
      target.set_joint(targetValue.joint);
      target.set_mode(switch targetValue.mode {
        case robotkit.core.JointTargetMode.Position:
          RobotKitRuntimeConstants.RK_TARGET_POSITION;
        case robotkit.core.JointTargetMode.Velocity:
          RobotKitRuntimeConstants.RK_TARGET_VELOCITY;
        case robotkit.core.JointTargetMode.Effort:
          RobotKitRuntimeConstants.RK_TARGET_EFFORT;
        case robotkit.core.JointTargetMode.Servo:
          RobotKitRuntimeConstants.RK_TARGET_SERVO;
      });
      if (targetValue.mode == robotkit.core.JointTargetMode.Servo) {
        var servo = new rk_joint_servo();
        servo.set_velocity(targetValue.servoVelocity);
        servo.set_stiffness(targetValue.stiffness);
        servo.set_damping(targetValue.damping);
        servo.set_feedforward(targetValue.feedforward);
        command.set_servos(index, servo);
      }
      target.set_target(targetValue.target);
      // Native joint presence bits enforce the compiled caps. A command may further tighten them.
      var rate = targetValue.joint < defaultMaxRates.length ? defaultMaxRates[targetValue.joint] : null;
      var effort = targetValue.joint < defaultMaxEfforts.length ? defaultMaxEfforts[targetValue.joint] : null;
      if (rate != null) target.set_max_rate(rate);
      if (effort != null) target.set_max_effort(effort);
      command.set_targets(index, target);
    }
    check(endpoint.submit(command), "runtime.submitTargets");
  }

  /**
    Accepts a plan atomically, including its revision and horizon checks. A
    plan carrying native segment arrays reaches the runtime in place and is
    copied once there; managed segments are flattened into arrays first. Only
    the small header is marshalled field by field, into storage reused across
    plans.
   **/
  public function submitPlan(plan:ExecutionPlanSubmission, sequence:Int):Void {
    ensureLive();
    if (plan == null) throw "Execution plan is required";
    var events = [for (event in plan.events) nativeEvent(event)];
    scratchMutex.acquire();
    defer scratchMutex.release();
    var header = planHeader(plan, sequence);
    var arrays = plan.arrays;
    var status = if (arrays != null) {
      jointMapScratch.reset();
      var map:RawPtr<Int> = jointMapScratch.alloc(arrays.jointMap.length);
      for (joint in 0...arrays.jointMap.length) map.offset(joint).store(arrays.jointMap[joint]);
      endpoint.submitPlanSpan(header,
        arrays.starts,
        arrays.durations,
        arrays.degrees,
        arrays.coefficients,
        new NativeSpan<Int>(map, arrays.jointMap.length),
        events);
    } else {
      var values = SegmentValues.of(plan.segments);
      endpoint.submitPlanArrays(header,
        values.starts,
        values.durations,
        values.degrees,
        values.coefficients,
        [for (joint in 0...plan.startPosition.length) joint],
        events);
    }
    check(status, "runtime.submitPlan");
  }

  /** The plan's identity and start state, written into the shared header; call under scratchMutex. */
  static function planHeader(plan:ExecutionPlanSubmission, sequence:Int):rk_plan_header {
    var header = planHeaderScratch;
    header.set_struct_size(rk_plan_header.byteSize());
    header.set_sequence(Int64.ofInt(sequence));
    header.set_plan_id(plan.planId);
    header.set_tag(plan.planId);
    header.set_model_revision(plan.modelRevision);
    header.set_calibration_revision(plan.calibrationRevision);
    header.set_required_capabilities(plan.requiredCapabilities);
    header.set_ends_at_rest(plan.endsAtRest ? 1 : 0);
    var flags = plan.jerkUnchecked ? RobotKitRuntimeConstants.RK_PLAN_JERK_UNCHECKED : 0;
    flags |= switch plan.purpose {
      case Program:
        0;
      case Jog:
        RobotKitRuntimeConstants.RK_PLAN_JOG;
      case Homing:
        RobotKitRuntimeConstants.RK_PLAN_HOMING;
    };
    header.set_flags(flags);
    header.set_replace_after_plan_id(plan.replaceAfterPlanId);
    header.set_replace_after_time_ns(plan.replaceAfterTimeNs);
    // The header is reused: explicitly clear a preceding controlled policy.
    header.set_path_clock(plan.pathClock?.nativeValue() ?? new rk_path_clock_policy());
    var positions = plan.startPosition.toArray(),
      velocities = plan.startVelocity.toArray(),
      accelerations = plan.startAcceleration.toArray(),
      positionTolerances = plan.positionTolerances.toArray(),
      velocityTolerances = plan.velocityTolerances.toArray(),
      accelerationTolerances = plan.accelerationTolerances.toArray();
    for (joint in 0...RobotKitRuntimeConstants.RK_MAX_TRAJECTORY_JOINTS) {
      var used = joint < positions.length;
      header.set_start_position(joint, used ? positions[joint] : 0.0);
      header.set_start_velocity(joint, used ? velocities[joint] : 0.0);
      header.set_start_acceleration(joint, used ? accelerations[joint] : 0.0);
      header.set_position_tolerance(joint, used ? positionTolerances[joint] : 0.0);
      header.set_velocity_tolerance(joint, used ? velocityTolerances[joint] : 0.0);
      header.set_acceleration_tolerance(joint, used ? accelerationTolerances[joint] : 0.0);
      header.set_control_acceleration(joint, used ? plan.controlAcceleration.get(joint) : 0.0);
    }
    return header;
  }

  static function nativeEvent(authored:ProcessTimedEvent):rk_timed_event {
    var event = new rk_timed_event();
    event.set_time_ns(authored.timeNs);
    var channelBytes = authored.channel.utf8Bytes();
    for (i in 0...channelBytes.length) event.set_channel(i, channelBytes.get(i));
    event.set_value(ProcessEventCodec.encode(authored.value));
    event.set_hold_policy(switch authored.holdPolicy {
      case Keep:
        RobotKitRuntimeConstants.RK_EVENT_KEEP;
      case SafeWhileHeld:
        RobotKitRuntimeConstants.RK_EVENT_SAFE_WHILE_HELD;
      case RestoreOnResume:
        RobotKitRuntimeConstants.RK_EVENT_RESTORE_ON_RESUME;
    });
    return event;
  }

  /** Drains output changes produced by the runtime owner clock. */
  public function pollEvents():{events:Array<FiredProcessEvent>, overflow:Bool} {
    ensureLive();
    var result:Array<FiredProcessEvent> = [];
    var overflow = false;
    scratchMutex.acquire();
    {
      defer scratchMutex.release();
      eventBatchScratch.set_struct_size(rk_event_record_batch.byteSize());
      check(endpoint.pollEvents(eventBatchScratch), "runtime.pollEvents");
      for (index in 0...eventBatchScratch.get_count()) {
        var record = eventBatchScratch.get_records(index);
        result.push(new FiredProcessEvent(record.get_plan_id(),
          ProcessEventCodec.readChannel(record),
          ProcessEventCodec.decode(record.get_value()),
          record.get_scheduled_time_ns(),
          record.get_applied_owner_time_ns(),
          record.get_cause()));
      }
      overflow = eventBatchScratch.get_overflow() != 0;
    }
    return {events: result, overflow: overflow};
  }

  /**
   * A process channel's current output value, as the device on it sees it, without draining the
   * events `pollEvents` reports.
   */
  public function channelValue(channel:String):ProcessEventValue {
    ensureLive();
    var value = new rk_event_value();
    check(endpoint.channelValue(channel, value), 'runtime.channelValue("$channel")');
    return ProcessEventCodec.decode(value);
  }

  /** Writes a declared digital or analog process output from controller logic. */
  public function writeOutput(channel:String, value:ProcessEventValue):Void {
    ensureLive();
    var declaration:Null<ProcessChannelDeclaration> = null;
    for (candidate in channels) {
      if (candidate.id == channel) declaration = candidate;
    }
    if (declaration == null) throw 'runtime.writeOutput("$channel"): undeclared channel';
    var compatible = switch declaration.safeValue {
      case Digital(_):
        switch value {
          case Digital(_):
            true;
          case _:
            false;
        }
      case Analog(_):
        switch value {
          case Analog(number):
            Math.isFinite(number);
          case _:
            false;
        }
      case _:
        false;
    };
    if (!compatible) throw 'runtime.writeOutput("$channel"): output type does not match its declaration';
    var native = new rk_event_value();
    switch value {
      case Digital(on):
        native.set_kind(RobotKitRuntimeConstants.RK_EVENT_DIGITAL);
        native.set_digital(on ? 1 : 0);
      case Analog(number):
        native.set_kind(RobotKitRuntimeConstants.RK_EVENT_ANALOG);
        native.set_analog(number);
      case Process(_, _):
        throw 'runtime.writeOutput("$channel"): process commands are plan events';
    }
    check(endpoint.writeOutput(channel, native), 'runtime.writeOutput("$channel")');
  }

  public function writeDigitalOutput(channel:String, value:Bool):Void writeOutput(channel,
    ProcessEventValue.Digital(value));

  /** Submits all position targets in one native call. */
  public function submitPositions(positions:Array<Float>, sequence:Int, ?timestampNs:Int64):Void {
    submitPositions64(positions, Int64.ofInt(sequence), timestampNs);
  }

  public function submitPositions64(positions:Array<Float>, sequence:Int64, ?timestampNs:Int64):Void {
    var targets:Array<robotkit.core.JointTarget> = [];
    for (index in 0...positions.length) targets.push(robotkit.core.JointTarget.position(index, positions[index]));
    submitTargets64(targets, sequence, timestampNs);
  }

  /** Submits one position target without implying ownership of a simulation tick. */
  public function submitPosition(joint:Int, targetValue:Float, sequence:Int, ?timestampNs:Int64):Void {
    submitTargets([robotkit.core.JointTarget.position(joint, targetValue)], sequence, timestampNs);
  }

  /** Submits a stop to the owner thread; it never steps synchronously. */
  public function submitStop(sequence:Int, emergency:Bool):Void {
    submitStop64(Int64.ofInt(sequence), emergency);
  }

  public function submitStop64(sequence:Int64, emergency:Bool):Void {
    ensureLive();
    var command = new rk_robot_command();
    command.set_struct_size(rk_robot_command.byteSize());
    command.set_sequence(sequence);
    command.set_timestamp_ns(Int64.ofInt(0));
    command.set_kind(emergency
      ? RobotKitRuntimeConstants.RK_COMMAND_EMERGENCY_STOP : RobotKitRuntimeConstants.RK_COMMAND_STOP);
    command.set_target_count(0);
    check(endpoint.submit(command), "runtime.submitStop");
  }

  /** Pauses, resumes, or aborts a native execution path. */
  public function submitHold(sequence:Int):Void submitLifecycle(sequence, RobotKitRuntimeConstants.RK_COMMAND_HOLD);

  public function submitResume(sequence:Int):Void submitLifecycle(sequence, RobotKitRuntimeConstants.RK_COMMAND_RESUME);

  public function submitAbort(sequence:Int):Void submitLifecycle(sequence, RobotKitRuntimeConstants.RK_COMMAND_ABORT);

  /** Changes an admitted clock; the owner caps requests above 100%. */
  public function submitFeedOverride(sequence:Int, scale:Float):Void {
    ensureLive();
    if (!Math.isFinite(scale) || scale <= 0) throw "Feed override must be finite and positive";
    var command = new rk_robot_command();
    command.set_struct_size(rk_robot_command.byteSize());
    command.set_sequence(Int64.ofInt(sequence));
    command.set_kind(RobotKitRuntimeConstants.RK_COMMAND_FEED_OVERRIDE);
    command.set_feed_scale(scale);
    check(endpoint.submit(command), "runtime.submitFeedOverride");
  }

  function submitLifecycle(sequence:Int, kind:Int):Void {
    ensureLive();
    var command = new rk_robot_command();
    command.set_struct_size(rk_robot_command.byteSize());
    command.set_sequence(Int64.ofInt(sequence));
    command.set_kind(kind);
    check(endpoint.submit(command), "runtime.submitLifecycle");
  }

  /** Clears a latched safety stop only after the application has acknowledged it. */
  public function resetSafety(sequence:Int):Void {
    resetSafety64(Int64.ofInt(sequence));
  }

  public function resetSafety64(sequence:Int64):Void {
    ensureLive();
    var command = new rk_robot_command();
    command.set_struct_size(rk_robot_command.byteSize());
    command.set_sequence(sequence);
    command.set_timestamp_ns(Int64.ofInt(0));
    command.set_kind(RobotKitRuntimeConstants.RK_COMMAND_RESET_SAFETY);
    command.set_target_count(0);
    check(endpoint.submit(command), "runtime.resetSafety");
  }

  /** Synchronize host reference metadata after the stopped simulation's native reset. Only the owner of the
      native runtime calls it, once per reset. */
  public function afterNativeReset():Void {
    references.withVoid(refState -> {
      refState.current.invalidate();
      externalState.withVoid(ext -> {
        ext.frames.clear();
        ext.references = refState.current;
        externalVersion.increment();
      });
    });
    scratchMutex.acquire();
    defer scratchMutex.release();
    cachedSnapshot = null;
    cachedSourceClockId = "";
  }

  /** Latch an actual home edge in endpoint/counter coordinates, never an ordinary move. */
  public function latchHome(switchId:String, counterPosition:Float, leaderCounterPosition:Null<Float> = null):Void {
    ensureLive();
    references.withVoid(refState -> {
      var candidate = refState.current.copy();
      candidate.latch(switchId, counterPosition, leaderCounterPosition);
      var joint = candidate.homeJoint(switchId);
      var ready:Array<Int> = candidate.isReferenced(joint) ? [joint] : [];
      check(endpoint.calibrateHome(candidate.coordinateOffsets(), ready), "runtime.latchHome");
      // Publish the new reference and its shared-switch pull-off allowance
      // together with respect to concurrent switch-frame aggregation.
      externalState.withVoid(ext -> {
        ext.limits.allowHomeRelease(switchId);
        ext.references = candidate;
        refState.current = candidate;
      });
    });
  }

  /** Apply fresh side latches as one atomic endpoint counter-origin transaction. */
  public function calibrateHomeDrives(switchIds:Array<String>):Void {
    if (!tryCalibrateHomeDrives(switchIds)) throw "Motor calibration is awaiting device acknowledgment";
  }

  /** Return false while an identical device batch awaits acknowledgment/fresh state. */
  public function tryCalibrateHomeDrives(switchIds:Array<String>):Bool {
    ensureLive();
    if (switchIds == null || switchIds.length == 0) throw "Motor calibration requires home switch IDs";
    return references.with(refState -> {
      var candidate = refState.current.copy();
      var joints:Array<Int> = [], zeros:Array<Float> = [];
      for (id in switchIds) {
        var joint = candidate.homeDriveJoint(id);
        if (joints.contains(joint)) throw "Motor calibration requires distinct side drives";
        if (!candidate.isReferenced(candidate.homeJoint(id))) throw "Motor calibration requires all side latches";
        joints.push(joint);
        zeros.push(candidate.homeDriveOffset(id));
      }
      candidate.markHomeDrivesCalibrated(switchIds);
      var status = endpoint.calibrateHomeDrives(joints, zeros);
      if (status == RobotKitRuntimeConstants.RK_ERROR_STALE_STATE) return false;
      check(status, "runtime.calibrateHomeDrives");
      externalState.withVoid(ext -> ext.references = candidate);
      refState.current = candidate;
      return true;
    });
  }

  /** Read the individual motor-side zero captured by a physical home switch. */
  public function homeDriveOffset(switchId:String):Float {
    ensureLive();
    return references.with(refState -> refState.current.homeDriveOffset(switchId));
  }

  public function isReferenced(joint:Int):Bool {
    ensureLive();
    return references.with(refState -> refState.current.isReferenced(joint));
  }

  /** Coordinate translation used to convert endpoint edge captures after latch. */
  public function referenceOffset(joint:Int):Float {
    ensureLive();
    return references.with(refState -> refState.current.offset(joint));
  }

  /** Actual endpoint coordinates for physical switch synthesis, unaffected by coordinate zeros. */
  public function physicalPositions():Array<Float> {
    ensureLive();
    scratchMutex.acquire();
    defer scratchMutex.release();
    snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
    check(endpoint.observeEndpoint(snapshotScratch), "runtime.physicalPositions");
    var positions = [for (index in 0...snapshotScratch.get_joint_count()) snapshotScratch.get_position(index)];
    return positions;
  }

  /** Actual positions and commanded positions in the same physical endpoint frame, from one observation.
   * Encoder monitoring uses this pair; controller counters can hide lost steps. No sensor poll is performed. */
  public function physicalTrackingObservation():RuntimeTrackingObservation {
    ensureLive();
    scratchMutex.acquire();
    var result:RuntimeTrackingObservation;
    {
      defer scratchMutex.release();
      snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
      check(endpoint.observeEndpoint(snapshotScratch), "runtime.physicalTrackingObservation");
      result = new RuntimeTrackingObservation([for (index in 0...snapshotScratch.get_joint_count())
        snapshotScratch.get_position(index)],
        [for (index in 0...snapshotScratch.get_joint_count()) snapshotScratch.get_setpoint_position(index)],
        snapshotScratch.get_source_timestamp_ns());
    }
    return result;
  }

  /** Copies actual endpoint coordinates into caller-owned storage for per-tick observers. */
  public function copyPhysicalPositionsInto(target:Array<Float>):Void {
    ensureLive();
    if (target == null) throw "Physical-position target is required";
    scratchMutex.acquire();
    defer scratchMutex.release();
    snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
    check(endpoint.observeEndpoint(snapshotScratch), "runtime.physicalPositions");
    var count = snapshotScratch.get_joint_count();
    if (target.length != count) throw 'Physical-position target has ${target.length} entries; runtime has $count';
    for (index in 0...count) target[index] = snapshotScratch.get_position(index);
  }

  /** Install a device sensor source before exposing the runtime to consumers. */
  public function installSensorPoller(poll:(RobotSnapshot) -> Void):Void {
    ensureLive();
    if (poll == null) throw "Runtime device sensor source is already installed or missing";
    sensorPoll.withVoid(state -> {
      if (state.poller != null) throw "Runtime device sensor source is already installed or missing";
      state.poller = poll;
      hasSensorPoller.store(1);
    });
  }

  /** Reads connection/safety status without materializing joint or sensor snapshots. */
  public function status():RobotStatus {
    ensureLive();
    scratchMutex.acquire();
    var result:RobotStatus;
    {
      defer scratchMutex.release();
      snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
      check(endpoint.observe(snapshotScratch), "runtime.status");
      result = (snapshotScratch.get_endpoint() == RobotKitRuntimeConstants.RK_ENDPOINT_FAULT
        || snapshotScratch.get_safety() == RobotKitRuntimeConstants.RK_SAFETY_FAULT) ? Fault : Ready;
    }
    return result;
  }

  /** Joint counter sample for observers that do not consume sensor or execution state. */
  public function jointObservation():RuntimeJointObservation {
    ensureLive();
    scratchMutex.acquire();
    var result:RuntimeJointObservation;
    {
      defer scratchMutex.release();
      snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
      check(endpoint.observe(snapshotScratch), "runtime.jointObservation");
      result = new RuntimeJointObservation([for (index in 0...snapshotScratch.get_joint_count())
        snapshotScratch.get_position(index)],
        snapshotScratch.get_source_timestamp_ns());
    }
    return result;
  }

  /** Copies joint counters into caller-owned storage and returns their source timestamp. */
  public function copyJointObservationInto(target:Array<Float>):Int64 {
    ensureLive();
    if (target == null) throw "Joint-observation target is required";
    scratchMutex.acquire();
    var sourceTimestampNs:Int64;
    {
      defer scratchMutex.release();
      snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
      check(endpoint.observe(snapshotScratch), "runtime.jointObservation");
      var count = snapshotScratch.get_joint_count();
      if (target.length != count) throw 'Joint-observation target has ${target.length} entries; runtime has $count';
      for (index in 0...count) target[index] = snapshotScratch.get_position(index);
      sourceTimestampNs = snapshotScratch.get_source_timestamp_ns();
    }
    return sourceTimestampNs;
  }

  /** Copies the latest joint positions into caller-owned storage without building an observation snapshot. */
  public function copyJointPositionsInto(target:Array<Float>):Void {
    copyJointObservationInto(target);
  }

  /** Reads the latest published native state without advancing time. */
  public function snapshot():RobotSnapshot {
    ensureLive();
    var native:RobotSnapshot;
    var clockId:String;
    final hasPoller = hasSensorPoller.load() != 0;
    final version = externalVersion.load();
    {
      scratchMutex.acquire();
      defer scratchMutex.release();
      snapshotScratch.set_struct_size(rk_robot_snapshot.byteSize());
      check(endpoint.observe(snapshotScratch), "runtime.snapshot");
      clockId = endpoint.sourceClockId();
      var cached = cachedSnapshot;
      if (!hasPoller && cached != null && cachedExternalVersion == version && cachedSourceClockId == clockId
        && Int64.compare(snapshotScratch.get_sequence(), Int64.ofInt(0)) != 0
        && Int64.compare(snapshotScratch.get_sequence(), cached.sequence) == 0
        && Int64.compare(snapshotScratch.get_source_timestamp_ns(), cached.sourceTimestampNs) == 0
        && snapshotScratch.get_mode() == cached.mode
        && snapshotScratch.get_safety() == cached.safety
        && snapshotScratch.get_endpoint() == cached.endpoint
        && snapshotScratch.get_fault_code() == cached.faultCode
        && snapshotScratch.get_trajectory_queue_depth() == cached.trajectoryQueueDepth
        && (snapshotScratch.get_trajectory_active() != 0) == cached.trajectoryActive
        && Int64.compare(snapshotScratch.get_trajectory_time_ns(), cached.trajectoryTimeNs) == 0
        && Int64.compare(snapshotScratch.get_trajectory_duration_ns(), cached.trajectoryDurationNs) == 0
        && Int64.compare(snapshotScratch.get_trajectory_tag(), cached.trajectoryTag) == 0
        && snapshotScratch.get_session_state() == cached.sessionState
        && Int64.compare(snapshotScratch.get_active_plan_id(), cached.activePlanId) == 0
        && Int64.compare(snapshotScratch.get_committed_until_ns(), cached.committedUntilNs) == 0
        && Int64.compare(snapshotScratch.get_queue_end_time_ns(), cached.queueEndTimeNs) == 0
        && Int64.compare(snapshotScratch.get_revision(), cached.modelRevision) == 0
        && Int64.compare(snapshotScratch.get_calibration_revision(), cached.calibrationRevision) == 0
        && sensorsUnchanged(snapshotScratch, cached, cachedNativeSensorCount)) {
        return cached;
      }
      native = RobotSnapshot.fromNative(snapshotScratch, sensorLayout, clockId);
      if (!hasPoller && externalSensorLayout.length == 0) {
        cachedSnapshot = native;
        cachedSourceClockId = clockId;
        cachedExternalVersion = version;
        cachedNativeSensorCount = native.sensors.length;
      }
    }
    if (hasPoller) {
      sensorPoll.withVoid(state -> {
        final poller = state.poller;
        if (poller != null) poller(native);
      });
    }
    if (externalSensorLayout.length == 0) return native;
    var frames = native.sensors.toArray();
    var nativeCount = frames.length;
    final currentVersion = externalState.with(ext -> {
      for (config in externalSensorLayout) {
        var frame = ext.frames.get(config.id);
        if (frame != null) frames.push(frame);
      }
      return externalVersion.load();
    });
    var combined = native.withSensors(frames);
    if (!hasPoller) {
      scratchMutex.acquire();
      defer scratchMutex.release();
      cachedSnapshot = combined;
      cachedSourceClockId = clockId;
      cachedExternalVersion = currentVersion;
      cachedNativeSensorCount = nativeCount;
    }
    return combined;
  }

  static function sensorsUnchanged(raw:rk_robot_snapshot, cached:RobotSnapshot, nativeCount:Int):Bool {
    var count = raw.get_sensor_count();
    if (count == 0) return nativeCount == 0;
    var active = 0;
    for (i in 0...count) {
      var sample = raw.get_sensors(i);
      if (Int64.compare(sample.get_sequence(), Int64.ofInt(0)) == 0) continue;
      if (active >= nativeCount) return false;
      if (Int64.compare(sample.get_sequence(), cached.sensors.get(active).sequence) != 0) return false;
      active++;
    }
    return active == nativeCount;
  }

  /**
   * Publishes one observation of an externally sourced sensor (see
   * `RobotRuntimeSensorBlueprint.isExternalKind`) against its authored mount.
   * The runtime stamps the authored frame, link, and mount plus the receive
   * time; later snapshots carry the latest frame for each such sensor.
   * A `gnss_pose` frame carries latitude and longitude in degrees and ENU yaw
   * in radians; a `camera` frame carries an image and no values. Tool contact
   * carries one digital value; force/torque carries XYZ newtons followed by
   * XYZ newton-metres in the mounted sensor frame; tool vacuum carries one
   * non-negative kPa value.
   */
  public function publishSensorFrame(sensorId:String,
      values:Array<Float>,
      sequence:Int64,
      sourceTimestampNs:Int64,
      sourceClockId:String,
      ?image:CameraImage):Void {
    publishSensorFrameAndGet(sensorId, values, sequence, sourceTimestampNs, sourceClockId, image);
  }

  /** Publish and return the exact frame retained by the runtime snapshot. */
  public function publishSensorFrameAndGet(sensorId:String,
      values:Array<Float>,
      sequence:Int64,
      sourceTimestampNs:Int64,
      sourceClockId:String,
      ?image:CameraImage):SensorFrame {
    return publishSensorFrameImpl(sensorId, values, null, sequence, sourceTimestampNs, sourceClockId, image);
  }

  /** Publish and return a sensor frame reusing a caller-supplied immutable values snapshot. */
  public function publishSensorFrameImmutable(sensorId:String,
      values:Array<Float>,
      immutableValues:ImmutableFloatArray,
      sequence:Int64,
      sourceTimestampNs:Int64,
      sourceClockId:String,
      ?image:CameraImage):SensorFrame {
    if (immutableValues == null || values == null || immutableValues.length != values.length)
      throw "Sensor publication immutable values must match values length";
    return publishSensorFrameImpl(sensorId, values, immutableValues, sequence, sourceTimestampNs, sourceClockId, image);
  }

  function publishSensorFrameImpl(sensorId:String,
      values:Array<Float>,
      valuesOwned:Null<ImmutableFloatArray>,
      sequence:Int64,
      sourceTimestampNs:Int64,
      sourceClockId:String,
      ?image:CameraImage):SensorFrame {
    ensureLive();
    if (sensorId == null || sensorId == "" || values == null || sequence == null || Int64.compare(sequence,
      Int64.ofInt(0)) <= 0 || sourceTimestampNs == null || Int64.compare(sourceTimestampNs,
      Int64.ofInt(0)) < 0 || sourceClockId == null || sourceClockId
      == "") {
      throw "Sensor publication requires a sensor ID, values, positive sequence, and source clock";
    }
    for (value in values) {
      if (!Math.isFinite(value)) throw 'Sensor "$sensorId" publication has a non-finite value';
    }
    var config:Null<RobotRuntimeSensorBlueprint> = null;
    for (candidate in externalSensorLayout) {
      if (candidate.id == sensorId) {
        config = candidate;
        break;
      }
    }
    if (config == null) throw 'Robot model has no externally sourced sensor "$sensorId"';
    switch config.kind {
      case "camera":
        if (image == null || values.length != 0) throw 'Camera "$sensorId" publication requires an image and no values';
      case "gnss_pose":
        if (image != null
          || values.length != 3) {
          throw 'GNSS "$sensorId" publication requires latitude, longitude, and yaw';
        }
      case "trip_switch":
        if (image != null || !JointSwitchFrame.valid(values))
          throw 'Switch "$sensorId" publication requires digital state and optional closing-edge capture';
      case "tool_contact":
        if (image != null || values.length != 1
          || (values[0] != 0.0 && values[0] != 1.0)) {
          throw 'Contact "$sensorId" publication requires one digital value';
        }
      case "force_torque":
        if (image != null || values.length
          != 6) {
          throw 'Force/torque "$sensorId" publication requires three newtons and three newton-metres';
        }
      case "digital_input":
        if (image != null || values.length != 1 || (values[0] != 0.0
          && values[0] != 1.0)) {
          throw 'Digital input "$sensorId" publication requires one digital value';
        }
      case "presence_input":
        if (image != null || values.length != 1 || (values[0] != 0.0
          && values[0] != 1.0)) {
          throw 'Presence input "$sensorId" publication requires one digital value';
        }
      case "zone_input":
        if (image != null || values.length != 1 || (values[0] != 0.0
          && values[0] != 1.0)) {
          throw 'Zone input "$sensorId" publication requires one digital value';
        }
      case "tool_vacuum_kpa":
        if (image != null || values.length != 1
          || values[0] < 0.0) {
          throw 'Vacuum "$sensorId" publication requires one non-negative kPa value';
        }
      case "tool_screwdriver":
        if (image != null || !robotkit.tool.ScrewdriverContract
          .valid(values)) {
          throw 'Screwdriver sensor "$sensorId" publication requires torque, angle, speed, stroke, phase, result and vacuum';
        }
      case "tool_weld":
        if (image != null
          || !validExternalWeldFrame(values)) {
          throw 'Weld sensor "$sensorId" publication requires arc, current, voltage, touch, fault and power values';
        }
      case "tool_heater":
        if (image != null || !robotkit.tool.HeaterSensor
          .valid(values)) {
          throw 'Heater sensor "$sensorId" publication requires temperature, target, duty, at-target and fault values';
        }
      case _:
    }
    var resolvedValues = valuesOwned ?? (values.length == 0 ? ImmutableFloatArray.EMPTY
      : (values.length == 1 && values[0] == 0.0 ? ImmutableFloatArray.DIGITAL_ZERO
      : (values.length == 1 && values[0] == 1.0 ? ImmutableFloatArray.DIGITAL_ONE
      : null)));
    var frame = new SensorFrame(config.id,
      config.kind,
      config.frameId,
      sequence,
      sourceTimestampNs,
      resolvedValues != null ? EMPTY_FLOATS : values,
      NativeKit.nk_time_now_ns(),
      config.linkId,
      null,
      null,
      sourceClockId,
      "robotkit.monotonic",
      image,
      config.mount,
      resolvedValues);
    externalState.withVoid(ext -> {
      var previous = ext.frames.get(sensorId);
      if (previous != null && Int64.compare(sequence, previous.sequence) <= 0)
        throw 'Sensor "$sensorId" received a stale sequence';
      ext.frames.set(sensorId, frame);
      externalVersion.increment();
      var limitJoint = ext.limits.joint(sensorId);
      if (limitJoint != null) {
        var active = ext.limits.activeForFrames(limitJoint, ext.frames, ext.references.isReferenced(limitJoint));
        // Serialize frame changes and native aggregation so concurrent publishers
        // cannot release one input over another's active update.
        check(endpoint.limitInput(limitJoint, active), "runtime.limitInput");
      }
    });
    return frame;
  }

  /** Publishes one camera image; see `publishSensorFrame`. */
  public function publishCameraFrame(sensorId:String,
      image:CameraImage,
      sequence:Int64,
      sourceTimestampNs:Int64,
      sourceClockId:String = "unspecified"):Void {
    publishSensorFrame(sensorId, [], sequence, sourceTimestampNs, sourceClockId, image);
  }

  public function dispose():Void {
    if (disposed) return;
    stop();
    externalState.withVoid(ext -> {
      ext.frames.clear();
      externalVersion.increment();
    });
    {
      scratchMutex.acquire();
      defer scratchMutex.release();
      cachedSnapshot = null;
      cachedSourceClockId = "";
    }
    endpoint.close();
    disposed = true;
  }

  function ensureLive():Void {
    if (disposed) throw "RobotKit runtime has been disposed";
  }

  public static function check(status:Int, operation:String):Void {
    if (status != RobotKitRuntimeConstants.RK_OK) throw new RobotRuntimeError(status, operation);
  }
  // Frozen external sensor frame contract; process behavior belongs to ProcessKit.
  static function validExternalWeldFrame(values:Array<Float>):Bool {
    if (values == null || values.length != 6) return false;
    for (value in values) {
      if (!Math.isFinite(value)) return false;
    }
    return (values[0] == 0.0 || values[0] == 1.0) && (values[3] == 0.0 || values[3] == 1.0) && values[1] >= 0.0
      && values[5] >= 0.0 && values[4] == values[4].toInt() && values[4] >= 0.0 && values[4] <= 3.0;
  }

}

/** Mutable reference state guarded by `RobotRuntime.references`. */
private class ReferenceStateBox {
  public var current:JointReferenceState;

  public function new(current:JointReferenceState) {
    this.current = current;
  }
}

/** Externally sourced sensor frames, limit-switch aggregation state, and published reference snapshot. */
private class ExternalSensorState {
  public final frames:Map<String, SensorFrame> = new Map();
  public final limits:LimitInputs;
  public var references:JointReferenceState;

  public function new(limits:LimitInputs, references:JointReferenceState) {
    this.limits = limits;
    this.references = references;
  }
}

/** Optional device sensor poller serialized by `RobotRuntime.sensorPoll`. */
private class SensorPollState {
  public var poller:Null<(RobotSnapshot) -> Void> = null;

  public function new() {}
}

/** Managed segments flattened into the runtime's segment arrays, over every joint they carry. */
private class SegmentValues {
  public final starts:Array<Int64> = [];
  public final durations:Array<Int64> = [];
  public final degrees:Array<Int> = [];
  public final coefficients:Array<Float> = [];

  function new() {}

  public static function of(segments:Array<TrajectorySegment>):SegmentValues {
    var values = new SegmentValues();
    for (segment in segments) {
      values.starts.push(segment.timeFromStartNs);
      values.durations.push(segment.durationNs);
      values.degrees.push(segment.degree);
      for (joint in 0...segment.jointCount) {
        for (power in 0
          ...RobotKitRuntimeConstants.RK_TRAJECTORY_COEFFICIENT_STRIDE) {
          values.coefficients.push(power
            <= segment.degree ? segment.coefficients[joint][power] : 0.0);
        }
      }
    }
    return values;
  }

}

/** Owned joint coordinates and their source time from one endpoint observation. */
class RuntimeJointObservation {
  public final positions:Array<Float>;
  public final sourceTimestampNs:Int64;
  public function new(positions:Array<Float>, sourceTimestampNs:Int64) {
    this.positions = positions;
    this.sourceTimestampNs = sourceTimestampNs;
  }
}

/** Owned physical measurements and commands from one endpoint publication. */
class RuntimeTrackingObservation {
  public final positions:Array<Float>;
  public final setpointPositions:Array<Float>;
  public final sourceTimestampNs:Int64;
  public function new(positions:Array<Float>, setpointPositions:Array<Float>, sourceTimestampNs:Int64) {
    this.positions = positions;
    this.setpointPositions = setpointPositions;
    this.sourceTimestampNs = sourceTimestampNs;
  }
}
