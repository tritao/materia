package materia.robot.core;

import materia.robot.spatial.Wrench3;
import materia.robot.time.ClockMapping;
import materia.robot.time.ClockMappings;
import materia.robot.time.MappedTimestamp;
import materia.spatial.Vec3;
import std.Int64;

/** Sequence and dual-clock timing attached to a force/torque observation. */
typedef ForceTorqueStamp = {
  sequence:Int64,
  sourceTimestampNs:Int64,
  sourceClockId:String,
  robotTimestampNs:Int64,
  clockErrorNs:Int64
}

/**
 * One fresh SI force/torque observation. Values are the external wrench acting
 * on the sensor, in N and N*m, expressed at the named sensor frame; source and
 * mapped robot-clock timestamps stay with the wrench.
 */
class ForceTorqueMeasurement {
  public static inline final KIND = "force_torque";
  public final forceUnit:String;
  public final torqueUnit:String;
  public final sequence:Int64;
  public final sourceTimestampNs:Int64;
  public final sourceClockId:String;
  public final robotTimestampNs:Int64;
  public final clockErrorNs:Int64;

  function new(public final sensorId:String,
      public final frameId:String,
      stamp:ForceTorqueStamp,
      public final wrench:Wrench3) {
    sequence = stamp.sequence;
    sourceTimestampNs = stamp.sourceTimestampNs;
    sourceClockId = stamp.sourceClockId;
    robotTimestampNs = stamp.robotTimestampNs;
    clockErrorNs = stamp.clockErrorNs;
    forceUnit = "N";
    torqueUnit = "N*m";
  }

  /** Parse one mounted sensor sample and prove its entire clock interval is fresh. */
  public static function fromFrame(frame:SensorFrame,
      expectedSensorId:String,
      expectedFrameId:String,
      nowNs:Int64,
      robotClockId:String,
      maximumAgeNs:Int64,
      ?mappings:ClockMappings):ForceTorqueMeasurement {
    if (frame == null || expectedSensorId == null || expectedSensorId == "" || expectedFrameId == null
      || expectedFrameId == "" || frame.sensorId != expectedSensorId || frame.frameId != expectedFrameId
      || frame.kind != KIND || frame.image != null || frame.values.length != 6 || Int64.compare(frame.sequence,
      Int64.ofInt(0)) <= 0 || Int64.compare(frame.sourceTimestampNs,
      Int64.ofInt(0)) < 0 || frame.sourceClockId == null
      || frame.sourceClockId == "" || frame.sourceClockId == "unspecified" || Int64.compare(nowNs,
      Int64.ofInt(0)) < 0 || robotClockId == null || robotClockId == "" || robotClockId == "unspecified"
      || Int64.compare(maximumAgeNs,
      Int64.ofInt(0)) <= 0) {
      throw "Force/torque sample has the wrong sensor, frame, units contract, clock or age bound";
    }

    final mapped:Null<MappedTimestamp> = frame.sourceClockId == robotClockId
      ? MappedTimestamp(frame.sourceTimestampNs,
      Int64.ofInt(0)) : mappings?.map(frame.sourceTimestampNs,
      frame.sourceClockId,
      robotClockId);
    if (mapped
      == null) {
      throw 'Force/torque sensor "${frame.sensorId}" has no valid mapping to robot clock "$robotClockId"';
    }
    final earliest = ClockMapping.checkedSubtract(mapped.valueNs, mapped.errorBoundNs);
    final latest = ClockMapping.checkedAdd(mapped.valueNs, mapped.errorBoundNs);
    final age = earliest == null ? null : ClockMapping.checkedSubtract(nowNs, earliest);
    if (earliest == null || latest == null || age == null || Int64.compare(latest, nowNs) > 0 || Int64.compare(age,
      maximumAgeNs) > 0) {
      throw 'Force/torque sensor "${frame.sensorId}" is stale or future-dated outside its clock uncertainty';
    }

    final values = [for (index in 0...6) frame.values.get(index)];
    for (value in values) {
      if (!Math.isFinite(value))
        throw 'Force/torque sensor "${frame.sensorId}" contains a non-finite SI value';
    }
    return ForceTorqueMeasurement(frame.sensorId,
      frame.frameId,
      {
        sequence: frame.sequence,
        sourceTimestampNs: frame.sourceTimestampNs,
        sourceClockId: frame.sourceClockId,
        robotTimestampNs: mapped.valueNs,
        clockErrorNs: mapped.errorBoundNs
      },
      Wrench3(Vec3(values[0], values[1], values[2]), Vec3(values[3], values[4], values[5])));
  }
}
