package materia.robot.localization;

/** Freshness, outlier, and recovery limits for pose fusion. */
class PoseFusionOptions {

  public function new(public final maxObservationAgeSeconds:Float = 0.5,
      public final absoluteTimeoutSeconds:Float = 1.0,
      public final maxPositionInnovationMeters:Float = 2.0,
      public final maxYawInnovationRadians:Float = Math.PI / 4.0,
      public final maxCorrectionStepMeters:Float = 0.25,
      public final maxCorrectionStepRadians:Float = 0.15,
      public final staleCovarianceGrowthPerSecond:Float = 0.05) {
    for (value in [
      maxObservationAgeSeconds,
      absoluteTimeoutSeconds,
      maxPositionInnovationMeters,
      maxYawInnovationRadians,
      maxCorrectionStepMeters,
      maxCorrectionStepRadians,
      staleCovarianceGrowthPerSecond
    ]) {
      if (!Math.isFinite(value) || value <= 0.0) throw "Pose fusion limits must be finite and positive";
    }
  }
}
