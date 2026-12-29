package materia.process.screwdriving;

import materia.robot.core.RobotSnapshot;
import materia.robot.tool.ScrewdriverContract;
import std.Int64;

/** Reads fresh frames from one declared tool, with the same timeout for driving and recovery. */
class ScrewdriverFrames {
  public static inline final MAXIMUM_SILENCE:Float = 2.0;
  var silent = 0.0;
  var lastSequence:Null<Int64> = null;
  public function new(final sensor:String) {
    if (sensor == null || sensor == "") throw "Screwdriver feedback needs a named sensor";
  }
  public function reset():Void {
    silent = 0;
    lastSequence = null;
  }
  public function read(snapshot:RobotSnapshot, durationSeconds:Float):Null<ScrewdriverReading> {
    if (!Math.isFinite(durationSeconds) || durationSeconds <= 0) throw "Screwdriver feedback needs positive time";
    var reading:Null<ScrewdriverReading> = null;
    var matches = 0;
    for (index in 0...snapshot.sensors.length) {
      final frame = snapshot.sensors.get(index);
      if (frame.sensorId == sensor) {
        if (++matches > 1) throw 'Screwdriver sensor "$sensor" has duplicate frames';
        if (frame.kind != ScrewdriverContract.SENSOR_KIND) throw 'Sensor "$sensor" is not a screwdriver';
        final previous = lastSequence;
        if (previous != null && Int64.compare(frame.sequence,
          previous) < 0) {
          throw 'Screwdriver sensor "$sensor" sequence regressed';
        }
        if (previous == null || Int64.compare(frame.sequence, previous) > 0) {
          reading = ScrewdriverSensor.reading(frame.values.toArray());
          lastSequence = frame.sequence;
        }
      }
    }
    if (reading == null) {
      silent += durationSeconds;
      if (silent > MAXIMUM_SILENCE) throw 'Screwdriver sensor "$sensor" has not reported a fresh frame';
    } else {
      silent = 0;
    }
    return reading;
  }
}
