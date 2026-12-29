package materia.robot.manipulation;

typedef FasteningConfig = {
  pitchM:Float,
  advanceM:Float,
  depthToleranceM:Float,
  leadToleranceM:Float,
  driveSpeedRadps:Float,
  targetTorqueNm:Float,
  torqueToleranceNm:Float,
  maximumTorqueNm:Float,
  maximumRundownTorqueNm:Float,
  minimumClampN:Float,
  maximumClampN:Float,
  stableSeconds:Float,
  timeoutSeconds:Float,
  maximumSampleAgeSeconds:Float,
  restAngularSpeedRadps:Float,
  restAxialSpeedMps:Float,
  reverseToleranceRad:Float
};

/**
 * Immutable process limits. These must be authored for the actual fastener/joint;
 * neither nominal screw diameter nor a simulated trace establishes a torque spec.
 */
class FasteningPolicy {
  public final pitchM:Float;
  public final advanceM:Float;
  public final depthToleranceM:Float;
  public final leadToleranceM:Float;
  public final driveSpeedRadps:Float;
  public final targetTorqueNm:Float;
  public final torqueToleranceNm:Float;
  public final maximumTorqueNm:Float;
  public final maximumRundownTorqueNm:Float;
  public final minimumClampN:Float;
  public final maximumClampN:Float;
  public final stableSeconds:Float;
  public final timeoutSeconds:Float;
  public final maximumSampleAgeSeconds:Float;
  public final restAngularSpeedRadps:Float;
  public final restAxialSpeedMps:Float;
  public final reverseToleranceRad:Float;

  public function new(c:FasteningConfig) {
    if (c == null) throw "Fastening needs an authored policy";
    for (v in [
      c.pitchM,
      c.advanceM,
      c.depthToleranceM,
      c.leadToleranceM,
      c.driveSpeedRadps,
      c.targetTorqueNm,
      c.torqueToleranceNm,
      c.maximumTorqueNm,
      c.maximumRundownTorqueNm,
      c.minimumClampN,
      c.maximumClampN,
      c.stableSeconds,
      c.timeoutSeconds,
      c.maximumSampleAgeSeconds,
      c.restAngularSpeedRadps,
      c.restAxialSpeedMps,
      c.reverseToleranceRad
    ]) {
      if (!Math.isFinite(v) || v <= 0) throw "Fastening limits must be finite and positive";
    }
    if (c.minimumClampN >= c.maximumClampN || c.depthToleranceM >= c.advanceM || c.leadToleranceM >= c.advanceM
      || c.maximumRundownTorqueNm >= c.targetTorqueNm - c.torqueToleranceNm
      || c.targetTorqueNm + c.torqueToleranceNm >= c.maximumTorqueNm || 2 * c.stableSeconds >= c.timeoutSeconds
      || c.maximumSampleAgeSeconds >= c.stableSeconds || c.restAngularSpeedRadps >= c.driveSpeedRadps) {
      throw "Fastening needs distinct rundown, tightening, overload, depth and settling limits";
    }
    pitchM = c.pitchM;
    advanceM = c.advanceM;
    depthToleranceM = c.depthToleranceM;
    leadToleranceM = c.leadToleranceM;
    driveSpeedRadps = c.driveSpeedRadps;
    targetTorqueNm = c.targetTorqueNm;
    torqueToleranceNm = c.torqueToleranceNm;
    maximumTorqueNm = c.maximumTorqueNm;
    maximumRundownTorqueNm = c.maximumRundownTorqueNm;
    minimumClampN = c.minimumClampN;
    maximumClampN = c.maximumClampN;
    stableSeconds = c.stableSeconds;
    timeoutSeconds = c.timeoutSeconds;
    maximumSampleAgeSeconds = c.maximumSampleAgeSeconds;
    restAngularSpeedRadps = c.restAngularSpeedRadps;
    restAxialSpeedMps = c.restAxialSpeedMps;
    reverseToleranceRad = c.reverseToleranceRad;
  }

  /**
   * Resolve remaining travel from a separately qualified measured start.
   * Constructor validation is retained; every other authored limit is copied.
   */
  public function withAdvanceM(value:Float):FasteningPolicy {
    final copy = configuration();
    return FasteningPolicy({
      pitchM: copy.pitchM,
      advanceM: value,
      depthToleranceM: copy.depthToleranceM,
      leadToleranceM: copy.leadToleranceM,
      driveSpeedRadps: copy.driveSpeedRadps,
      targetTorqueNm: copy.targetTorqueNm,
      torqueToleranceNm: copy.torqueToleranceNm,
      maximumTorqueNm: copy.maximumTorqueNm,
      maximumRundownTorqueNm: copy.maximumRundownTorqueNm,
      minimumClampN: copy.minimumClampN,
      maximumClampN: copy.maximumClampN,
      stableSeconds: copy.stableSeconds,
      timeoutSeconds: copy.timeoutSeconds,
      maximumSampleAgeSeconds: copy.maximumSampleAgeSeconds,
      restAngularSpeedRadps: copy.restAngularSpeedRadps,
      restAxialSpeedMps: copy.restAxialSpeedMps,
      reverseToleranceRad: copy.reverseToleranceRad
    });
  }

  /** Detached authored values for recipe binding and persisted qualification. */
  public function configuration():FasteningConfig return {
    pitchM: pitchM,
    advanceM: advanceM,
    depthToleranceM: depthToleranceM,
    leadToleranceM: leadToleranceM,
    driveSpeedRadps: driveSpeedRadps,
    targetTorqueNm: targetTorqueNm,
    torqueToleranceNm: torqueToleranceNm,
    maximumTorqueNm: maximumTorqueNm,
    maximumRundownTorqueNm: maximumRundownTorqueNm,
    minimumClampN: minimumClampN,
    maximumClampN: maximumClampN,
    stableSeconds: stableSeconds,
    timeoutSeconds: timeoutSeconds,
    maximumSampleAgeSeconds: maximumSampleAgeSeconds,
    restAngularSpeedRadps: restAngularSpeedRadps,
    restAxialSpeedMps: restAxialSpeedMps,
    reverseToleranceRad: reverseToleranceRad
  };
}
