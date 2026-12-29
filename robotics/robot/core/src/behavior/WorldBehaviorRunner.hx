package materia.robot.behavior;

import materia.robot.core.Robot;
import std.Int64;

/** Runs identical application behavior against simulated or remote adapters. */
class WorldBehaviorRunner {
  var hasObservation:Bool = false;
  var lastObservationKey:String = "";
  var lastEventOrdinal:Int64 = Int64.ofInt(0);

  public function new(public final behavior:WorldBehavior) {
    if (behavior == null) throw "WorldBehaviorRunner requires a behavior";
  }

  public function update(robot:Robot):Int {
    final snapshot = robot.snapshot();
    final key = observationKey(snapshot);
    final events = robot.events(lastEventOrdinal, 256);
    if (hasObservation && key == lastObservationKey && events.length == 0) return 0;
    if (events.length > 0) lastEventOrdinal = materia.robot.core.RobotEventRing.ordinalOf(events[events.length - 1]);
    hasObservation = true;
    lastObservationKey = key;
    final commands:Array<materia.robot.core.RobotCommand> = [];
    behavior.update(WorldBehaviorContext(snapshot, events, commands, robot.streams().latestFrames()));
    for (command in commands) robot.submit(command);
    return commands.length;
  }

  public function reset():Void {
    hasObservation = false;
    lastObservationKey = "";
    lastEventOrdinal = Int64.ofInt(0);
  }

  static function observationKey(snapshot:materia.robot.core.RobotSnapshot):String {
    var key = '${snapshot.sourceClockId}:${Int64.toStr(snapshot.sourceSequence)}:'
      + '${Int64.toStr(snapshot.sourceTimestampNs)}:${snapshot.receivedClockId}:'
      + Int64.toStr(snapshot.receivedTimestampNs);
    for (sensor in snapshot.sensors.toArray()) {
      key +=
        '|${sensor.sensorId}:${sensor.sourceClockId}:${Int64.toStr(sensor.sequence)}:'
        + '${Int64.toStr(sensor.sourceTimestampNs)}:${Int64.toStr(sensor.receivedTimestampNs)}';
    }
    for (stream in snapshot.streamSequences) {
      key +=
        '|${stream.streamId}:${stream.sourceClockId}:${Int64.toStr(stream.sequence)}';
    }
    return key;
  }
}
