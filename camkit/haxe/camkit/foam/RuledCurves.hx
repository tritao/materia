package camkit.foam;

import camkit.foam.RuledProfiles.ProfileSync;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

/** Exact paired station curves for CAM output. Sync points name segment
    starts, not polygon samples. Matching segment counts synchronize every
    feature by default; otherwise both closed profiles start together and
    advance by local arc-length fraction. Every boundary on either side
    splits the other side, preserving lines and circular arcs exactly.
    This constructs a correspondence; it does not certify a CAD solid. */
class RuledCurves {
  public final spans:Array<PathGeometry>;

  public function new(a:FoamProfile, b:FoamProfile, ?syncPoints:Array<ProfileSync>, maxSpans:Int = 100000) {
    if (a.station == b.station) throw "Exact ruled curves need profiles at distinct stations";
    if (a.signedArea * b.signedArea <= 0) throw "Exact ruled curves need matching winding";
    if (maxSpans < 1) throw "Exact ruled curves need a positive span budget";
    var sync = syncPoints == null ? (a.segments.length == b.segments.length ? [
      for (i in 0...a.segments.length) new ProfileSync(i, i)
    ] : [new ProfileSync(0, 0)]) : [for (p in syncPoints) new ProfileSync(p.a, p.b)];
    if (sync.length == 0 || sync[0].a != 0 || sync[0].b != 0) {
      throw "Exact profile synchronization must start at (0,0)";
    }
    for (i in 0...sync.length) {
      var p = sync[i];
      if (p.a < 0 || p.a >= a.segments.length || p.b < 0 || p.b >= b.segments.length
        || (i > 0 && (p.a <= sync[i - 1].a || p.b <= sync[i - 1].b))) {
        throw 'Invalid or non-increasing exact profile synchronization point $i';
      }
    }
    sync.push(new ProfileSync(a.segments.length, b.segments.length));
    spans = [];
    for (i in 1...sync.length) {
      var left = region(a, sync[i - 1].a, sync[i].a);
      var right = region(b, sync[i - 1].b, sync[i].b);
      var fractions = left.fractions.concat(right.fractions);
      fractions.sort((x, y) -> x < y ? -1 : (x > y ? 1 : 0));
      var previous = 0.0;
      for (fraction in fractions) {
        if (fraction <= previous) continue;
        if (spans.length >= maxSpans) throw "Exact ruled curve span budget exhausted";
        var span = Ruled(trim(left, previous, fraction), trim(right, previous, fraction));
        RuledGeometry.length(span);
        spans.push(span);
        previous = fraction;
      }
    }
  }

  static function region(profile:FoamProfile, first:Int, last:Int):CurveRegion {
    var curves = profile.segments.slice(first, last);
    var distances = [0.0];
    var total = 0.0;
    for (curve in curves) {
      var next = total + GeometryTools.length(curve);
      if (next <= total) throw "Exact profile feature is below numerical length resolution";
      total = next;
      distances.push(total);
    }
    if (!Math.isFinite(total) || total <= 0) throw "Exact profile synchronization has an empty region";
    var fractions = [for (distance in distances) distance / total];
    for (i in 1...fractions.length) {
      if (fractions[i] <= fractions[i - 1]) throw "Exact profile feature is below numerical fraction resolution";
    }
    return new CurveRegion(curves, fractions, 0);
  }

  static function trim(region:CurveRegion, from:Float, to:Float):PathGeometry {
    while (region.index + 1 < region.curves.length && from >= region.fractions[region.index + 1]) region.index++;
    var i = region.index;
    var lo = region.fractions[i];
    var hi = region.fractions[i + 1];
    if (from < lo || to > hi) throw "Exact profile split crosses a segment boundary";
    var start = (from - lo) / (hi - lo);
    var end = (to - lo) / (hi - lo);
    var curve = region.curves[i];
    return switch curve {
      case Line(_, _):
        var length = GeometryTools.length(curve);
        Line(GeometryTools.pointAt(curve, length * start), GeometryTools.pointAt(curve, length * end));
      case Arc(center, radius, angle, sweep): Arc(center, radius, angle + sweep * start, sweep * (end - start));
      case _: throw "Exact profile trimming needs local XY lines or arcs";
    };
  }
}

private class CurveRegion {
  public final curves:Array<PathGeometry>;
  public final fractions:Array<Float>;
  public var index:Int;

  public function new(curves:Array<PathGeometry>, fractions:Array<Float>, index:Int = 0) {
    this.curves = curves;
    this.fractions = fractions;
    this.index = index;
  }
}
