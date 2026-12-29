package materia.robot.runtime;

import materia.robot.core.ExecutionCapabilities;
import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSensorFrames;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.RobotThreadToken;
import materia.robot.core.SensorFrame;
import materia.robot.core.StopMode;

import RobotKitRuntime;
import materia.robot.runtime.RobotRuntime;
import std.Int64;

/** Optional ownership, startup, fault text, and execution-capability policy for RuntimeRobotAdapter. */
typedef RuntimeRobotAdapterOptions = {
  ?ownsRuntime:Bool,
  ?startRuntime:Bool,
  ?faultMessage:String,
  ?executionPolicy:ExecutionCapabilities
}

/** Shared RobotWorld adapter for runtimes owned either by simulation or a device. */
class RuntimeRobotAdapter implements Robot implements std.Disposable {
  public final logicalId:RobotId;
  final ownsRuntime:Bool;
  final faultMessage:String;

  final robotDescription:RobotDescription;
  final robotCapabilities:RobotCapabilities;
  var changeListener:Null<(RobotId) -> Void> = null;
  var observationOwner:RobotThreadToken;
  var commandSequence:Int = 0;
  var pendingPlanSequence:Null<{planId:Int64, sequence:Int}>;
  var observedSequence:Int64 = Int64.ofInt(-1);
  var observedReceipt:Int64 = Int64.ofInt(-1);
  var observedClock:String = "";
  var currentSensors:Array<SensorFrame> = [];
  var cachedRuntimeSnapshot:Null<materia.robot.runtime.RobotSnapshot> = null;
  var cachedCoreSnapshot:Null<RobotSnapshot> = null;
  final eventRing = RobotEventRing();
  final sensorStreams = materia.robot.streams.SensorStreams();
  var closed:Bool = false;

  public function new(id:RobotId,
      final runtime:RobotRuntime,
      name:String,
      links:Array<String>,
      joints:Array<String>,
      ?options:RuntimeRobotAdapterOptions) {
    if (id == null || id == "") throw "RuntimeRobotAdapter requires a non-empty logical ID";
    if (runtime == null) throw "RuntimeRobotAdapter requires a runtime";
    final ownsRuntime = options?.ownsRuntime ?? false;
    final startRuntime = options?.startRuntime ?? false;
    final faultMessage = options?.faultMessage ?? "robot runtime fault";
    final executionPolicy = options?.executionPolicy;
    this.ownsRuntime = ownsRuntime;
    this.faultMessage = faultMessage;
    logicalId = id;
    observationOwner = RobotThreadToken.current();
    robotDescription = RobotDescription(id, name, links, joints, runtime.channels, runtime.couplings);
    final actual = runtime.capabilities(id);
    final policy = executionPolicy;
    var execution = actual.execution;
    if (policy != null) {
      if ((policy.plans && !execution.plans) || policy.maximumPolynomialDegree > execution.maximumPolynomialDegree
        || policy.maximumJoints > execution.maximumJoints
        || policy.maximumSegments > execution.maximumSegments || (policy.timedEvents
        && !execution.timedEvents) || (policy.replacementBoundaries && !execution.replacementBoundaries)
        || (policy.holdResume && !execution.holdResume)) {
        throw "Execution policy exceeds endpoint capabilities";
      }
      execution = policy.plans ? ExecutionCapabilities(true,
        {
          maximumPolynomialDegree: policy.maximumPolynomialDegree,
          maximumJoints: policy.maximumJoints,
          maximumSegments: policy.maximumSegments
        },
        {
          timedEvents: policy.timedEvents,
          replacementBoundaries: policy.replacementBoundaries,
          holdResume: policy.holdResume
        },
        actual.execution.polynomialLimits) : ExecutionCapabilities.unavailable();
    }
    robotCapabilities = RobotCapabilities(id,
      actual.jointCount,
      actual.controlModes,
      execution,
      actual.timing,
      actual.streams);
    if (startRuntime) {
      try runtime.start() catch (error:Exception) {
        if (ownsRuntime) runtime.dispose();
        throw error;
      }
    }
  }

  public function id():RobotId return logicalId;

  public function status():RobotStatus {
    if (closed) return Disconnected;
    return runtime.status();
  }

  public function description():RobotDescription return robotDescription;
  public function capabilities():RobotCapabilities return robotCapabilities;

  public function snapshot():RobotSnapshot {
    ensureOpen();
    final value = runtime.snapshot();
    final owner = RobotThreadToken.current() == observationOwner;
    if (owner && value == cachedRuntimeSnapshot && cachedCoreSnapshot != null) return cachedCoreSnapshot;
    if (owner) observe(value);
    final sensors = owner ? currentSensors : sensorFrames(value);
    final sequences = owner
      ? sensorStreams.sequences() : [for (frame in sensors) materia.robot.streams.StreamSequence(frame.sensorId,
      frame.kind,
      frame.sequence,
      frame.sourceClockId)];
    final snap = RobotSnapshot(logicalId, value.sequence, value.sourceTimestampNs, {
      positionsOwned: value.q,
      velocitiesOwned: value.dq,
      effortsOwned: value.effort,
      setpointOwned: value.setpoint
    }, value.mode, value.faultCode, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: sensors,
      sourceClockId: runtime.endpoint.sourceClockId(),
      receivedClockId: "robotkit.monotonic",
      safety: value.safety,
      trajectoryQueueDepth: value.trajectoryQueueDepth,
      trajectoryActive: value.trajectoryActive,
      trajectoryTimeNs: value.trajectoryTimeNs,
      trajectoryDurationNs: value.trajectoryDurationNs,
      trajectoryTag: value.trajectoryTag,
      trajectoryTagTimeNs: value.trajectoryTagTimeNs,
      sessionState: value.sessionState,
      activePlanId: value.activePlanId,
      committedUntilNs: value.committedUntilNs,
      queueEndTimeNs: value.queueEndTimeNs,
      streamSequences: sequences
    });
    if (owner) {
      cachedRuntimeSnapshot = value;
      cachedCoreSnapshot = snap;
    }
    return snap;
  }

  public function fault():Null<RobotFault> {
    if (closed) return null;
    final value = runtime.snapshot();
    if (value.faultCode == 0 && value.safety != RobotKitRuntimeConstants.RK_SAFETY_FAULT) return null;
    if (value.faultCode == RobotKitRuntimeConstants.RK_FAULT_TRAJECTORY_UNDERFLOW) {
      return RobotFault(logicalId,
        value.faultCode,
        "trajectory_underflow",
        false);
    }
    if (value.faultCode == RobotKitRuntimeConstants.RK_FAULT_LIMIT_SWITCH) {
      return RobotFault(logicalId,
        value.faultCode,
        "limit_switch",
        true);
    }
    if (value.faultCode == RobotKitRuntimeConstants.RK_FAULT_RAMP_LIMIT) {
      return RobotFault(logicalId,
        value.faultCode,
        "ramp_limit",
        true);
    }
    return RobotFault(logicalId, value.faultCode, faultMessage, true);
  }

  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return eventRing.events(afterOrdinal, max);

  public function publishObservation(value:materia.robot.streams.ImageDetectionObservation):RobotEvent {
    sensorStreams.publish(materia.robot.streams.SensorStreamSample.inference(value));
    return eventRing.publish(value);
  }

  public function submit(command:RobotCommand):Void {
    ensureOpen();
    switch command {
      case JointTargets(targets, expiryNs):
        // In-process, the deadline is on the snapshot's source clock, which the runtime maps itself.
        commandSequence++;
        runtime.submitTargets(targets,
          commandSequence,
          null,
          expiryNs == null || Int64.compare(expiryNs, Int64.ofInt(0)) == 0 ? null : expiryNs);
      case ExecutionPlan(plan):
        if (!robotCapabilities.execution.plans) throw "Runtime endpoint does not support execution plans";
        final contract = robotCapabilities.execution;
        final payload = plan.arrays;
        final count = payload?.count() ?? plan.segments.length;
        if (plan.startPosition.length > contract.maximumJoints
          || count > contract.maximumSegments || (plan.events.length > 0 && !contract.timedEvents)
          || (Int64.compare(plan.replaceAfterPlanId,
          Int64.ofInt(0)) != 0 && !contract.replacementBoundaries)) {
          throw "Plan exceeds endpoint execution capabilities";
        }
        for (index in 0...count) {
          final degree = payload?.degrees?.get(index) ?? plan.segments[index].degree;
          if (degree > contract.maximumPolynomialDegree) throw "Plan exceeds endpoint polynomial degree";
        }
        final pending = pendingPlanSequence;
        var sequence:Int;
        if (pending != null
          && pending.sequence == commandSequence && pending.planId == plan.planId) {
          sequence = pending.sequence;
        }
        else {
          commandSequence++;
          sequence = commandSequence;
        }
        pendingPlanSequence = null;
        try runtime.submitPlan(plan, sequence) catch (error:RobotRuntimeError) {
          // Retry an immutable publication without consuming another identity.
          // Intervening commands advance commandSequence and supersede it.
          if (error.status == RobotKitRuntimeConstants.RK_ERROR_QUEUE_FULL) {
            pendingPlanSequence = {
              planId: plan.planId,
              sequence: sequence
            };
          }
          throw error;
        }
      case Hold:
        if (!robotCapabilities.execution.holdResume) throw "Endpoint cannot hold a plan";
        commandSequence++;
        runtime.submitHold(commandSequence);
      case Resume:
        if (!robotCapabilities.execution.holdResume) throw "Endpoint cannot resume a plan";
        commandSequence++;
        runtime.submitResume(commandSequence);
      case FeedOverride(scale):
        commandSequence++;
        runtime.submitFeedOverride(commandSequence, scale);
      case Abort:
        commandSequence++;
        runtime.submitAbort(commandSequence);
    }
  }

  public function stop(mode:StopMode):Void {
    ensureOpen();
    commandSequence++;
    runtime.submitStop(commandSequence, mode == StopMode.Emergency);
  }

  public function resetSafety():Void {
    ensureOpen();
    commandSequence++;
    runtime.resetSafety(commandSequence);
  }

  public function streams():materia.robot.streams.SensorStreams {
    ensureOpen();
    // Playback reads immutable samples; owner-thread subscribers are only notified by their owner.
    if (RobotThreadToken.current() != observationOwner) {
      final snapshot = materia.robot.streams.SensorStreams();
      snapshot.publishFrames(sensorFrames(runtime.snapshot()));
      return snapshot;
    }
    observe(runtime.snapshot());
    return sensorStreams;
  }

  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void {
    if (listener != null) observationOwner = RobotThreadToken.current();
    changeListener = listener;
  }

  public function close():Void {
    if (closed) return;
    closed = true;
    changeListener = null;
    if (ownsRuntime) runtime.dispose();
  }

  public function dispose():Void {
    close();
  }

  function sensorFrames(value:materia.robot.runtime.RobotSnapshot):Array<SensorFrame> {
    // Externally published sensors (cameras, GNSS) update without a native
    // state change, so compare the sensor frames as well as the sequence.
    final sensors = RobotSensorFrames.fromRuntimeSnapshot(value);
    // Native slots are sampled by the endpoint on its joint clock. External frames retain
    // their publisher's domain; an unspecified external clock must remain unresolved.
    var needsRewrite = false;
    for (frame in sensors) {
      if (frame.sourceClockId == "unspecified" && RobotRuntimeSensorBlueprint.isNativeKind(frame.kind)) {
        needsRewrite = true;
        break;
      }
    }
    if (!needsRewrite) return sensors;
    final clockId = runtime.endpoint.sourceClockId();
    for (i in 0...sensors.length) {
      final frame = sensors[i];
      if (frame.sourceClockId == "unspecified" && RobotRuntimeSensorBlueprint.isNativeKind(frame.kind)) {
        sensors[i] = SensorFrame(frame.sensorId, frame.kind, frame.frameId, frame.sequence, frame.sourceTimestampNs, [],
          {
            receivedTimestampNs: frame.receivedTimestampNs,
            linkId: frame.linkId,
            sourceClockId: clockId,
            receivedClockId: frame.receivedClockId,
            image: frame.image,
            valuesOwned: frame.values,
            mountPositionOwned: frame.mountPosition,
            mountRotationOwned: frame.mountRotation
          });
      }
    }
    return sensors;
  }

  function observe(value:materia.robot.runtime.RobotSnapshot):Void {
    final sensors = sensorFrames(value);
    final clock = runtime.endpoint.sourceClockId();
    if (clock == observedClock
      && value.sequence == observedSequence && value.receivedTimestampNs == observedReceipt
      && sameSensors(currentSensors,
      sensors)) {
      return;
    }
    observedSequence = value.sequence;
    observedReceipt = value.receivedTimestampNs;
    observedClock = clock;
    currentSensors = sensors;
    sensorStreams.publishFrames(sensors);
    final listener = changeListener;
    if (listener != null) listener(logicalId);
  }

  static function sameSensors(left:Array<SensorFrame>, right:Array<SensorFrame>):Bool {
    if (left == null || left.length != right.length) return false;
    for (index in 0...left.length) {
      final a = left[index];
      final b = right[index];
      if (a.sensorId != b.sensorId || a.sequence != b.sequence || a.sourceClockId != b.sourceClockId
        || a.sourceTimestampNs != b.sourceTimestampNs || a.receivedTimestampNs != b.receivedTimestampNs) {
        return false;
      }
    }
    return true;
  }

  function ensureOpen():Void {
    if (closed) throw "RuntimeRobotAdapter has been closed";
  }
}
