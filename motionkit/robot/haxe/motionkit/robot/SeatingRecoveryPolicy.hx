package motionkit.robot;

/** Finite reapproach budget and total tool-goal envelope, in metres and radians. */
class SeatingRecoveryPolicy {
  public final maxAttempts:Int;
  public final clearance:Float;
  public final maxTranslation:Float;
  public final maxAngle:Float;
  public final maxAngularSpeed:Float;
  public function new(maxAttempts:Int, clearance:Float, maxTranslation:Float, maxAngle:Float, maxAngularSpeed:Float) {
    if (maxAttempts < 1 || maxAttempts > 5) throw "Seating recovery needs between one and five attempts";
    for (value in [clearance, maxTranslation, maxAngle, maxAngularSpeed])
      if (!Math.isFinite(value) || value <= 0) throw "Seating recovery bounds must be finite and positive";
    if (maxAngle > Math.PI) throw "Seating recovery angle cannot exceed pi";
    this.maxAttempts = maxAttempts; this.clearance = clearance;
    this.maxTranslation = maxTranslation; this.maxAngle = maxAngle;
    this.maxAngularSpeed = maxAngularSpeed;
  }
}
