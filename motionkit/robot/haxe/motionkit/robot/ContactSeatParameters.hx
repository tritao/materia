package motionkit.robot;

/** Authored contact-search and acceptance parameters in SI units. */
class ContactSeatParameters {
  public final searchDistance:Float;
  public final searchSpeed:Float;
  public final minimumSupportForceN:Float;
  public final positionTolerance:Float;
  public final angleTolerance:Float;
  public final maxObservationAgeSeconds:Float;
  public final recovery:Null<SeatingRecoveryPolicy>;
  public final overtravel:Float;
  public final regulation:Null<SeatingForcePolicy>;
  /** Twice the full slow-search duration, plus two seconds for a measured stop. */
  public final contactWindowSeconds:Float;
  public function new(searchDistance:Float, searchSpeed:Float, minimumSupportForceN:Float,
      positionTolerance:Float, angleTolerance:Float, maxObservationAgeSeconds:Float, ?recovery:SeatingRecoveryPolicy, overtravel:Float = 0.0,
      ?regulation:SeatingForcePolicy) {
    for (value in [searchDistance, searchSpeed, minimumSupportForceN, positionTolerance, angleTolerance, maxObservationAgeSeconds])
      if (!Math.isFinite(value) || value <= 0) throw "Contact seating parameters must be finite and positive";
    this.searchDistance = searchDistance; this.searchSpeed = searchSpeed;
    this.minimumSupportForceN = minimumSupportForceN; this.positionTolerance = positionTolerance;
    this.angleTolerance = angleTolerance; this.maxObservationAgeSeconds = maxObservationAgeSeconds;
    if (recovery != null && recovery.clearance <= searchDistance) throw "Recovery clearance must exceed the final search distance";
    this.recovery = recovery;
    if (!Math.isFinite(overtravel) || overtravel < 0 || overtravel >= searchDistance)
      throw "Seating overtravel must be finite, nonnegative and smaller than the search distance";
    this.overtravel = overtravel;
    contactWindowSeconds = 2*(searchDistance+overtravel)/searchSpeed+2;
    if (!Math.isFinite(contactWindowSeconds)) throw "Contact seating needs a finite contact-acquisition window";
    if (regulation != null && (regulation.maxSpeedMps > searchSpeed ||
        regulation.targetForceN-regulation.toleranceN < minimumSupportForceN || regulation.timeoutSeconds >= contactWindowSeconds))
      throw "Seating force regulation must preserve search speed, minimum support and contact-acquisition bounds";
    this.regulation = regulation;
  }
}
