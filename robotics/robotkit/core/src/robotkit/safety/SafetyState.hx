package robotkit.safety;

import robotkit.mobile.Footprint;
import robotkit.mobile.MotionLimits;
import std.collections.ReadonlyArray;

/** Immutable operator-facing state and restrictions reported by safety policy. */
class SafetyState {
  /** Dynamic user-level motion cap when this state comes from a policy. */
  public final effectiveMotionLimits:Null<MotionLimits>;
  /** Conservative planar robot-and-load footprint when geometry is known. */
  public final footprint:Null<Footprint>;
  final values:Array<SafetyRestriction>;

  public function new(public final phase:SafetyPhase,
      public final speedLimitMetersPerSecond:Float,
      public final stoppingEnvelope:StoppingEnvelope,
      restrictions:Array<SafetyRestriction>,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String,
      ?effectiveMotionLimits:MotionLimits,
      ?footprint:Footprint) {
    if (phase == null
      || stoppingEnvelope == null || !Math.isFinite(speedLimitMetersPerSecond) || speedLimitMetersPerSecond < 0.0
      || sourceClockId == null || sourceClockId == "" || receivedClockId == null || receivedClockId
      == "") {
      throw "Safety state requires phase, speed limit, stopping envelope, and clock IDs";
    }
    values = restrictions?.copy() ?? [];
    for (value in values) {
      if (value == null) throw "Safety restrictions cannot be null";
    }
    this.effectiveMotionLimits = effectiveMotionLimits;
    this.footprint = footprint;
  }

  public function restrictions():ReadonlyArray<SafetyRestriction> return values;
}
