package materia.cad.sheetmetal;

import materia.drawing.dxf.Segment;

import materia.cad.modeling.Vector;
import materia.material.sheetmetal.SheetDiagnosis;

/** Certified coordinate enclosures of exact mapped boundary curves, within 1e-8 mm. */
class BendMaterialBounds {
  public static function include(result:SheetBounds, zone:BendZone, regions:Array<WallOutline>):Void {
    final lower = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final upper = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (region in regions) {
      for (segment in region.loops()[0]) {
        for (depth in [0.0,
          zone.thickness]) {
          for (axis in 0...3) {
            final extrema = BendCurveBounds(zone, segment, depth, axis);
            lower[axis] = Math.min(lower[axis], extrema.lower());
            upper[axis] = Math.max(upper[axis], extrema.upper());
          }
        }
      }
    }
    result.include(Vector(lower[0], lower[1], lower[2]));
    result.include(Vector(upper[0], upper[1], upper[2]));
  }
}

/** Linear interpolation error is bounded by max |f''| * interval² / 8; no profile tessellation. */
private class BendCurveBounds {
  static inline final EPS:Float = 1e-8;
  final curvature:Float;
  var minimum:Float;
  var maximum:Float;
  public function new(final zone:BendZone, final segment:Segment, final depth:Float, final axis:Int) {
    final x = Math.abs(axisComponent(axis, zone.frame.plane.xDirection));
    final y = Math.abs(axisComponent(axis, zone.frame.plane.yDirection));
    final z = Math.abs(axisComponent(axis, zone.frame.plane.normal));
    final dx = segment.isLine() ? Math.abs(segment.end.x - segment.start.x) : segment.radius * Math.abs(segment.sweep);
    final second = segment.isLine() ? 0.0 : segment.radius * segment.sweep * segment.sweep;
    if (zone.angle == 0) {
      curvature = (x + y) * second;
    }
    else {
      final radius = zone.curvedInnerRadius() + (zone.angle > 0 ? depth : zone.thickness - depth);
      final frequency = Math.abs(zone.angle) / zone.allowance;
      curvature = radius * (x + z) * (frequency * frequency * dx * dx + frequency * second) + y * second;
    }
    minimum = 0.0;
    maximum = 0.0;
    final first = value(0);
    final last = value(1);
    minimum = Math.min(first, last);
    maximum = Math.max(first, last);
    visit(0, 1, first, last, 0);
  }
  static function axisComponent(axis:Int, vector:Vector):Float {
    return if (axis == 0) vector.x else if (axis == 1) vector.y else vector.z;
  }
  function component(vector:Vector):Float {
    return axisComponent(axis, vector);
  }
  function value(fraction:Float):Float {
    final point = segment.point(fraction);
    if (point.x < -1e-8
      || point.x > zone.allowance + 1e-8 || point.y < -1e-8
      || point.y > zone.width + 1e-8) {
      throw SheetDiagnosis("sheet.bend-material-domain",
        "Developed bend boundary lies outside its nominal strip",
        ["bend:" + zone.id]);
    }
    return component(zone.point(Math.max(0, Math.min(1, point.x / zone.allowance)),
      Math.max(0, Math.min(zone.width, point.y)),
      depth));
  }
  function visit(first:Float, last:Float, a:Float, b:Float, level:Int):Void {
    final midpoint = (first + last) / 2;
    final center = value(midpoint);
    minimum = Math.min(minimum, center);
    maximum = Math.max(maximum, center);
    final error = curvature * (last - first) * (last - first) / 8;
    if (Math.min(a, b) - error >= minimum - EPS && Math.max(a, b) + error <= maximum + EPS) return;
    if (level >= 50) {
      throw SheetDiagnosis("sheet.bend-bounds-precision",
        "Could not bound the mapped bend curve at requested precision",
        ["bend:" + zone.id]);
    }
    visit(first, midpoint, a, center, level + 1);
    visit(midpoint, last, center, b, level + 1);
  }
  public function lower():Float {
    return minimum - EPS;
  }
  public function upper():Float {
    return maximum + EPS;
  }
}
