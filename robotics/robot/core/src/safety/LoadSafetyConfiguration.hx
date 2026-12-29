package materia.robot.safety;

/** Optional tuning parameters for load-aware safety policy reductions and margins. */
typedef LoadSafetyOptions = {
  ?payloadSpeedReduction:Float,
  ?payloadAccelerationReduction:Float,
  ?raisedForkSpeedReduction:Float,
  ?raisedForkAccelerationReduction:Float,
  ?unknownLoadSpeedScale:Float,
  ?unknownLoadAccelerationScale:Float,
  ?raisedForkThresholdMeters:Float,
  ?reactionTimeSeconds:Float,
  ?unknownPayloadMarginMeters:Float
}

/** Tunable soft-limit reductions used by load-aware safety policy. */
class LoadSafetyConfiguration {
  public final payloadSpeedReduction:Float;
  public final payloadAccelerationReduction:Float;
  public final raisedForkSpeedReduction:Float;
  public final raisedForkAccelerationReduction:Float;
  public final unknownLoadSpeedScale:Float;
  public final unknownLoadAccelerationScale:Float;
  public final raisedForkThresholdMeters:Float;
  public final reactionTimeSeconds:Float;
  public final unknownPayloadMarginMeters:Float;

  public function new(?options:LoadSafetyOptions) {
    payloadSpeedReduction = options?.payloadSpeedReduction ?? 0.4;
    payloadAccelerationReduction = options?.payloadAccelerationReduction ?? 0.5;
    raisedForkSpeedReduction = options?.raisedForkSpeedReduction ?? 0.5;
    raisedForkAccelerationReduction = options?.raisedForkAccelerationReduction ?? 0.5;
    unknownLoadSpeedScale = options?.unknownLoadSpeedScale ?? 0.35;
    unknownLoadAccelerationScale = options?.unknownLoadAccelerationScale ?? 0.35;
    raisedForkThresholdMeters = options?.raisedForkThresholdMeters ?? 0.4;
    reactionTimeSeconds = options?.reactionTimeSeconds ?? 0.25;
    unknownPayloadMarginMeters = options?.unknownPayloadMarginMeters ?? 0.25;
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
