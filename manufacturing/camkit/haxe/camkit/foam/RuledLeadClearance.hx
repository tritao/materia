package camkit.foam;

import spatialkit.Vec3;
import toolpathkit.geometry.GeometryTools;
import toolpathkit.geometry.PathGeometry;
import toolpathkit.path.RuledGeometry;

/** Certify a straight paired lead from the closed contour's seam to two
    outside points. Bounds cover every station, including twisted parts.
    False means obstructed or unresolved within tolerance; exhausting the
    explicit calculation budget throws. This checks centerlines against the
    supplied contour; the producer supplies compensation and stock/fixtures.
    All coordinates are local SI station coordinates. */
class RuledLeadClearance {
  final tolerance:Float;
  final maxCells:Int;
  var cells = 0;
  static inline final EPS:Float = 1e-13;

  function new(tolerance:Float, maxCells:Int) {
    if (!Math.isFinite(tolerance) || tolerance <= 0 || maxCells < 1) {
      throw "Wire lead clearance needs a positive tolerance and budget";
    }
    this.tolerance = tolerance;
    this.maxCells = maxCells;
  }

  public static function clear(spans:Array<PathGeometry>, outsideA:Vec3, outsideB:Vec3, winding:Float,
      tolerance:Float = 0.000001, maxCells:Int = 100000):Bool {
    return new RuledLeadClearance(tolerance, maxCells).test(spans, outsideA, outsideB, winding);
  }

  function visit():Void {
    if (++cells > maxCells) throw "Wire lead clearance calculation budget exhausted";
  }

  function test(spans:Array<PathGeometry>, outsideA:Vec3, outsideB:Vec3, winding:Float):Bool {
    if (spans.length == 0 || !Math.isFinite(winding) || winding == 0) {
      throw "Wire lead needs a closed paired contour and winding";
    }
    for (point in [outsideA, outsideB]) {
      for (value in [point.x, point.y, point.z]) {
        if (!Math.isFinite(value)) throw "Wire lead outside points must be finite";
      }
    }
    for (span in spans) RuledGeometry.length(span);
    var root = new FoamProfile([for (span in spans) RuledGeometry.sides(span).a]);
    var tip = new FoamProfile([for (span in spans) RuledGeometry.sides(span).b]);
    if (root.signedArea * winding <= 0 || tip.signedArea * winding <= 0) {
      throw "Wire lead winding must agree with both closed profiles";
    }
    var first = RuledGeometry.sides(spans[0]);
    var last = RuledGeometry.sides(spans[spans.length - 1]);
    var sa = GeometryTools.pointAt(first.a, 0);
    var sb = GeometryTools.pointAt(first.b, 0);
    if (GeometryTools.pointAt(last.a, GeometryTools.length(last.a)).distanceTo(sa) > 1e-9
      || GeometryTools.pointAt(last.b, GeometryTools.length(last.b)).distanceTo(sb) > 1e-9) {
      throw "Wire lead needs a closed contour";
    }
    if (Math.abs(outsideA.z - sa.z) > 1e-12 || Math.abs(outsideB.z - sb.z) > 1e-12) {
      throw "Wire lead outside points must remain on their stations";
    }
    var da = sub(outsideA, sa);
    var db = sub(outsideB, sb);
    var sign = winding > 0 ? 1.0 : -1.0;
    if (!outward(derivative(last.a, 1), derivative(last.b, 1), derivative(first.a, 0), derivative(first.b, 0), da, db,
      sign, 0, 1, 0)) {
      return false;
    }
    for (span in spans) {
      var pair = RuledGeometry.sides(span);
      if (!separated(pair.a, pair.b, sa, sb, da, db, 0, 1, 0, 1, 0)) return false;
    }
    return true;
  }

  function outward(ia:Vec3, ib:Vec3, oa:Vec3, ob:Vec3, da:Vec3, db:Vec3, sign:Float, lo:Float, hi:Float,
      depth:Int):Bool {
    visit();
    var incoming = orient(ia, ib, da, db, sign, lo, hi);
    var outgoing = orient(oa, ob, da, db, sign, lo, hi);
    var corner = orient(ia, ib, oa, ob, sign, lo, hi);
    if (incoming.hi < -EPS && outgoing.hi < -EPS) return true;
    if (corner.lo > EPS && (incoming.hi < -EPS || outgoing.hi < -EPS)) return true;
    if ((incoming.lo > EPS && outgoing.lo > EPS) || (corner.hi < -EPS && (incoming.lo > EPS || outgoing.lo > EPS))) {
      return false;
    }
    if (depth >= 40) return false;
    var mid = (lo + hi) / 2;
    return outward(ia, ib, oa, ob, da, db, sign, lo, mid, depth + 1)
      && outward(ia, ib, oa, ob, da, db, sign, mid, hi, depth + 1);
  }

  function separated(a:PathGeometry, b:PathGeometry, sa:Vec3, sb:Vec3, da:Vec3, db:Vec3, s0:Float, s1:Float, t0:Float,
      t1:Float, depth:Int):Bool {
    visit();
    var c = bound(a, b, sa, sb, da, db, s0, s1, t0, t1, true, false, false);
    if (c.lo > EPS || c.hi < -EPS) return true;
    var q = bound(a, b, sa, sb, da, db, s0, s1, t0, t1, false, false, false);
    if (q.hi < -EPS) return true;
    var beyond = bound(a, b, sa, sb, da, db, s0, s1, t0, t1, false, false, true);
    if (beyond.lo > EPS) return true;
    // At the intended seam, prove the cross product is strictly monotone
    // away from the contact. This admits only that endpoint, not a tiny
    // untested neighborhood where a lead might enter retained material.
    var atStart = t0 == 0 && same(GeometryTools.pointAt(a, 0), sa) && same(GeometryTools.pointAt(b, 0), sb);
    var atEnd = t1 == 1 && same(GeometryTools.pointAt(a, GeometryTools.length(a)), sa)
      && same(GeometryTools.pointAt(b, GeometryTools.length(b)), sb);
    if (atStart || atEnd) {
      var change = bound(a, b, sa, sb, da, db, s0, s1, t0, t1, true, true, false);
      if (change.lo > EPS || change.hi < -EPS) return true;
    }
    var pathSize = (t1 - t0) * Math.max(GeometryTools.length(a), GeometryTools.length(b));
    var stationSize = (s1 - s0) * (norm(sub(sa, sb)) + norm(sub(da, db)) + GeometryTools.length(a)
      + GeometryTools.length(b));
    if (depth >= 60 || (pathSize <= tolerance && stationSize <= tolerance)) return false;
    if (pathSize >= stationSize) {
      var mid = (t0 + t1) / 2;
      return separated(a, b, sa, sb, da, db, s0, s1, t0, mid, depth + 1)
        && separated(a, b, sa, sb, da, db, s0, s1, mid, t1, depth + 1);
    }
    var mid = (s0 + s1) / 2;
    return separated(a, b, sa, sb, da, db, s0, mid, t0, t1, depth + 1)
      && separated(a, b, sa, sb, da, db, mid, s1, t0, t1, depth + 1);
  }

  // A scalar product of two vectors linear in station has three quadratic
  // Bernstein coefficients. Each coefficient is a sum of scalar projections
  // of the two exact curves; their extrema bound the whole station interval.
  static function bound(a:PathGeometry, b:PathGeometry, sa:Vec3, sb:Vec3, da:Vec3, db:Vec3, s0:Float, s1:Float,
      t0:Float, t1:Float, cross:Bool, rate:Bool, beyond:Bool):LeadBound {
    var d0 = mix(da, db, s0);
    var d1 = mix(da, db, s1);
    var va = [scale(d0, 1 - s0), add(scale(d1, (1 - s0) / 2), scale(d0, (1 - s1) / 2)), scale(d1, 1 - s1)];
    var vb = [scale(d0, s0), add(scale(d1, s0 / 2), scale(d0, s1 / 2)), scale(d1, s1)];
    var lengths = [dot(d0, d0), dot(d0, d1), dot(d1, d1)];
    var lo = Math.POSITIVE_INFINITY;
    var hi = Math.NEGATIVE_INFINITY;
    for (i in 0...3) {
      var left = scalar(a, sa, cross ? p(va[i].y, -va[i].x) : va[i], t0, t1, rate);
      var right = scalar(b, sb, cross ? p(vb[i].y, -vb[i].x) : vb[i], t0, t1, rate);
      var subtract = beyond ? lengths[i] : 0.0;
      lo = Math.min(lo, left.lo + right.lo - subtract);
      hi = Math.max(hi, left.hi + right.hi - subtract);
    }
    return checked(lo, hi);
  }

  static function scalar(curve:PathGeometry, seam:Vec3, v:Vec3, lo:Float, hi:Float, rate:Bool):LeadBound {
    return switch curve {
      case Line(a, b):
        var change = dot(sub(b, a), v);
        var start = rate ? change : dot(sub(a, seam), v);
        var x = rate ? start : start + lo * change;
        var y = rate ? start : start + hi * change;
        checked(Math.min(x, y), Math.max(x, y));
      case Arc(center, radius, start, sweep):
        var constant = rate ? 0.0 : dot(sub(center, seam), v);
        var cosine = rate ? radius * sweep * v.y : radius * v.x;
        var sine = rate ? -radius * sweep * v.x : radius * v.y;
        var a = start + sweep * lo;
        var b = start + sweep * hi;
        var phase = Math.atan2(sine, cosine);
        var x = constant + cosine * Math.cos(a) + sine * Math.sin(a);
        var y = constant + cosine * Math.cos(b) + sine * Math.sin(b);
        var min = Math.min(x, y);
        var max = Math.max(x, y);
        var first = Math.ceil((Math.min(a, b) - phase) / Math.PI);
        var last = Math.floor((Math.max(a, b) - phase) / Math.PI);
        for (i in 0...(last - first + 1)) {
          var angle = phase + (first + i) * Math.PI;
          var value = constant + cosine * Math.cos(angle) + sine * Math.sin(angle);
          min = Math.min(min, value);
          max = Math.max(max, value);
        }
        checked(min, max);
      case _: throw "Lead clearance needs local lines and arcs";
    };
  }

  static function orient(a0:Vec3, a1:Vec3, b0:Vec3, b1:Vec3, sign:Float, lo:Float, hi:Float):LeadBound {
    var a = mix(a0, a1, lo);
    var b = mix(a0, a1, hi);
    var c = mix(b0, b1, lo);
    var d = mix(b0, b1, hi);
    var values = [sign * cross(a, c), sign * (cross(a, d) + cross(b, c)) / 2, sign * cross(b, d)];
    return checked(Math.min(values[0], Math.min(values[1], values[2])),
      Math.max(values[0], Math.max(values[1], values[2])));
  }

  static function checked(lo:Float, hi:Float):LeadBound {
    if (!Math.isFinite(lo) || !Math.isFinite(hi)) throw "Wire lead clearance arithmetic overflow";
    return new LeadBound(lo:, hi:);
  }

  static function derivative(curve:PathGeometry, t:Float):Vec3 return switch curve {
    case Line(a, b): sub(b, a);
    case Arc(_, radius, start, sweep): p(-radius * sweep * Math.sin(start + sweep * t),
      radius * sweep * Math.cos(start + sweep * t));
    case _: throw "Lead derivative needs local lines and arcs";
  };

  static function same(a:Vec3, b:Vec3):Bool return norm(sub(a, b)) <= 1e-12;

  static function norm(a:Vec3):Float return Math.sqrt(dot(a, a));

  static function cross(a:Vec3, b:Vec3):Float return a.x * b.y - a.y * b.x;

  static function dot(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y;

  static function p(x:Float, y:Float):Vec3 return new Vec3(x, y, 0);

  static function sub(a:Vec3, b:Vec3):Vec3 return p(a.x - b.x, a.y - b.y);

  static function add(a:Vec3, b:Vec3):Vec3 return p(a.x + b.x, a.y + b.y);

  static function scale(a:Vec3, value:Float):Vec3 return p(a.x * value, a.y * value);

  static function mix(a:Vec3, b:Vec3, t:Float):Vec3 return add(scale(a, 1 - t), scale(b, t));
}

private struct LeadBound {
  public final lo:Float;
  public final hi:Float;
}
