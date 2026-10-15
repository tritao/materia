package robotkit.skill;

/** Authored process limits, independent of the robot or measurement backend. SI units. */
class ContactLoadLimits {
  /** Sum of contact-force magnitudes against any one counterpart body; opposing contacts cannot cancel. */
  public final maxPairLoadN:Float;
  public final maxNetForceN:Float;
  public final maxTorqueNm:Float;
  public final maxObservationAgeSeconds:Float;
  public function new(maxPairLoadN:Float, maxNetForceN:Float, maxTorqueNm:Float, maxObservationAgeSeconds:Float) {
    for (value in [maxPairLoadN, maxNetForceN, maxTorqueNm, maxObservationAgeSeconds])
      if (!Math.isFinite(value) || value <= 0) throw "Contact limits must be finite and positive";
    this.maxPairLoadN = maxPairLoadN; this.maxNetForceN = maxNetForceN;
    this.maxTorqueNm = maxTorqueNm; this.maxObservationAgeSeconds = maxObservationAgeSeconds;
  }
}
