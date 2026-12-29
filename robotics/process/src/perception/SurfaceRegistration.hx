package materia.process.perception;

import materia.process.work.Provenance;
import materia.process.work.SourceKind;
import materia.process.work.WorkSurface;
import materia.robot.perception.PlaneFit;
import materia.robot.perception.PointCloud;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * Registers a design `WorkSurface` against an observed point cloud: fits a
 * plane (seeded RANSAC, robust to outliers), derives the minimal correction
 * transform between the design plane and the fitted plane, and — unless the
 * correction exceeds the configured limits — derives a corrected `work`
 * `WorkSurface` that carries the design surface's boundary/exclusions (their
 * in-plane shape is unaffected by an out-of-plane correction) at the
 * corrected pose, with provenance pointing back at the design element.
 */
class SurfaceRegistration {
  public static function register(design:WorkSurface,
      cloud:PointCloud,
      seed:Int,
      maxIterations:Int = 500,
      inlierThreshold:Float = 0.01,
      maxTranslationCorrection:Float = 0.05,
      maxRotationCorrection:Float = 0.0872665):SurfaceRegistrationResult {
    if (design == null) throw "Surface registration requires a design work surface";
    if (cloud == null) throw "Surface registration requires an observed point cloud";
    if (cloud.frameId != design.surfaceFrameId)
      throw 'Surface registration requires the cloud to be expressed in surface frame "${design.surfaceFrameId}", got "${cloud.frameId}"';

    final designNormal = Vec3(0.0, 0.0, 1.0);
    final estimate = PlaneFit.fitRansac(cloud.points, seed, maxIterations, inlierThreshold, designNormal);

    final normal = estimate.normal;
    final axis = designNormal.cross(normal);
    final axisLength = axis.norm();
    var cosAngle = designNormal.dot(normal);
    if (cosAngle > 1.0) cosAngle = 1.0;
    if (cosAngle < -1.0) cosAngle = -1.0;
    final angle = Math.acos(cosAngle);

    final rotation = axisLength < 1e-9 ? Quat.identity() : Quat.fromAxisAngle(axis.normalized(), angle);
    final translation = normal.scale(estimate.offset);
    final correction = Transform3.from(translation, rotation);

    final translationMagnitude = translation.norm();
    if (!(translationMagnitude <= maxTranslationCorrection) || !(angle <= maxRotationCorrection)) {
      final reason =
        'registration correction (translation ${translationMagnitude}m, rotation ${angle}rad) exceeds configured limits (${maxTranslationCorrection}m, ${maxRotationCorrection}rad)';
      return SurfaceRegistrationResult(false, correction, null, estimate, translationMagnitude, angle, reason);
    }

    final registeredSurfaceFrameId = design.surfaceFrameId + ":work";
    final registered = WorkSurface(design.id,
      design.frameId,
      design.frame_T_surface.compose(correction),
      design.boundary,
      design.exclusions,
      {
        tolerance: design.tolerance,
        materialTag: design.materialTag,
        provenance: Provenance(design.provenance.designElementId, SourceKind.Work),
        surfaceFrameId: registeredSurfaceFrameId
      });

    return SurfaceRegistrationResult(true, correction, registered, estimate, translationMagnitude, angle);
  }
}
