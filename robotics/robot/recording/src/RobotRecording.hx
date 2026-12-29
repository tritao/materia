package materia.robot.recording;

import materia.robot.core.JointTarget;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.world.RobotWorld;
import materia.robot.world.RobotWorldEvent;
import materia.robot.world.RobotWorldSubscription;
import materia.robot.world.WorldSnapshot;

import std.Int64;
/** In-memory deterministic log used by tests, diagnostics, and replay tools. */
class RobotRecording implements RobotRecordingSink {
  public final commands:Array<RobotCommand> = [];
  public final snapshots:Array<RobotSnapshot> = [];
  public final faults:Array<RobotFault> = [];
  public final worlds:Array<WorldSnapshot> = [];
  public final processEvents:Array<FiredProcessEvent> = [];
  public final events:Array<RobotRecordingEvent> = [];
  public final entries:Array<RobotRecordingEntry> = [];
  var nextOrdinal:Int64 = Int64.ofInt(0);

  public function new() {}

  public function recordCommand(command:RobotCommand, robotId:RobotId = ""):Void {
    switch command {
      case JointTargets(targets, expiryNs):
        final copy = RobotCommand.JointTargets(JointTarget.copyBatch(targets), expiryNs);
        commands.push(copy);
        events.push(RobotRecordingEvent.Command(copy));
        append(RobotRecordingEvent.Command(copy), robotId);
      case ExecutionPlan(plan):
        final copy = RobotCommand.ExecutionPlan(plan.copy());
        commands.push(copy);
        events.push(RobotRecordingEvent.Command(copy));
        append(RobotRecordingEvent.Command(copy), robotId);
      case Hold | Resume | Abort | FeedOverride(_):
        commands.push(command);
        events.push(RobotRecordingEvent.Command(command));
        append(RobotRecordingEvent.Command(command), robotId);
    }
  }

  public function recordSnapshot(snapshot:RobotSnapshot):Void {
    final copy = copyRobotSnapshot(snapshot);
    snapshots.push(copy);
    events.push(RobotRecordingEvent.RobotSnapshot(copyRobotSnapshot(copy)));
    append(RobotRecordingEvent.RobotSnapshot(copyRobotSnapshot(copy)), copy.id);
  }

  public function recordFault(fault:RobotFault):Void {
    final copy = RobotFault(fault.id, fault.code, fault.message, fault.fatal);
    faults.push(copy);
    events.push(RobotRecordingEvent.Fault(RobotFault(copy.id, copy.code, copy.message, copy.fatal)));
    append(RobotRecordingEvent.Fault(RobotFault(copy.id, copy.code, copy.message, copy.fatal)), copy.id);
  }

  public function recordWorld(snapshot:WorldSnapshot):Void {
    final source = Map<RobotId, RobotSnapshot>();
    for (id in snapshot.robotIds()) {
      final robot = snapshot.robot(id);
      if (robot != null) source.set(id, robot);
    }
    final copy = WorldSnapshot(snapshot.sequence,
      snapshot.topologyRevision,
      snapshot.sourceTimestampNs,
      source,
      snapshot.receivedTimestampNs);
    worlds.push(copy);
    events.push(RobotRecordingEvent.World(copy));
    append(RobotRecordingEvent.World(copy), "");
  }

  public function recordSensor(robotId:RobotId, sensor:SensorFrame):Void {
    final copy = sensor.copy();
    events.push(RobotRecordingEvent.Sensor(robotId, copy));
    append(RobotRecordingEvent.Sensor(robotId, copy.copy()), robotId);
  }

  public function recordProcessEvent(robotId:RobotId, value:FiredProcessEvent):Void {
    if (value == null) throw "Process record is required";
    processEvents.push(value);
    events.push(RobotRecordingEvent.ProcessEvent(value));
    append(RobotRecordingEvent.ProcessEvent(value), robotId);
  }

  public function recordRobotEvent(robotId:RobotId, value:RobotEvent):Void {
    if (value == null) throw "Robot event is required";
    switch value {
      case Observation(_, _):
        recordChannel(robotId, "perception.image_detections", value);
      case Overflow(_, _):
        // The next observation's ordinal preserves this gap.
    }
  }

  public function recordChannel(robotId:RobotId, name:String, payload:Any):Void {
    if (name == null || name == "" || payload == null) throw "Recording channel requires a name and payload";
    final event = RobotRecordingEvent.Channel(robotId, name, payload);
    events.push(event);
    append(event, robotId);
  }

  /** Records one owner-thread world notification in arrival order. */
  public function recordEvent(event:RobotWorldEvent):Void switch event {
    case RobotAttached(id):
      pushWorldEvent(RobotAttached(id), id);
    case RobotDetached(id):
      pushWorldEvent(RobotDetached(id), id);
    case RobotChanged(id):
      pushWorldEvent(RobotChanged(id), id);
  }

  /** Subscribes this recording to lifecycle and adapter events. */
  public function attach(world:RobotWorld):RobotWorldSubscription {
    if (world == null) throw "RobotRecording requires a RobotWorld";
    return world.subscribe(recordEvent);
  }

  public static function copyRobotSnapshot(value:RobotSnapshot):RobotSnapshot return RobotSnapshot(value.id,
    value.sourceSequence, value.sourceTimestampNs, {
      positions: value.positions.toArray(),
      velocities: value.velocities.toArray(),
      efforts: value.efforts.toArray(),
      setpointPositions: value.setpointPositions.toArray()
    }, value.mode, value.faultCode, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: value.sensors.toArray(),
      sourceClockId: value.sourceClockId,
      receivedClockId: value.receivedClockId,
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
      streamSequences: value.streamSequences
    });

  function pushWorldEvent(event:RobotWorldEvent, robotId:RobotId):Void {
    events.push(RobotRecordingEvent.WorldEvent(event));
    append(RobotRecordingEvent.WorldEvent(event), robotId);
  }

  function append(event:RobotRecordingEvent, robotId:RobotId):Void {
    var sequence = Int64.ofInt(0);
    var timestamp = Int64.ofInt(0);
    var clock = "unspecified";
    switch event {
      case RobotSnapshot(value):
        sequence = value.sourceSequence;
        timestamp = value.sourceTimestampNs;
        clock = value.sourceClockId;
      case Sensor(_, value):
        sequence = value.sequence;
        timestamp = value.sourceTimestampNs;
        clock = value.sourceClockId;
      case ProcessEvent(value):
        timestamp = value.appliedOwnerTimeNs;
        clock = "runtime-owner";
      case _:
        // Event-specific fields remain zero when the source contract has none.
    }
    entries.push(RobotRecordingEntry(nextOrdinal, robotId, event, {
      sourceSequence: sequence,
      sourceTimestampNs: timestamp,
      sourceClockId: clock
    }));
    nextOrdinal = Int64.add(nextOrdinal, Int64.ofInt(1));
  }

  /** Used by persistent readers after schema validation. */
  public function ingest(entry:RobotRecordingEntry):Void {
    if (entry == null) throw "Cannot ingest a null recording entry";
    entries.push(entry);
    events.push(entry.event);
    switch entry.event {
      case Command(value):
        commands.push(value);
      case RobotSnapshot(value):
        snapshots.push(copyRobotSnapshot(value));
      case Fault(value):
        faults.push(RobotFault(value.id, value.code, value.message, value.fatal));
      case World(value):
        worlds.push(value);
      case ProcessEvent(value):
        processEvents.push(value);
      case Sensor(_, _), WorldEvent(_), Channel(_, _, _):
    }
    if (Int64.compare(entry.ordinal, nextOrdinal) >= 0) nextOrdinal = Int64.add(entry.ordinal, Int64.ofInt(1));
  }
}
