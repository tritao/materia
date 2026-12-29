package materia.cam;

import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.casting.CastingProfiles;
import materia.spatial.Vec3;

typedef CamCastingContourOptions = {
  ?mirrorX:Bool,
  ?minX:Float,
  ?minY:Float,
  ?widthMm:Float,
  ?margin:Float,
  ?z:Float,
  ?context:String
}

/** Neutral finished line/arc profiles -> CAM contours, without compensation.
 * Profile coordinates and XY normalization are mm; tolerance, margin and Z are m.
 * The same conversion accepts panel operations and filled tooling sections.
 */
class CamCastingContours {
  public static function fromProfile(profile:Array<CastingSegment>,
      tolerance:Float,
      ?options:CamCastingContourOptions):CamContour {
    final mirrorX = options?.mirrorX ?? false;
    final minX = options?.minX ?? 0.0;
    final minY = options?.minY ?? 0.0;
    final widthMm = options?.widthMm ?? 0.0;
    final margin = options?.margin ?? 0.0;
    final z = options?.z ?? 0.0;
    final context = options?.context ?? "Casting CAM";
    if (!Math.isFinite(tolerance) || tolerance <= 0) throw context + " needs positive chord tolerance";
    if (!Math.isFinite(z)) throw context + " needs a finite work plane";
    try CastingProfileGeometry.validate(profile) catch (error:Exception) throw context + ": " + '$error';
    final points:Array<Vec3> = [];
    final exact:Array<materia.drawing.dxf.Segment> = [];
    function map(p:materia.casting.CastingPrism.CastingPoint2):materia.spatial.Vec2 {
      final x = p.x - minX;
      return materia.spatial.Vec2((mirrorX ? widthMm - x : x) * 0.001 + margin, (p.y - minY) * 0.001 + margin);
    }
    for (s in profile) {
      final a = map(s.start);
      final b = map(s.end);
      final centerPt = s.center;
      if (centerPt == null) {
        exact.push(materia.drawing.dxf.Segment.line(a, b));
      }
      else {
        final center = map(centerPt);
        exact.push(materia.drawing.dxf.Segment.arc(center,
          CastingProfiles.distance(centerPt, s.start) * 0.001,
          Math.atan2(a.y - center.y, a.x - center.x),
          s.sweep * (mirrorX ? -1 : 1)));
      }
      var count = 1;
      if (centerPt != null) {
        final radius = CastingProfiles.distance(centerPt, s.start) * 0.001;
        final angle = 2 * Math.acos(Math.max(-1, Math.min(1, 1 - tolerance / radius)));
        if (angle <= 0) throw context + " chord tolerance is below numeric resolution";
        count = Math.ceil(Math.abs(s.sweep) / Math.min(Math.PI / 2, angle));
      }
      if (count > 10000 || points.length + count > 50000) throw context + " contour exceeds sampling limit";
      for (i in 0...count) {
        final p = map(CastingProfiles.point(s, i / count));
        points.push(Vec3(p.x, p.y, z));
      }
    }
    final result = CamContour(points) {exactBoundary = exact, chordTolerance = tolerance};
    return result;
  }
}
