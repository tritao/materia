/** Explicit example controller settings and assumed simulation unloading limits. */
class PressBrakeControlSettings {
  public static inline final POSITION_TOLERANCE_MM:Float = 0.05;
  public static inline final REQUEST_TIMEOUT_SECONDS:Float = 20;
  public static inline final RELEASE_TRAVEL_MM:Float = 0.5;
  public static inline final RELEASE_CLOSING_FORCE_N:Float = 5000;

  public static function reference(extraction:Bool =
    false):materia.machine.pressbrake.PressBrakeControlRecord.PressBrakeControlSettings
    return {
      positionToleranceMm: POSITION_TOLERANCE_MM,
      requestTimeoutSeconds: REQUEST_TIMEOUT_SECONDS,
      releaseTravelMm: RELEASE_TRAVEL_MM,
      releaseClosingForceN: RELEASE_CLOSING_FORCE_N,
      extraction: extraction ? {stationarySpeedMmPerSecond: 0.1, stationarySeconds: 0.02} : null
    };
}
