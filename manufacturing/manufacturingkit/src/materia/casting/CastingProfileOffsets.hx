package materia.casting;

import materia.casting.CastingPrism.CastingPoint2;
import materia.casting.CastingProfile.CastingCurveKind;
import materia.casting.CastingProfile.CastingSegment;

/** Parallel wall sections for draft and core covering. This changes finished geometry; it is not
 * router compensation. A positive distance moves the contour into its interior.
 * Topology changes (vanishing arcs, reversed edges, crossing walls) are errors.
 */
class CastingProfileOffsets {
  static inline final EPS = 1e-7;

  public static function inward(profile:Array<CastingSegment>, distance:Float):Array<CastingSegment> {
    if (!Math.isFinite(distance) || distance < 0) throw "Invalid draft section offset";
    return parallel(profile, distance);
  }

  /** Grow an internal foam opening to preserve lining around retained material. */
  public static function outward(profile:Array<CastingSegment>, distance:Float):Array<CastingSegment> {
    if (!Math.isFinite(distance) || distance < 0) throw "Invalid outward section offset";
    return parallel(profile, -distance);
  }

  static function parallel(profile:Array<CastingSegment>, distance:Float):Array<CastingSegment> {
    final source = CastingProfile.CastingProfileCodec.snapshot(materia.project.CanonicalJson.toJsonValue(profile));
    if (distance == 0) return source;
    final orientation = CastingProfileGeometry.area(source) > 0 ? 1.0 : -1.0;
    final shifted = [for (segment in source) shift(segment, distance * orientation)];
    final joins:Array<CastingPoint2> = [];
    for (index in 0...source.length) {
      final previous = (index + source.length - 1) % source.length;
      final a = shifted[previous];
      final b = shifted[index];
      if (CastingProfiles.distance(a.end, b.start) < EPS) {
        joins.push({x: (a.end.x + b.start.x) / 2, y: (a.end.y + b.start.y) / 2});
        continue;
      }
      final candidates = intersections(a, b);
      if (candidates.length == 0) throw "Draft section walls do not meet";
      final corner = source[index].start;
      candidates.sort((x, y) -> std.Comparison.compare(CastingProfiles.distance(corner, x),
        CastingProfiles.distance(corner, y)));
      joins.push(candidates[0]);
    }
    final result:Array<CastingSegment> = [];
    for (index in 0...source.length) {
      final segment = shifted[index];
      final a = joins[index];
      final b = joins[(index + 1) % source.length];
      if (segment.center == null) {
        final dx = segment.end.x - segment.start.x;
        final dy = segment.end.y - segment.start.y;
        if ((b.x - a.x) * dx + (b.y - a.y) * dy <= EPS) throw "Draft section edge collapses";
        result.push(CastingProfiles.line(a, b));
      } else {
        final center = segment.center;
        var sweep = Math.atan2(b.y - center.y, b.x - center.x) - Math.atan2(a.y - center.y, a.x - center.x);
        if (segment.sweep > 0 && sweep <= 0) sweep += 2 * Math.PI;
        if (segment.sweep < 0 && sweep >= 0) sweep -= 2 * Math.PI;
        if (Math.abs(sweep - segment.sweep) > Math.PI) throw "Draft section arc changes topology";
        result.push({kind: CastingCurveKind.Arc, start: a, end: b, center: center, sweep: sweep});
      }
    }
    CastingProfileGeometry.validate(result);
    if (CastingProfileGeometry.area(result) * orientation <= EPS
      || (distance > 0 ? Math.abs(CastingProfileGeometry.area(result))
      >= Math.abs(CastingProfileGeometry.area(source)) : Math.abs(CastingProfileGeometry.area(result))
      <= Math.abs(CastingProfileGeometry.area(source)))) {
      throw "Draft section collapses";
    }
    return result;
  }

  static function shift(segment:CastingSegment, distance:Float):CastingSegment {
    final center = segment.center;
    if (center == null) {
      final dx = segment.end.x - segment.start.x;
      final dy = segment.end.y - segment.start.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      return CastingProfiles.line({
        x: segment.start.x - dy / length * distance,
        y: segment.start.y + dx / length * distance
      },
        {x: segment.end.x - dy / length * distance, y: segment.end.y + dx / length * distance});
    }
    final radius = CastingProfiles.distance(center,
      segment.start);
    final next = radius - distance * (segment.sweep > 0 ? 1 : -1);
    if (next <= EPS) throw "Draft section arc collapses";
    return {
      kind: CastingCurveKind.Arc,
      center: center,
      sweep: segment.sweep,
      start: {
        x: center.x + (segment.start.x - center.x) * next / radius,
        y: center.y + (segment.start.y - center.y) * next / radius
      },
      end: {
        x: center.x + (segment.end.x - center.x) * next / radius,
        y: center.y + (segment.end.y - center.y) * next / radius
      }
    };
  }

  /** Intersections of unbounded support lines/circles, before trimming. */
  static function intersections(a:CastingSegment, b:CastingSegment):Array<CastingPoint2> {
    final ca = a.center;
    final cb = b.center;
    if (ca == null && cb == null) {
      final ax = a.end.x - a.start.x;
      final ay = a.end.y - a.start.y;
      final bx = b.end.x - b.start.x;
      final by = b.end.y - b.start.y;
      final determinant = ax * by - ay * bx;
      if (Math.abs(determinant) < 1e-12) return [];
      final t = ((b.start.x - a.start.x) * by - (b.start.y - a.start.y) * bx) / determinant;
      return [{x: a.start.x + t * ax, y: a.start.y + t * ay}];
    }
    if (ca == null || cb == null) {
      final line:CastingSegment = ca == null ? a : b;
      final circle:CastingSegment = ca == null ? b : a;
      final center = circle.center;
      if (center == null) throw "Missing draft arc center";
      final dx = line.end.x - line.start.x;
      final dy = line.end.y - line.start.y;
      final fx = line.start.x - center.x;
      final fy = line.start.y - center.y;
      final aa = dx * dx + dy * dy;
      final bb = 2 * (fx * dx + fy * dy);
      final radius = CastingProfiles.distance(center, circle.start);
      final discriminant = bb * bb - 4 * aa * (fx * fx + fy * fy - radius * radius);
      if (discriminant < -EPS) return [];
      return [for (sign in [-1.0, 1.0]) {
        final t = (-bb + sign * Math.sqrt(Math.max(0, discriminant))) / (2 * aa);
        {
          x: line.start.x + t * dx, y: line.start.y + t * dy
        };
      }];
    }
    final distance = CastingProfiles.distance(ca,
      cb);
    final r = CastingProfiles.distance(ca, a.start);
    final q = CastingProfiles.distance(cb,
      b.start);
    if (distance < EPS || distance > r + q + EPS || distance < Math.abs(r - q) - EPS) return [];
    final x = (r * r - q * q + distance * distance) / (2 * distance);
    final h = Math.sqrt(Math.max(0, r * r - x * x));
    final ux = (cb.x - ca.x) / distance;
    final uy = (cb.y - ca.y) / distance;
    return [for (sign in [-1.0, 1.0]) {
      x: ca.x + x * ux - sign * h * uy, y: ca.y + x * uy + sign * h * ux
    }];
  }
}
