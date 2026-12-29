package materia.robot.remote;

import materia.robot.core.ExecutionCapabilities;
import materia.robot.core.Robot;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.RobotStatus;
import materia.robot.core.SensorFrame;
import materia.robot.core.StopMode;
import materia.robot.core.TimingCapabilities;

import materia.trajectory.validation.ValidationGuarantee;

import RobotKitRuntime;
import haxeon.platform.event.EventPump;
import materia.robot.client.RobotClient;
import materia.robot.protocol.CameraFrameData;
import materia.robot.protocol.RobotStateMsg;
import materia.robot.protocol.SensorFrameMsg;
import nativekit.ffi.NativeKit;
import std.Int64;

/** Live robot adapter reached through RobotClient/RobotProtocol. */
class RemoteRobot implements Robot implements std.Disposable {
  public final logicalId:RobotId;

  final client:RobotClient;
  final bulkClient:RobotClient;
  var connectionHost:String = "";
  var connectionPort:Int = 0;
  var connectionEvents:Null<EventPump>;
  var bulkStarted:Bool = false;
  var currentSnapshot:RobotSnapshot;
  var currentFault:Null<RobotFault> = null;
  var currentSensors:Array<SensorFrame> = [];
  final eventRing = RobotEventRing();
  final sensorStreams = materia.robot.streams.SensorStreams();
  var lastWireObservationOrdinal:Int64 = Int64.ofInt(0);
  final sensorSourceReceipts:Map<String, Int64> = [];
  var changeListener:Null<(RobotId) -> Void> = null;

  public function new(id:RobotId, ?credentials:materia.robot.auth.ClientCredentials) {
    if (id == null || id == "") throw "RemoteRobot requires a non-empty logical ID";
    logicalId = id;
    client = RobotClient("materia-world-" + id, "controller", credentials);
    bulkClient = RobotClient("materia-streams-" + id, "stream", credentials);
    currentSnapshot = RobotSnapshot(id, Int64.ofInt(0), Int64.ofInt(0), {positions: [], velocities: [], efforts: []}, 0,
      0);
    client.stateListener = onState;
    client.faultListener = onFault;
    client.statusListener = onStatus;
    client.sensorListener = onSensor;
    bulkClient.sensorListener = onSensor;
    bulkClient.cameraListener = onCamera;
    client.subscribeCamera = false;
    bulkClient.subscribeCamera = false;
    bulkClient.imageDetectionListener = onImageDetection;
    client.subscribeObservations = false;
  }

  /** Request image frames before connecting. */
  public function enableCamera(maxRateHz:Float = 0.0):Void {
    if (client.subscriptionLocked()) throw "Camera subscription must be set before connect";
    bulkClient.subscribeCamera = true;
    bulkClient.cameraMaxRateHz = maxRateHz;
  }

  /** Request robotd-produced observations before connecting. */
  public function enableObservations():Void {
    if (client.subscriptionLocked()) throw "Observation subscription must be set before connect";
    bulkClient.subscribeObservations = true;
  }

  public function streamCapabilities():Array<String> {
    final value = client.welcome;
    return value?.capabilities?.copy() ?? [];
  }

  public function id():RobotId return logicalId;

  /** Negotiated wire identity, exposed for transport diagnostics only. */
  public function protocolRobotId():Null<Int64> {
    final value = client.welcome;
    return value?.robotId;
  }

  /** Connects this adapter using the host's event pump. */
  public function connect(host:String, port:Int, events:EventPump):Void {
    connectionHost = host;
    connectionPort = port;
    connectionEvents = events;
    client.connectWithEvents(host, port, events);
  }
  function connectBulk():Void {
    if (!bulkStarted && client.isReady() && connectionEvents != null) {
      bulkStarted = true;
      bulkClient.connectWithEvents(connectionHost, connectionPort, connectionEvents);
    }
  }

  public function status():RobotStatus {
    if (currentFault != null && currentFault.fatal) return Fault;
    if (client.isReady()) return Ready;
    if (client.isConnected()) return Connecting;
    return Disconnected;
  }

  public function description():RobotDescription {
    final value = client.description;
    return value == null ? RobotDescription(logicalId, logicalId, [], []) : RobotDescription(logicalId,
      value.name,
      value.links,
      value.joints);
  }

  public function capabilities():RobotCapabilities {
    final value = client.capabilities;
    return value == null ? RobotCapabilities(logicalId,
      0,
      [],
      ExecutionCapabilities.unavailable(),
      TimingCapabilities(false, false, Unchecked)) : materia.robot.protocol.CapabilityCodec.decode(value,
      logicalId);
  }

  public function snapshot():RobotSnapshot return RobotSnapshot(currentSnapshot.id, currentSnapshot.sourceSequence,
    currentSnapshot.sourceTimestampNs, {
      positions: currentSnapshot.positions.toArray(),
      velocities: currentSnapshot.velocities.toArray(),
      efforts: currentSnapshot.efforts.toArray()
    }, currentSnapshot.mode, currentSnapshot.faultCode, {
      receivedTimestampNs: currentSnapshot.receivedTimestampNs,
      sensors: currentSensors,
      sourceClockId: currentSnapshot.sourceClockId,
      receivedClockId: currentSnapshot.receivedClockId,
      safety: currentSnapshot.safety,
      trajectoryQueueDepth: currentSnapshot.trajectoryQueueDepth,
      trajectoryActive: currentSnapshot.trajectoryActive,
      trajectoryTimeNs: currentSnapshot.trajectoryTimeNs,
      trajectoryDurationNs: currentSnapshot.trajectoryDurationNs,
      trajectoryTag: currentSnapshot.trajectoryTag,
      trajectoryTagTimeNs: currentSnapshot.trajectoryTagTimeNs,
      sessionState: currentSnapshot.sessionState,
      activePlanId: currentSnapshot.activePlanId,
      committedUntilNs: currentSnapshot.committedUntilNs,
      queueEndTimeNs: currentSnapshot.queueEndTimeNs,
      streamSequences: currentSnapshot.streamSequences
    });

  public function streams():materia.robot.streams.SensorStreams return sensorStreams;

  public function fault():Null<RobotFault> return currentFault;

  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return eventRing.events(afterOrdinal, max);

  public function publishObservation(value:materia.robot.streams.ImageDetectionObservation):RobotEvent {
    sensorStreams.publish(materia.robot.streams.SensorStreamSample.inference(value));
    final event = eventRing.publish(value);
    notifyChanged();
    return event;
  }

  function onImageDetection(value:materia.robot.protocol.ImageDetectionObservationMsg):Void {
    final welcome = client.welcome;
    if (welcome != null && Int64.compare(value.robotId, welcome.robotId) != 0) return;
    try {
      final observation = value.toObservation();
      if (Int64.compare(value.ordinal, lastWireObservationOrdinal) > 0) {
        final gap = Int64.sub(value.ordinal, lastWireObservationOrdinal);
        if (Int64.compare(gap, Int64.ofInt(1)) > 0) {
          final missing = Int64.sub(gap, Int64.ofInt(1));
          if (Int64.compare(missing, Int64.ofInt(2147483647)) > 0) throw "Observation gap exceeds supported range";
          eventRing.skip(Int64.toInt(missing));
        }
      }
      lastWireObservationOrdinal = value.ordinal;
      publishObservation(observation);
    } catch (error:Exception) {
      println('RemoteRobot ${logicalId}: discarded malformed image detection: $error');
    }
  }

  public function submit(command:RobotCommand):Void switch command {
    case JointTargets(targets, expiryNs):
      client.sendJointTargets(targets, expiryNs);
    case ExecutionPlan(plan):
      client.submitPlan(plan);
    case Hold:
      client.hold();
    case Resume:
      client.resume();
    case FeedOverride(scale):
      client.feedOverride(scale);
    case Abort:
      client.abort();
  }

  public function stop(mode:StopMode):Void {
    client.stop("world stop", mode == StopMode.Emergency);
  }

  public function resetSafety():Void client.resetSafety();

  public function setChangeListener(listener:Null<(RobotId) -> Void>):Void {
    changeListener = listener;
  }

  public function close():Void {
    bulkClient.close();
    client.close();
    sensorStreams.clear();
  }

  public function dispose():Void {
    close();
  }

  function onState(value:RobotStateMsg):Void {
    connectBulk();
    currentSnapshot = RobotSnapshot(logicalId, value.sequence, value.sourceTimestampNs, {
      positions: value.q,
      velocities: value.dq,
      efforts: value.effort
    }, value.mode, value.fault, {
      receivedTimestampNs: NativeKit.nk_time_now_ns(),
      sensors: currentSensors,
      sourceClockId: "unspecified",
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
      streamSequences: materia.robot.protocol.StreamSequenceMsg.values(value.streamSequences)
    });
    notifyChanged();
  }

  function onFault(value:materia.robot.protocol.Fault):Void {
    currentFault = RobotFault(logicalId, value.code, value.message, value.fatal);
    notifyChanged();
  }

  function onSensor(value:SensorFrameMsg):Void {
    final welcome = client.welcome;
    if (welcome != null && Int64.compare(value.robotId, welcome.robotId) != 0) return;
    final frame = SensorFrame(value.sensorId, value.kind, value.frameId, value.sequence, value.sourceTimestampNs,
      value.values, {
        receivedTimestampNs: NativeKit.nk_time_now_ns(),
        linkId: value.linkId,
        mountPosition: value.mountPosition,
        mountRotation: value.mountRotation
      });
    updateSensor(frame, value.receivedTimestampNs);
  }

  function onCamera(value:CameraFrameData):Void {
    final metadata = value.frame;
    final welcome = client.welcome;
    if (welcome != null && Int64.compare(metadata.robotId, welcome.robotId) != 0) return;
    final image = value.image();
    final frame = SensorFrame(metadata.sensorId, metadata.kind, metadata.frameId, metadata.sequence,
      metadata.sourceTimestampNs, [], {
        receivedTimestampNs: NativeKit.nk_time_now_ns(),
        linkId: metadata.linkId,
        mountPosition: metadata.mountPosition,
        mountRotation: metadata.mountRotation,
        sourceClockId: metadata.sourceClockId,
        receivedClockId: "robotkit.monotonic",
        image: image
      });
    updateSensor(frame, metadata.receivedTimestampNs);
  }

  function updateSensor(frame:SensorFrame, sourceReceipt:Int64):Void {
    var replaced = false;
    for (index in 0...currentSensors.length) {
      if (currentSensors[index].sensorId == frame.sensorId) {
        final old = currentSensors[index];
        if (old.sequence == frame.sequence && old.sourceTimestampNs == frame.sourceTimestampNs
          && sensorSourceReceipts.get(frame.sensorId) == sourceReceipt) {
          return;
        }
        currentSensors[index] = frame;
        replaced = true;
        break;
      }
    }
    if (!replaced) currentSensors.push(frame);
    sensorStreams.publish(materia.robot.streams.SensorStreamSample.sensor(frame));
    sensorSourceReceipts.set(frame.sensorId, sourceReceipt);
    notifyChanged();
  }

  function onStatus():Void {
    connectBulk();
    if (client.lastFault == null) currentFault = null;
    notifyChanged();
  }

  function notifyChanged():Void {
    final listener = changeListener;
    if (listener != null) listener(logicalId);
  }
}
