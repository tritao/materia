package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;

/** Planar distances for validating compensated polylines against exact
    nominal lines/arcs. Units are metres. Intersection includes endpoints
    and collinear overlap, unlike a proper-crossing-only polygon test. */
class FoamBoundaryDistance {
  public static function pointLine(p:Vec3, a:Vec3, b:Vec3):Float {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final squared = dx * dx + dy * dy;
    final t = squared > 0 ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / squared)) : 0;
    return Math.sqrt(Math.pow(p.x - a.x - t * dx, 2) + Math.pow(p.y - a.y - t * dy, 2));
  }

  public static function lines(a:Vec3, b:Vec3, c:Vec3, d:Vec3):Float {
    final hit = intersection(a, b, c, d);
    if (hit != null) return 0;
    return Math.min(Math.min(pointLine(a, c, d), pointLine(b, c, d)),
      Math.min(pointLine(c, a, b), pointLine(d, a, b)));
  }

  public static function intersection(a:Vec3, b:Vec3, c:Vec3, d:Vec3):Null<{point:Vec3, t:Float, u:Float}> {
    final x = b.x - a.x;
    final y = b.y - a.y;
    final vx = d.x - c.x;
    final vy = d.y - c.y;
    final denominator = x * vy - y * vx;
    // Parallel/collinear cases are covered by endpoint distances in lines().
    if (denominator == 0) return null;
    final t = ((c.x - a.x) * vy - (c.y - a.y) * vx) / denominator;
    final u = ((c.x - a.x) * y - (c.y - a.y) * x) / denominator;
    if (t < 0 || t > 1 || u < 0 || u > 1) return null;
    return {point: Vec3(a.x + t * x, a.y + t * y, a.z), t: t, u: u};
  }

  static function onArc(angle:Float, start:Float, sweep:Float):Bool {
    var distance = (angle - start) * (sweep > 0 ? 1 : -1);
    final turn = 2 * Math.PI;
    distance -= turn * Math.floor(distance / turn);
    return distance <= Math.abs(sweep) + 1e-12 || turn - distance <= 1e-12;
  }

  static function pointArc(p:Vec3, c:Vec3, r:Float, start:Float, sweep:Float):Float {
    final angle = Math.atan2(p.y - c.y, p.x - c.x);
    final radial = Math.sqrt(Math.pow(p.x - c.x, 2) + Math.pow(p.y - c.y, 2));
    if (onArc(angle, start, sweep)) return Math.abs(radial - r);
    final a = Vec3(c.x + r * Math.cos(start), c.y + r * Math.sin(start), c.z);
    final b = Vec3(c.x + r * Math.cos(start + sweep), c.y + r * Math.sin(start + sweep), c.z);
    return Math.min(p.distanceTo(a), p.distanceTo(b));
  }

  public static function segment(a:Vec3, b:Vec3, curve:PathGeometry):Float return switch curve {
    case Line(c, d): lines(a, b, c, d);
    case Arc(c, r, start, sweep):
      var result = Math.min(pointArc(a, c, r, start, sweep), pointArc(b, c, r, start, sweep));
      final first = Vec3(c.x + r * Math.cos(start), c.y + r * Math.sin(start), c.z);
      final last = Vec3(c.x + r * Math.cos(start + sweep), c.y + r * Math.sin(start + sweep), c.z);
      result = Math.min(result, Math.min(pointLine(first, a, b), pointLine(last, a, b)));
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final squared = dx * dx + dy * dy;
      if (squared > 0) {
        final along = ((c.x - a.x) * dx + (c.y - a.y) * dy) / squared;
        final px = a.x + along * dx;
        final py = a.y + along * dy;
        final perpendicular = (c.x - px) * (c.x - px) + (c.y - py) * (c.y - py);
        final discriminant = r * r - perpendicular;
        if (discriminant >= 0) {
          final offset = Math.sqrt(discriminant / squared);
          for (t in [along - offset, along + offset]) {
            if (t >= 0 && t <= 1 && onArc(Math.atan2(a.y + t * dy - c.y, a.x + t * dx - c.x), start, sweep)) result = 0;
          }
        }
        final length = Math.sqrt(squared);
        for (sign in [-1, 1]) {
          final point = Vec3(c.x + sign * r * dy / length, c.y - sign * r * dx / length, c.z);
          final t = ((point.x - a.x) * dx + (point.y - a.y) * dy) / squared;
          if (t >= 0 && t <= 1 && onArc(Math.atan2(point.y - c.y, point.x - c.x), start, sweep)) {
            result = Math.min(result, pointLine(point, a, b));
          }
        }
      }
      result;
    case _: throw "Foam boundary distance needs planar lines and arcs";
  };

  /** Exact-curve horizontal ray parity; half-open crossings avoid counting
      a shared vertex twice. Callers test boundary clearance separately. */
  public static function contains(profile:FoamProfile, p:Vec3):Bool {
    var inside = false;
    for (curve in profile.segments) {
      switch curve {
        case Line(a, b):
          if ((a.y > p.y) != (b.y > p.y) && a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y) > p.x) inside = !inside;
        case Arc(c, r, start, sweep):
          if (Math.abs(start) + Math.abs(sweep) > 1e6) throw "Foam boundary angle exceeds validation precision";
          final y = (p.y - c.y) / r;
          if (y > -1 && y < 1) {
            final angle = Math.asin(y);
            final low = Math.min(start, start + sweep);
            final high = Math.max(start, start + sweep);
            final turn = 2 * Math.PI;
            for (root in [angle, Math.PI - angle]) {
              final first = Math.ceil((low - root) / turn);
              final last = Math.floor((high - root) / turn);
              for (i in 0...(last - first + 1)) {
                final at = root + (first + i) * turn;
                final fraction = (at - start) / sweep;
                final upward = Math.cos(at) * sweep > 0;
                if ((upward ? fraction >= 0 && fraction < 1 : fraction > 0 && fraction <= 1)
                  && c.x + r * Math.cos(at) > p.x) {
                  inside = !inside;
                }
              }
            }
          }
        case _: throw "Foam boundary containment needs planar lines and arcs";
      }
    }
    return inside;
  }
}
