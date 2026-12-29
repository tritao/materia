package materia.robot.safety;

/** Conservative one-dimensional stopping distance from speed, latency, and deceleration. */
class StoppingEnvelope {
  public final distanceMeters:Float;

  public function new(public final speedMetersPerSecond:Float, public final reactionTimeSeconds:Float,
      public final decelerationMetersPerSecondSquared:Float) {
    if (!Math.isFinite(speedMetersPerSecond) || speedMetersPerSecond < 0.0 || !Math.isFinite(reactionTimeSeconds)
      || reactionTimeSeconds < 0.0 || !Math.isFinite(decelerationMetersPerSecondSquared)
      || decelerationMetersPerSecondSquared <= 0.0) {
      throw "Stopping envelope inputs are invalid";
    }
    distanceMeters = speedMetersPerSecond
      * reactionTimeSeconds + speedMetersPerSecond * speedMetersPerSecond / (2.0 * decelerationMetersPerSecondSquared);
  }
}
