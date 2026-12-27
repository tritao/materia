package robotkit.safety;

/** Tunable soft-limit reductions used by load-aware safety policy. */
class LoadSafetyConfiguration {

  public function new(public final payloadSpeedReduction:Float = 0.4,
      public final payloadAccelerationReduction:Float = 0.5,
      public final raisedForkSpeedReduction:Float = 0.5,
      public final raisedForkAccelerationReduction:Float = 0.5,
      public final unknownLoadSpeedScale:Float = 0.35,
      public final unknownLoadAccelerationScale:Float = 0.35,
      public final raisedForkThresholdMeters:Float = 0.4,
      public final reactionTimeSeconds:Float = 0.25,
      public final unknownPayloadMarginMeters:Float = 0.25) {
    for (reduction in [
      payloadSpeedReduction,
      payloadAccelerationReduction,
      raisedForkSpeedReduction,
      raisedForkAccelerationReduction
    ]) {
      if (!Math.isFinite(reduction)
        || reduction < 0.0 || reduction >= 1.0) {
        throw "Safety reductions must be finite values in [0, 1)";
      }
    }
    for (scale in [unknownLoadSpeedScale, unknownLoadAccelerationScale]) {
      if (!Math.isFinite(scale)
        || scale <= 0.0 || scale > 1.0) {
        throw "Unknown-load safety scales must be finite values in (0, 1]";
      }
    }
    if (!Math.isFinite(raisedForkThresholdMeters)
      || raisedForkThresholdMeters < 0.0 || !Math.isFinite(reactionTimeSeconds)
      || reactionTimeSeconds < 0.0 || !Math.isFinite(unknownPayloadMarginMeters) || unknownPayloadMarginMeters
      < 0.0) {
      throw "Safety thresholds, reaction time, and footprint margin must be non-negative";
    }
  }
}
