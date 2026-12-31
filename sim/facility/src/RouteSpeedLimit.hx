package materia.facility;

/** Maximum travel speed allowed over one arc-length interval of a `FloorPath`. */
class RouteSpeedLimit {

  public function new(public final startDistanceMeters:Float, public final endDistanceMeters:Float,
      public final maximumSpeedMetersPerSecond:Float) {
    if (!Math.isFinite(startDistanceMeters)
      || startDistanceMeters < 0.0 || !Math.isFinite(endDistanceMeters) || endDistanceMeters <= startDistanceMeters
      || !Math.isFinite(maximumSpeedMetersPerSecond) || maximumSpeedMetersPerSecond
      <= 0.0) {
      throw "Route speed limit requires a non-empty interval and positive finite speed";
    }
  }
}
