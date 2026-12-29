package materia.robot.safety;

import materia.robot.mobile.Footprint;
import materia.robot.mobile.MotionLimits;
import std.collections.ReadonlyArray;

/** Source and receipt timestamps and clocks for a safety state sample. */
typedef SafetyStamp = {
  sourceTimestampNs:Int64,
  receivedTimestampNs:Int64,
  sourceClockId:String,
  receivedClockId:String
}

/** Immutable operator-facing state and restrictions reported by safety policy. */
class SafetyState {
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  /** Dynamic user-level motion cap when this state comes from a policy. */
  public final effectiveMotionLimits:Null<MotionLimits>;
  /** Conservative planar robot-and-load footprint when geometry is known. */
  public final footprint:Null<Footprint>;
  final values:Array<SafetyRestriction>;

  public function new(public final phase:SafetyPhase,
      public final speedLimitMetersPerSecond:Float,
      public final stoppingEnvelope:StoppingEnvelope,
      restrictions:Array<SafetyRestriction>,
      stamp:SafetyStamp,
      ?effectiveMotionLimits:MotionLimits,
      ?footprint:Footprint) {
    final sourceClockId = stamp.sourceClockId;
    final receivedClockId = stamp.receivedClockId;
    if (phase == null
      || stoppingEnvelope == null || !Math.isFinite(speedLimitMetersPerSecond) || speedLimitMetersPerSecond < 0.0
      || sourceClockId == null || sourceClockId == "" || receivedClockId == null || receivedClockId
      == "") {
      throw "Safety state requires phase, speed limit, stopping envelope, and clock IDs";
    }
    sourceTimestampNs = stamp.sourceTimestampNs;
    receivedTimestampNs = stamp.receivedTimestampNs;
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
    values = restrictions?.copy() ?? [];
    for (value in values) {
      if (value == null) throw "Safety restrictions cannot be null";
    }
    this.effectiveMotionLimits = effectiveMotionLimits;
    this.footprint = footprint;
  }

  public function restrictions():ReadonlyArray<SafetyRestriction> return values;
}
