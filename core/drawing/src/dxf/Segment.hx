package materia.drawing.dxf;

import materia.spatial.Vec2;

/** An exact directed line or circular arc. Positive arc sweep is counterclockwise. */
class Segment {

  function new(public final start:Vec2, public final end:Vec2, public final center:Null<Vec2>,
      public final radius:Float, public final startAngle:Float, public final sweep:Float) {}
  public static function line(start:Vec2, end:Vec2):Segment {
    if (!start.isFinite() || !end.isFinite()) {
      throw SegmentError(NonFinitePoint, "Segment coordinates must be finite");
    }
    if (start.distanceTo(end) <= 1e-9) {
      throw SegmentError(ZeroLengthLine, "A line must have positive length");
    }
    return Segment(start, end, null, 0, 0, 0);
  }
  public static function arc(center:Vec2, radius:Float, startAngle:Float, sweep:Float):Segment {
    if (!center.isFinite()) throw SegmentError(NonFinitePoint, "Segment coordinates must be finite");
    if (!Math.isFinite(radius) || radius <= 0 || !Math.isFinite(startAngle)
      || !Math.isFinite(sweep) || Math.abs(sweep) <= 1e-12
      || Math.abs(sweep) > 2 * Math.PI) {
      throw SegmentError(InvalidArc, "An arc needs a positive radius and a finite sweep up to one turn");
    }
    return Segment(Vec2(center.x + radius * Math.cos(startAngle), center.y + radius * Math.sin(startAngle)),
      Vec2(center.x + radius * Math.cos(startAngle + sweep), center.y + radius * Math.sin(startAngle + sweep)),
      center,
      radius,
      startAngle,
      sweep);
  }
  public function isLine():Bool {
    return center == null;
  }
  public function arcCenter():Vec2 {
    final value = center;
    if (value == null) throw SegmentError(NotAnArc, "A straight segment has no circle centre");
    return value;
  }
  public function length():Float {
    return isLine() ? start.distanceTo(end) : radius * Math.abs(sweep);
  }
  /** Signed Green integral, including the circular sector rather than its chord. */
  public function area():Float {
    if (center == null) return (start.x * end.y - end.x * start.y) / 2;
    final c = arcCenter();
    return (c.x * (end.y - start.y) - c.y * (end.x - start.x) + radius * radius * sweep) / 2;
  }
  public function point(fraction:Float):Vec2 {
    if (!Math.isFinite(fraction) || fraction < 0 || fraction > 1) {
      throw SegmentError(FractionOutOfRange, "Segment fraction must lie in [0, 1]");
    }
    if (center == null) {
      return Vec2(start.x + (end.x - start.x) * fraction,
        start.y + (end.y - start.y) * fraction);
    }
    final c = arcCenter();
    final a = startAngle + sweep * fraction;
    return Vec2(c.x + radius * Math.cos(a), c.y + radius * Math.sin(a));
  }
  /** Parameter of a point already known to lie on this curve; full-circle endpoints use zero. */
  public function fractionAt(point:Vec2):Float {
    if (isLine()) {
      final dx = end.x - start.x;
      final dy = end.y - start.y;
      return ((point.x - start.x) * dx + (point.y - start.y) * dy) / (dx * dx + dy * dy);
    }
    final c = arcCenter();
    final angle = Math.atan2(point.y - c.y, point.x - c.x);
    var delta = positiveAngle(sweep > 0 ? angle - startAngle : startAngle - angle);
    if (delta > 2 * Math.PI - 1e-10) delta = 0;
    return delta / Math.abs(sweep);
  }
  /** Endpoints and cardinal extrema, sufficient for exact projected bounds of this arc. */
  public function extrema():Array<Vec2> {
    final result = [start, end];
    if (center != null) {
      final c = arcCenter();
      for (i in 0...4) {
        final angle = i * Math.PI / 2;
        final distance = sweep > 0 ? positiveAngle(angle - startAngle) : positiveAngle(startAngle - angle);
        if (distance <= Math.abs(sweep) + 1e-12) {
          result.push(Vec2(c.x + radius * Math.cos(angle),
            c.y + radius * Math.sin(angle)));
        }
      }
    }
    return result;
  }
  static function positiveAngle(angle:Float):Float {
    final a = angle % (2 * Math.PI);
    return a < 0 ? a + 2 * Math.PI : a;
  }
}
