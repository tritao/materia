package materia.robot.tool;

import materia.spatial.Vec3;

/** Force balance for one sealed cup over sampled workpiece motion. The model
 * treats normal suction and tangential friction separately; it does not model
 * leaks, cup deformation or load sharing among several cups. */
class SuctionCapacityChecker {
  public static inline final GRAVITY:Float = 9.80665;

  public static function checkPath(workpiece:WorkpieceLoad,
      grip:SuctionGrip, samples:Array<SuctionMotionSample>):SuctionCapacityResult {
    if (workpiece == null || grip == null
      || samples == null || samples.length == 0) {
      throw "Suction check requires a workpiece, grip and motion samples";
    }
    final capacity = grip.normalCapacityN();
    final allowedNormal = capacity / grip.safetyFactor;
    var worstNormal = Math.POSITIVE_INFINITY;
    var worstShear = Math.POSITIVE_INFINITY;
    var worstMoment:Null<Float> = grip.ratedMomentNm == null ? null : Math.POSITIVE_INFINITY;
    final workpieceAtFlange = workpiece.atFlange();
    final gravity = Vec3(0, 0, -GRAVITY);
    for (index in 0...samples.length) {
      final sample = samples[index];
      if (sample == null) throw "Suction motion sample cannot be null";
      final cupPose = sample.baseTFlange.compose(grip.flangeTCup);
      final normal = cupPose.transformVectorVec(Vec3(0, 0, 1));
      final requiredForce = sample.baseAccelerationAtWorkpieceCom.sub(gravity).scale(workpieceAtFlange.massKg);
      final axial = requiredForce.dot(normal);
      final tension = Math.max(0.0, -axial);
      final shear = requiredForce.sub(normal.scale(axial)).norm();
      final normalMargin = allowedNormal - tension;
      final shearMargin = grip.frictionCoefficient * Math.max(0.0, normalMargin) - shear;
      worstNormal = Math.min(worstNormal, normalMargin);
      worstShear = Math.min(worstShear, shearMargin);
      final cupToCom = sample.baseTFlange.transformPointVec(workpieceAtFlange.centerOfMass).sub(cupPose.translation());
      final moment = cupToCom.cross(requiredForce).norm();
      final momentRating = grip.ratedMomentNm;
      final previousWorst = worstMoment;
      if (momentRating != null && previousWorst != null) {
        worstMoment = Math.min(previousWorst, momentRating / grip.safetyFactor - moment);
      }
      var reason:Null<String> = null;
      if (normalMargin < -1e-9) reason = "Normal suction force is insufficient";
      else if (shearMargin < -1e-9) reason = "Tangential friction force is insufficient";
      else if (grip.ratedMomentNm == null
        && moment > 1e-9) {
        reason = "Cup overturning moment is unverified without a rating";
      }
      else if (worstMoment != null && worstMoment < -1e-9) reason = "Cup overturning moment exceeds its rating";
      if (reason != null) {
        return SuctionCapacityResult(false,
          index,
          reason,
          capacity,
          worstNormal,
          worstShear,
          worstMoment);
      }
    }
    return SuctionCapacityResult(true, -1, null, capacity, worstNormal, worstShear, worstMoment);
  }
}
