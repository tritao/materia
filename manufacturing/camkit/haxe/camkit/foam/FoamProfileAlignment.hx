package camkit.foam;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;

/** Restore authored features on an offset boundary, independently of the
    boundary producer's new joins and seams. Collapsed/reordered anchors fail. */
class FoamProfileAlignment {
  public final profile:FoamProfile;
  public final knots:Array<Int>;

  public static function queries(profile:FoamProfile, indices:Array<Int>, distances:Array<Float>):Array<Vec3> {
    if (distances.length != indices.length) throw "Foam anchors need one normal distance per feature";
    return [for (i in 0...indices.length) {
      var index = indices[i];
      var distance = distances[i];
      var curve = profile.segments[index];
      var previous = profile.segments[(index + profile.segments.length - 1) % profile.segments.length];
      var point = GeometryTools.pointAt(curve, 0);
      var a = GeometryTools.tangentAt(previous, GeometryTools.length(previous));
      var b = GeometryTools.tangentAt(curve, 0);
      var x = a.y + b.y;
      var y = -a.x - b.x;
      var length = Math.sqrt(x * x + y * y);
      var sign = profile.signedArea > 0 ? 1.0 : -1.0;
      if (length < 1e-10) throw 'Kerf compensation has an undefined normal at feature $index';
      // At an opening corner, every point on the new join is equidistant
      // from the old vertex. Bias along its normal to select the bisector,
      // independently of the kernel's edge order and numerical tie breaks.
      new Vec3(point.x + sign * distance * 0.5 * x / length, point.y + sign * distance * 0.5 * y / length, point.z);
    }];
  }

  static function nearest(profile:FoamProfile, point:Vec3):OffsetAnchor {
    var best:OffsetAnchor = new OffsetAnchor(index: 0, fraction: 0, at: 0);
    var squared = Math.POSITIVE_INFINITY;
    var cursor = 0.0;
    for (i in 0...profile.segments.length) {
      var segment = profile.segments[i];
      var length = GeometryTools.length(segment);
      var candidates = [0.0, 1.0];
      switch segment {
        case Line(a, b):
          var dx = b.x - a.x;
          var dy = b.y - a.y;
          candidates.push(Math.max(0,
            Math.min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / (dx * dx + dy * dy))));
        case Arc(center, _, start, sweep):
          var angle = Math.atan2(point.y - center.y, point.x - center.x);
          var turn = 2 * Math.PI;
          var distance = (angle - start) * (sweep > 0 ? 1 : -1);
          distance -= turn * Math.floor(distance / turn);
          if (distance <= Math.abs(sweep)) candidates.push(distance / Math.abs(sweep));
        case _: throw "Offset correspondence needs planar lines and arcs";
      }
      for (fraction in candidates) {
        var p = GeometryTools.pointAt(segment, length * fraction);
        var dx = p.x - point.x;
        var dy = p.y - point.y;
        var error = dx * dx + dy * dy;
        if (error < squared) {
          squared = error;
          best = new OffsetAnchor(index: i, fraction:, at: cursor + fraction * length);
        }
      }
      cursor += length;
    }
    return best;
  }

  public function new(input:FoamProfile, points:Array<Vec3>, maxSegments:Int = 100000) {
    var profile = input;
    if (points.length == 0 || maxSegments < 1) {
      throw "Foam alignment needs a profile, feature anchors and a positive budget";
    }
    var anchors = [for (point in points) nearest(profile, point)];
    var distances = [0.0];
    var first = anchors[0];
    for (i in 1...anchors.length) {
      var distance = anchors[i].at - first.at;
      distance -= profile.length * Math.floor(distance / profile.length);
      if (distance <= distances[distances.length - 1] + 1e-12 || distance >= profile.length - 1e-12) {
        throw 'Kerf compensation collapses or reorders synchronized feature $i';
      }
      distances.push(distance);
    }
    distances.push(profile.length);
    var segments:Array<PathGeometry> = [];
    knots = [];
    var cursor = 0.0;
    var index = first.index;
    var fraction = first.fraction;
    for (i in 0...anchors.length) {
      knots.push(segments.length);
      var end = distances[i + 1];
      while (end - cursor > 1e-12) {
        var curve = profile.segments[index];
        var length = GeometryTools.length(curve);
        var available = (1 - fraction) * length;
        if (available <= 1e-12) {
          index = (index + 1) % profile.segments.length;
          fraction = 0;
          continue;
        }
        if (segments.length >= maxSegments) throw "Compensated feature segment budget exhausted";
        var take = Math.min(available, end - cursor);
        var next = Math.min(1.0, fraction + take / length);
        segments.push(slice(curve, fraction, next));
        cursor += take;
        fraction = next;
      }
    }
    this.profile = new FoamProfile(segments);
  }

  static function slice(curve:PathGeometry, from:Float, to:Float):PathGeometry return switch curve {
    case Line(_, _):
      var length = GeometryTools.length(curve);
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
