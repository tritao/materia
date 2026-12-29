package materia.robot.recording;

import materia.robot.core.RobotId;

import std.Int64;
/** Optional source timing, clock, recording timestamp, and schema version metadata for a recording entry. */
typedef RobotRecordingEntryMeta = {
  ?sourceSequence:Int64,
  ?sourceTimestampNs:Int64,
  ?sourceClockId:String,
  ?recordingTimestampNs:Int64,
  ?schemaVersion:Int
}

/** Versioned payload envelope with a recording-wide deterministic ordinal. */
class RobotRecordingEntry {
  public static inline final VERSION:Int = 9;
  public final sourceSequence:Int64;
  public final sourceTimestampNs:Int64;
  public final sourceClockId:String;
  public final recordingTimestampNs:Int64;
  /** Payload schema used when this entry was loaded, or the current schema for new entries. */
  public final schemaVersion:Int;

  public function new(public final ordinal:Int64,
      public final robotId:RobotId,
      public final event:RobotRecordingEvent,
      ?meta:RobotRecordingEntryMeta) {
    this.sourceSequence = meta?.sourceSequence ?? Int64.ofInt(0);
    this.sourceTimestampNs = meta?.sourceTimestampNs ?? Int64.ofInt(0);
    this.sourceClockId = meta?.sourceClockId ?? "unspecified";
    this.recordingTimestampNs = meta?.recordingTimestampNs ?? Int64.fromFloat(std.time.Clock.unixTime() * 1000000000.0);
    this.schemaVersion = meta?.schemaVersion ?? VERSION;
  }
}
