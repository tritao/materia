package motionkit.robot;

/** Authored contact-search and acceptance parameters in SI units. */
class ContactSeatParameters {
  public final searchDistance:Float;
  public final searchSpeed:Float;
  public final minimumSupportForceN:Float;
  public final positionTolerance:Float;
  public final angleTolerance:Float;
  public final maxObservationAgeSeconds:Float;
  public function new(searchDistance:Float, searchSpeed:Float, minimumSupportForceN:Float,
      positionTolerance:Float, angleTolerance:Float, maxObservationAgeSeconds:Float) {
    for (value in [searchDistance, searchSpeed, minimumSupportForceN, positionTolerance, angleTolerance, maxObservationAgeSeconds])
      if (!Math.isFinite(value) || value <= 0) throw "Contact seating parameters must be finite and positive";
    this.searchDistance = searchDistance; this.searchSpeed = searchSpeed;
    this.minimumSupportForceN = minimumSupportForceN; this.positionTolerance = positionTolerance;
    this.angleTolerance = angleTolerance; this.maxObservationAgeSeconds = maxObservationAgeSeconds;
  }
}
