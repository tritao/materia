package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Analytic distance and support queries for exact line/arc design checks. */
class SegmentDistance {
  static function onArc(arc:Segment, point:Vec2):Bool {
    return arc.fractionAt(point) <= 1 + 1e-10;
  }
  public static function point(curve:Segment, point:Vec2):Float {
    if (curve.isLine()) {
      final fraction = curve.fractionAt(point);
      return point.distanceTo(curve.point(Math.max(0, Math.min(1, fraction))));
    }
    var result = Math.min(point.distanceTo(curve.start), point.distanceTo(curve.end));
    final center = curve.arcCenter();
    final length = center.distanceTo(point);
    if (length > 1e-12) {
      final radial = Vec2(center.x + (point.x - center.x) * curve.radius / length,
        center.y + (point.y - center.y) * curve.radius / length);
      if (onArc(curve, radial)) result = Math.min(result, point.distanceTo(radial));
    }
    return result;
  }
  public static function toLine(curve:Segment, line:Segment):Float {
    if (!line.isLine()) {
      throw SheetDiagnosis("sheet.expected-fold-line",
        "Distance target must be a straight fold line");
    }
    if (OutlineGeometry.intersections(curve, line).length > 0) return 0;
    var result = Math.min(Math.min(point(curve, line.start), point(curve, line.end)),
      Math.min(point(line, curve.start), point(line, curve.end)));
    if (!curve.isLine()) {
      final center = curve.arcCenter();
      final nx = -(line.end.y - line.start.y) / line.length();
      final ny = (line.end.x - line.start.x) / line.length();
      for (sign in [-1.0, 1.0]) {
        final radial = Vec2(center.x + sign * nx * curve.radius, center.y + sign * ny * curve.radius);
        if (onArc(curve, radial)) result = Math.min(result, point(line, radial));
      }
    }
    return result;
  }
  public static function support(curve:Segment, direction:Vec2):Float {
    var result = Math.max(curve.start.x * direction.x + curve.start.y * direction.y,
      curve.end.x * direction.x + curve.end.y * direction.y);
    final length = Math.sqrt(direction.x * direction.x + direction.y * direction.y);
    if (length <= 1e-12) throw SheetDiagnosis("sheet.invalid-direction", "Support direction must be nonzero");
    if (!curve.isLine()) {
      final center = curve.arcCenter();
      final radial = Vec2(center.x + curve.radius * direction.x / length,
        center.y + curve.radius * direction.y / length);
      if (onArc(curve, radial)) result = Math.max(result, radial.x * direction.x + radial.y * direction.y);
    }
    return result;
  }
}
