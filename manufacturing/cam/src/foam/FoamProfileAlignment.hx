package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;

/** Restore authored features on an offset boundary, independently of the
    boundary producer's new joins and seams. Collapsed/reordered anchors fail. */
class FoamProfileAlignment {
  public final profile:FoamProfile;
  public final knots:Array<Int>;

  public static function queries(profile:FoamProfile, indices:Array<Int>, distances:Array<Float>):Array<Vec3> {
    if (distances.length != indices.length) throw "Foam anchors need one normal distance per feature";
    return [for (i in 0...indices.length) {
      final index = indices[i];
      final distance = distances[i];
      final curve = profile.segments[index];
      final previous = profile.segments[(index + profile.segments.length - 1) % profile.segments.length];
      final point = GeometryTools.pointAt(curve, 0);
      final a = GeometryTools.tangentAt(previous, GeometryTools.length(previous));
      final b = GeometryTools.tangentAt(curve, 0);
      final x = a.y + b.y;
      final y = -a.x - b.x;
      final length = Math.sqrt(x * x + y * y);
      final sign = profile.signedArea > 0 ? 1.0 : -1.0;
      if (length < 1e-10) throw 'Kerf compensation has an undefined normal at feature $index';
      // At an opening corner, every point on the new join is equidistant
      // from the old vertex. Bias along its normal to select the bisector,
      // independently of the kernel's edge order and numerical tie breaks.
      Vec3(point.x + sign * distance * 0.5 * x / length, point.y + sign * distance * 0.5 * y / length, point.z);
    }];
  }

  static function nearest(profile:FoamProfile, point:Vec3):OffsetAnchor {
    var best:OffsetAnchor = OffsetAnchor(index: 0, fraction: 0, at: 0);
    var squared = Math.POSITIVE_INFINITY;
    var cursor = 0.0;
    for (i in 0...profile.segments.length) {
      final segment = profile.segments[i];
      final length = GeometryTools.length(segment);
      final candidates = [0.0, 1.0];
      switch segment {
        case Line(a, b):
          final dx = b.x - a.x;
          final dy = b.y - a.y;
          candidates.push(Math.max(0,
            Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy))));
        case Arc(center, _, start, sweep):
          final angle = Math.atan2(point.y - center.y, point.x - center.x);
          final turn = 2 * Math.PI;
          var distance = (angle - start) * (sweep > 0 ? 1 : -1);
          distance -= turn * Math.floor(distance / turn);
          if (distance <= Math.abs(sweep)) candidates.push(distance / Math.abs(sweep));
        case _: throw "Offset correspondence needs planar lines and arcs";
      }
      for (fraction in candidates) {
        final p = GeometryTools.pointAt(segment, length * fraction);
        final dx = p.x - point.x;
        final dy = p.y - point.y;
        final error = dx * dx + dy * dy;
        if (error < squared) {
          squared = error;
          best = OffsetAnchor(index: i, fraction:, at: cursor + fraction * length);
        }
      }
      cursor += length;
    }
    return best;
  }

  public function new(input:FoamProfile, points:Array<Vec3>, maxSegments:Int = 100000) {
    final profile = input;
    if (points.length == 0 || maxSegments < 1) {
      throw "Foam alignment needs a profile, feature anchors and a positive budget";
    }
    final anchors = [for (point in points) nearest(profile, point)];
    final distances = [0.0];
    final first = anchors[0];
    for (i in 1...anchors.length) {
      var distance = anchors[i].at - first.at;
      distance -= profile.length * Math.floor(distance / profile.length);
      if (distance <= distances[distances.length - 1] + 1e-12 || distance >= profile.length - 1e-12) {
        throw 'Kerf compensation collapses or reorders synchronized feature $i';
      }
      distances.push(distance);
    }
    distances.push(profile.length);
    final segments:Array<PathGeometry> = [];
    knots = [];
    var cursor = 0.0;
    var index = first.index;
    var fraction = first.fraction;
    for (i in 0...anchors.length) {
      knots.push(segments.length);
      final end = distances[i + 1];
      while (end - cursor > 1e-12) {
        final curve = profile.segments[index];
        final length = GeometryTools.length(curve);
        final available = (1 - fraction) * length;
        if (available <= 1e-12) {
          index = (index + 1) % profile.segments.length;
          fraction = 0;
          continue;
        }
        if (segments.length >= maxSegments) throw "Compensated feature segment budget exhausted";
        final take = Math.min(available, end - cursor);
        final next = Math.min(1.0, fraction + take / length);
        segments.push(slice(curve, fraction, next));
        cursor += take;
        fraction = next;
      }
    }
    this.profile = FoamProfile(segments);
  }

  static function slice(curve:PathGeometry, from:Float, to:Float):PathGeometry return switch curve {
    case Line(_, _):
      final length = GeometryTools.length(curve);
      Line(GeometryTools.pointAt(curve, length * from), GeometryTools.pointAt(curve, length * to));
    case Arc(center, radius, start, sweep): Arc(center, radius, start + sweep * from, sweep * (to - from));
    case _: throw "Offset slicing needs planar lines and arcs";
  };
}

private struct OffsetAnchor {
  public final index:Int;
  public final fraction:Float;
  public final at:Float;
}
