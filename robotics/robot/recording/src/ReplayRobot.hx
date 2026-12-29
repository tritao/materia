package materia.robot.recording;

import materia.robot.core.ExecutionCapabilities;
import materia.robot.core.JointTargetMode;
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
import std.collections.ReadonlyArray;

/**
 * Robot adapter that deterministically replays one recorded robot.
 *
 * ReplayRobot observes commands but does not execute them. Its default
 * capabilities intentionally do not claim queue or plan support. A caller
 * replaying a plan-based controller must pass capabilities with both
 * execution.plans enabled.
 */
class ReplayRobot implements Robot implements std.Disposable {
  public final logicalId:RobotId;
  /** Commands produced while replaying; never written into the source recording. */
  public final generatedCommands:RobotRecording;
  final descriptionValue:RobotDescription;
  final capabilitiesValue:RobotCapabilities;
  final source:Array<ReplayObservation> = [];
  final eventRing = RobotEventRing();
  final sensorStreams = materia.robot.streams.SensorStreams();
  var index:Int = 0;
  var listener:Null<(RobotId) -> Void> = null;
  var closed:Bool = false;

  public function new(id:RobotId,
      recording:RobotRecording,
      ?description:RobotDescription,
      ?capabilities:RobotCapabilities,
      ?generatedCommands:RobotRecording) {
    if (id == null || id == "") throw "ReplayRobot requires a non-empty recorded robot ID";
    if (recording == null) throw "ReplayRobot requires a recording";
    logicalId = id;
    this.generatedCommands = generatedCommands ?? RobotRecording();
    buildTimeline(logicalId, source, recording);
    descriptionValue = description ?? RobotDescription(id, id, [], []);
    capabilitiesValue = capabilities ?? RobotCapabilities(id,
      source.length == 0 ? 0 : source[0].snapshot.positions.length,
      [JointTargetMode.Position],
      ExecutionCapabilities.unavailable(),
      TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));
    if (source.length > 0) {
      sensorStreams.publishFrames(source[0].frames);
      for (event in source[0].events) restoreStreamEvent(event);
    }
  }

  public function id():RobotId return logicalId;
  public function status():RobotStatus return closed ? Disconnected : Ready;
  public function description():RobotDescription return descriptionValue;
  public function capabilities():RobotCapabilities return capabilitiesValue;

  public function snapshot():RobotSnapshot {
    ensureLive();
    return source.length == 0 ? emptySnapshot() : RobotRecording.copyRobotSnapshot(source[index].snapshot);
  }

  public function streams():materia.robot.streams.SensorStreams {
    ensureLive();
    if (source.length > 0) sensorStreams.publishFrames(source[index].frames);
    return sensorStreams;
  }
  public function events(afterOrdinal:Int64, max:Int):Array<RobotEvent> return eventRing.events(afterOrdinal, max);

  public function fault():Null<RobotFault> {
    ensureLive();
    if (source.length == 0) return null;
    final value = source[index].fault;
    if (value == null) return null;
    return RobotFault(value.id, value.code, value.message, value.fatal);
  }

  public function submit(command:RobotCommand):Void {
    ensureLive();
    generatedCommands.recordCommand(command, logicalId);
  }

  public function stop(mode:StopMode):Void ensureLive();
  public function resetSafety():Void ensureLive();

  /** Advances one selected robot observation in recording ordinal order. */
  public function advance():Bool {
    if (closed || source.length == 0 || index + 1 >= source.length) return false;
    index++;
    sensorStreams.publishFrames(source[index].frames);
    for (event in source[index].events) restoreStreamEvent(event);
    final value = listener;
    if (value != null) value(logicalId);
    return true;
  }

  public function setChangeListener(value:Null<(RobotId) -> Void>):Void listener = value;
  public function close():Void {
    closed = true;
    listener = null;
  }

  public function dispose():Void {
    close();
  }

  function restoreStreamEvent(event:RobotEvent):Void {
    eventRing.restore(event);
    if (event is Observation(_, value)) {
      sensorStreams.publish(materia.robot.streams.SensorStreamSample.inference(value));
    }
  }

  static function buildTimeline(logicalId:RobotId, source:Array<ReplayObservation>, recording:RobotRecording):Void {
    final nextSnapshots:Map<String, RobotSnapshot> = [];
    var nextSnapshot:Null<RobotSnapshot> = null;
    for (offset in 0...recording.entries.length) {
      final entry = recording.entries[recording.entries.length - offset - 1];
      if (nextSnapshot != null) nextSnapshots.set(std.Int64.toStr(entry.ordinal), nextSnapshot);
      switch entry.event {
        case RobotSnapshot(value) if (value.id == logicalId):
          nextSnapshot = value;
        case World(value):
          final selected = value.robot(logicalId);
          if (selected != null) nextSnapshot = selected;
        case _:
      }
    }
    var frames:Array<SensorFrame> = [];
    var current = emptySnapshotOf(logicalId);
    var hasSnapshot = false;
    var currentFault:Null<RobotFault> = null;
    for (entry in recording.entries) {
      switch entry.event {
        case RobotSnapshot(value) if (value.id == logicalId):
          hasSnapshot = true;
          current = RobotRecording.copyRobotSnapshot(value);
          frames = mergeFrames(frames, value.sensors.toArray());
          if (value.faultCode == 0) currentFault = null;
          source.push(ReplayObservation(current, currentFault, null, frames));
        case Sensor(robotId, value) if (robotId == logicalId):
          final sensors = frames.copy();
          var replaced = false;
          for (sensorIndex in 0...sensors.length) {
            if (sensors[sensorIndex].sensorId == value.sensorId) {
              sensors[sensorIndex] = value.copy();
              replaced = true;
              break;
            }
          }
          if (!replaced) sensors.push(value.copy());
          frames = sensors;
          final upcoming = nextSnapshots.get(std.Int64.toStr(entry.ordinal));
          var belongsToNext = false;
          if (upcoming != null) {
            for (sequence in upcoming.streamSequences) {
              if (sequence.streamId == value.sensorId
                && sequence.sourceClockId == value.sourceClockId && std.Int64.compare(sequence.sequence,
                value.sequence) == 0) {
                belongsToNext = true;
              }
            }
          }
          if (hasSnapshot
            && !belongsToNext && source.length > 0
            && (value.sourceClockId != current.sourceClockId || std.Int64.compare(value.sourceTimestampNs,
            current.sourceTimestampNs) <= 0)) {
            // Bulk delivery is independent of control observation boundaries.
            final previous = source[source.length - 1];
            source[source.length - 1] = ReplayObservation(previous.snapshot, previous.fault, previous.events,
              frames);
          }
        case Fault(value) if (value.id == logicalId):
          currentFault = RobotFault(value.id, value.code, value.message, value.fatal);
          current = copyWith(current, current.sensors.toArray(), value.code);
          source.push(ReplayObservation(current, currentFault, null, frames));
        case World(value):
          final selected = value.robot(logicalId);
          if (selected != null) {
            hasSnapshot = true;
            current = RobotRecording.copyRobotSnapshot(selected);
            frames = mergeFrames(frames, selected.sensors.toArray());
            if (current.faultCode == 0) currentFault = null;
            source.push(ReplayObservation(current, currentFault, null, frames));
          }
        case Channel(robotId, "perception.image_detections", payload) if (robotId == logicalId):
          final event = payload as? RobotEvent
            ?? throw Exception("Expected RobotEvent payload for perception.image_detections");
          source.push(ReplayObservation(current, currentFault, [event], frames));
        case Command(_), WorldEvent(_), RobotSnapshot(_), Sensor(_, _), Fault(_), ProcessEvent(_), Channel(_, _, _):
      }
    }
    if (!hasSnapshot
      && frames.length > 0) {
      source.push(ReplayObservation(copyWith(current, frames, current.faultCode),
        currentFault,
        null,
        frames));
    }
  }

  function emptySnapshot():RobotSnapshot return emptySnapshotOf(logicalId);

  static function emptySnapshotOf(logicalId:RobotId):RobotSnapshot return RobotSnapshot(logicalId, std.Int64.ofInt(0),
    std.Int64.ofInt(0), {
      positions: [],
      velocities: [],
      efforts: []
    }, 0, 0);

  static function copyWith(value:RobotSnapshot,
      sensors:Array<SensorFrame>, faultCode:Int):RobotSnapshot return RobotSnapshot(value.id, value.sourceSequence,
    value.sourceTimestampNs, {
      positions: value.positions.toArray(),
      velocities: value.velocities.toArray(),
      efforts: value.efforts.toArray(),
      setpointPositions: value.setpointPositions.toArray()
    }, value.mode, faultCode, {
      receivedTimestampNs: value.receivedTimestampNs,
      sensors: sensors,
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
      streamSequences: mergeSequences(value.streamSequences, sensors)
    });

  static function mergeFrames(previous:ReadonlyArray<SensorFrame>, updates:Array<SensorFrame>):Array<SensorFrame> {
    final frames = [for (frame in previous) frame.copy()];
    for (update in updates) {
      var replaced = false;
      for (index in 0...frames.length) {
        if (frames[index].sensorId == update.sensorId) {
          frames[index] = update.copy();
          replaced = true;
          break;
        }
      }
      if (!replaced) frames.push(update.copy());
    }
    return frames;
  }

  static function mergeSequences(previous:ReadonlyArray<materia.robot.streams.StreamSequence>,
      frames:Array<SensorFrame>):Array<materia.robot.streams.StreamSequence> {
    final sequences = previous.copy();
    for (frame in frames) {
      final value = materia.robot.streams.StreamSequence(frame.sensorId, frame.kind, frame.sequence,
        frame.sourceClockId);
      var replaced = false;
      for (index in 0...sequences.length) {
        if (sequences[index].streamId == frame.sensorId) {
          sequences[index] = value;
          replaced = true;
          break;
        }
      }
      if (!replaced) sequences.push(value);
    }
    return sequences;
  }

  function ensureLive():Void if (closed) throw "ReplayRobot has been closed";
}

private class ReplayObservation {
  public final snapshot:RobotSnapshot;
  public final fault:Null<RobotFault>;
  public final events:Array<RobotEvent>;
  public final frames:Array<SensorFrame>;
  public function new(snapshot:RobotSnapshot,
      fault:Null<RobotFault>,
      ?events:Array<RobotEvent>,
      ?frames:Array<SensorFrame>) {
    this.snapshot = RobotRecording.copyRobotSnapshot(snapshot);
    this.fault = fault == null ? null : RobotFault(fault.id, fault.code, fault.message, fault.fatal);
    this.events = events?.copy() ?? [];
    this.frames = frames == null ? snapshot.sensors.toArray() : [for (frame in frames) frame.copy()];
  }
}
