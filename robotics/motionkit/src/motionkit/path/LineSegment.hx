package motionkit.path;

import std.collections.ReadonlyArray;

/** Straight Cartesian path primitive. */
class LineSegment implements PathPrimitive {
  public function kind():PathPrimitiveKind return PathPrimitiveKind.Line;
  public final start:PathPoint;
  public final end:PathPoint;
  final segmentLength:Float;

  public function new(start:PathPoint, end:PathPoint) {
    if (start == null || end == null) throw "Line segment needs two points";
    this.start = start;
    this.end = end;
    segmentLength = start.distanceTo(end);
  }

  public function length():Float return segmentLength;

  public function pointAt(distance:Float):PathPoint {
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > segmentLength) {
      throw "Line-segment distance is outside its length";
    }
    var alpha = segmentLength <= 0.0 ? 0.0 : distance / segmentLength;
    return start.lerp(end, alpha);
  }

  /** A line is degree one: its degree-five Bernstein ordinates are exact
   * affine samples. Bound the same-distance error directly, without fitting a
   * redundant Hermite polynomial or constructing pose/derivative objects. */
  public function positionErrorBound(control:Array<Array<Float>>, from:Float, to:Float):Float {
    if (control == null || control.length != 3 || !Math.isFinite(from)
      || !Math.isFinite(to) || from < 0 || to <= from || to > segmentLength) {
      throw "Invalid line position proof";
    }
    for (row in control) {
      if (row == null || row.length != 6) throw "Line position proof needs six controls per axis";
      for (value in row) {
        if (!Math.isFinite(value)) throw "Line position proof needs finite controls";
      }
    }
    var x = control[0], y = control[1], z = control[2];
    var dx = end.x - start.x, dy = end.y - start.y, dz = end.z - start.z;
    var low = from / segmentLength, width = (to - from) / segmentLength;
    var largest = 0.0, scale = 0.0;
    for (k in 0...6) {
      var u = low + width * k / 5;
      var rx = start.x + dx * u, ry = start.y + dy * u, rz = start.z + dz * u;
      if (!Math.isFinite(rx) || !Math.isFinite(ry) || !Math.isFinite(rz)) return Math.POSITIVE_INFINITY;
      var ex = x[k] - rx, ey = y[k] - ry, ez = z[k] - rz;
      largest = Math.max(largest, ex * ex + ey * ey + ez * ez);
      scale = Math.max(scale, Math.abs(x[k]) + Math.abs(rx));
      scale = Math.max(scale, Math.abs(y[k]) + Math.abs(ry));
      scale = Math.max(scale, Math.abs(z[k]) + Math.abs(rz));
    }
    return Math.sqrt(largest) + 512 * 2.220446049250313e-16 * scale;
  }

  public function tangentAt(distance:Float):ReadonlyArray<Float> {
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > segmentLength) {
      throw "Line-segment distance is outside its length";
    }
    if (segmentLength <= 0.0) return [0.0, 0.0, 0.0];
    return [(end.x - start.x) / segmentLength, (end.y - start.y) / segmentLength, (end.z - start.z) / segmentLength];
  }

  public function curvatureAt(distance:Float):Float {
    if (!Math.isFinite(distance)
      || distance < 0.0 || distance > segmentLength) {
      throw "Line-segment distance is outside its length";
    }
    return 0.0;
  }
}
