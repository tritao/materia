package materia.cam.foam;

import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;

/** Certify a straight paired lead from the closed contour's seam to two
    outside points. Bounds cover every station, including twisted parts.
    False means obstructed or unresolved within tolerance; exhausting the
    explicit calculation budget throws. This checks centerlines against the
    supplied contour; the producer supplies compensation and stock/fixtures.
    All coordinates are local SI station coordinates. */
class RuledLeadClearance {
  var cells = 0;
  static inline final EPS:Float = 1e-13;

  function new(final tolerance:Float, final maxCells:Int) {
    if (!Math.isFinite(tolerance) || tolerance <= 0 || maxCells < 1) {
      throw "Wire lead clearance needs a positive tolerance and budget";
    }
  }

  public static function clear(spans:Array<PathGeometry>, outsideA:Vec3, outsideB:Vec3, winding:Float,
      tolerance:Float = 0.000001, maxCells:Int = 100000):Bool {
    return RuledLeadClearance(tolerance, maxCells).test(spans, outsideA, outsideB, winding);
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
    final root = FoamProfile([for (span in spans) RuledGeometry.sides(span).a]);
    final tip = FoamProfile([for (span in spans) RuledGeometry.sides(span).b]);
    if (root.signedArea * winding <= 0 || tip.signedArea * winding <= 0) {
      throw "Wire lead winding must agree with both closed profiles";
    }
    final first = RuledGeometry.sides(spans[0]);
    final last = RuledGeometry.sides(spans[spans.length - 1]);
    final sa = GeometryTools.pointAt(first.a, 0);
    final sb = GeometryTools.pointAt(first.b, 0);
    if (GeometryTools.pointAt(last.a, GeometryTools.length(last.a)).distanceTo(sa) > 1e-9
      || GeometryTools.pointAt(last.b, GeometryTools.length(last.b)).distanceTo(sb) > 1e-9) {
      throw "Wire lead needs a closed contour";
    }
    if (Math.abs(outsideA.z - sa.z) > 1e-12 || Math.abs(outsideB.z - sb.z) > 1e-12) {
      throw "Wire lead outside points must remain on their stations";
    }
    final da = sub(outsideA, sa);
    final db = sub(outsideB, sb);
    final sign = winding > 0 ? 1.0 : -1.0;
    final corner:CornerDirections = {
      ia: derivative(last.a, 1),
      ib: derivative(last.b, 1),
      oa: derivative(first.a, 0),
      ob: derivative(first.b, 0),
      da: da,
      db: db,
      sign: sign
    };
    if (!outward(corner, 0, 1, 0)) {
      return false;
    }
    for (span in spans) {
      final pair = RuledGeometry.sides(span);
      final lead:SpanLead = {a: pair.a, b: pair.b, sa: sa, sb: sb, da: da, db: db};
      if (!separated(lead, 0, 1, 0, 1, 0)) return false;
    }
    return true;
  }

  function outward(corner:CornerDirections, lo:Float, hi:Float, depth:Int):Bool {
    visit();
    final incoming = orient(corner.ia, corner.ib, corner.da, corner.db, corner.sign, lo, hi);
    final outgoing = orient(corner.oa, corner.ob, corner.da, corner.db, corner.sign, lo, hi);
    final turn = orient(corner.ia, corner.ib, corner.oa, corner.ob, corner.sign, lo, hi);
    if (incoming.hi < -EPS && outgoing.hi < -EPS) return true;
    if (turn.lo > EPS && (incoming.hi < -EPS || outgoing.hi < -EPS)) return true;
    if ((incoming.lo > EPS && outgoing.lo > EPS) || (turn.hi < -EPS && (incoming.lo > EPS || outgoing.lo > EPS))) {
      return false;
    }
    if (depth >= 40) return false;
    final mid = (lo + hi) / 2;
    return outward(corner, lo, mid, depth + 1) && outward(corner, mid, hi, depth + 1);
  }

  function separated(lead:SpanLead, s0:Float, s1:Float, t0:Float, t1:Float, depth:Int):Bool {
    visit();
    final box:DomainBox = {s0: s0, s1: s1, t0: t0, t1: t1};
    final c = bound(lead, box, true, false, false);
    if (c.lo > EPS || c.hi < -EPS) return true;
    final q = bound(lead, box, false, false, false);
    if (q.hi < -EPS) return true;
    final beyond = bound(lead, box, false, false, true);
    if (beyond.lo > EPS) return true;
    // At the intended seam, prove the cross product is strictly monotone
    // away from the contact. This admits only that endpoint, not a tiny
    // untested neighborhood where a lead might enter retained material.
    final atStart = t0 == 0 && same(GeometryTools.pointAt(lead.a, 0), lead.sa)
      && same(GeometryTools.pointAt(lead.b, 0), lead.sb);
    final atEnd = t1 == 1 && same(GeometryTools.pointAt(lead.a, GeometryTools.length(lead.a)), lead.sa)
      && same(GeometryTools.pointAt(lead.b, GeometryTools.length(lead.b)), lead.sb);
    if (atStart || atEnd) {
      final change = bound(lead, box, true, true, false);
      if (change.lo > EPS || change.hi < -EPS) return true;
    }
    final pathSize = (t1 - t0) * Math.max(GeometryTools.length(lead.a), GeometryTools.length(lead.b));
    final stationSize = (s1 - s0) * (norm(sub(lead.sa, lead.sb)) + norm(sub(lead.da, lead.db))
      + GeometryTools.length(lead.a) + GeometryTools.length(lead.b));
    if (depth >= 60 || (pathSize <= tolerance && stationSize <= tolerance)) return false;
    if (pathSize >= stationSize) {
      final mid = (t0 + t1) / 2;
      return separated(lead, s0, s1, t0, mid, depth + 1) && separated(lead, s0, s1, mid, t1, depth + 1);
    }
    final mid = (s0 + s1) / 2;
    return separated(lead, s0, mid, t0, t1, depth + 1) && separated(lead, mid, s1, t0, t1, depth + 1);
  }

  // A scalar product of two vectors linear in station has three quadratic
  // Bernstein coefficients. Each coefficient is a sum of scalar projections
  // of the two exact curves; their extrema bound the whole station interval.
  static function bound(lead:SpanLead, box:DomainBox, cross:Bool, rate:Bool, beyond:Bool):LeadBound {
    final d0 = mix(lead.da, lead.db, box.s0);
    final d1 = mix(lead.da, lead.db, box.s1);
    final va = [
      scale(d0, 1 - box.s0),
      add(scale(d1, (1 - box.s0) / 2), scale(d0, (1 - box.s1) / 2)),
      scale(d1, 1 - box.s1)
    ];
    final vb = [
      scale(d0, box.s0),
      add(scale(d1, box.s0 / 2), scale(d0, box.s1 / 2)),
      scale(d1, box.s1)
    ];
    final lengths = [dot(d0, d0), dot(d0, d1), dot(d1, d1)];
    var lo = Math.POSITIVE_INFINITY;
    var hi = Math.NEGATIVE_INFINITY;
    for (i in 0...3) {
      final left = scalar(lead.a, lead.sa, cross ? p(va[i].y, -va[i].x) : va[i], box.t0, box.t1, rate);
      final right = scalar(lead.b, lead.sb, cross ? p(vb[i].y, -vb[i].x) : vb[i], box.t0, box.t1, rate);
      final subtract = beyond ? lengths[i] : 0.0;
      lo = Math.min(lo, left.lo + right.lo - subtract);
      hi = Math.max(hi, left.hi + right.hi - subtract);
    }
    return checked(lo, hi);
  }

  static function scalar(curve:PathGeometry, seam:Vec3, v:Vec3, lo:Float, hi:Float, rate:Bool):LeadBound {
    return switch curve {
      case Line(a, b):
        final change = dot(sub(b, a), v);
        final start = rate ? change : dot(sub(a, seam), v);
        final x = rate ? start : start + lo * change;
        final y = rate ? start : start + hi * change;
        checked(Math.min(x, y), Math.max(x, y));
      case Arc(center, radius, start, sweep):
        final constant = rate ? 0.0 : dot(sub(center, seam), v);
        final cosine = rate ? radius * sweep * v.y : radius * v.x;
        final sine = rate ? -radius * sweep * v.x : radius * v.y;
        final a = start + sweep * lo;
        final b = start + sweep * hi;
        final phase = Math.atan2(sine, cosine);
        final x = constant + cosine * Math.cos(a) + sine * Math.sin(a);
        final y = constant + cosine * Math.cos(b) + sine * Math.sin(b);
        var min = Math.min(x, y);
        var max = Math.max(x, y);
        final first = Math.ceil((Math.min(a, b) - phase) / Math.PI);
        final last = Math.floor((Math.max(a, b) - phase) / Math.PI);
        for (i in 0...(last - first + 1)) {
          final angle = phase + (first + i) * Math.PI;
          final value = constant + cosine * Math.cos(angle) + sine * Math.sin(angle);
          min = Math.min(min, value);
          max = Math.max(max, value);
        }
        checked(min, max);
      case _: throw "Lead clearance needs local lines and arcs";
    };
  }

  static function orient(a0:Vec3, a1:Vec3, b0:Vec3, b1:Vec3, sign:Float, lo:Float, hi:Float):LeadBound {
    final a = mix(a0, a1, lo);
    final b = mix(a0, a1, hi);
    final c = mix(b0, b1, lo);
    final d = mix(b0, b1, hi);
    final values = [sign * cross(a, c), sign * (cross(a, d) + cross(b, c)) / 2, sign * cross(b, d)];
    return checked(Math.min(values[0], Math.min(values[1], values[2])),
      Math.max(values[0], Math.max(values[1], values[2])));
  }

  static function checked(lo:Float, hi:Float):LeadBound {
    if (!Math.isFinite(lo) || !Math.isFinite(hi)) throw "Wire lead clearance arithmetic overflow";
    return LeadBound(lo:, hi:);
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

  static function p(x:Float, y:Float):Vec3 return Vec3(x, y, 0);

  static function sub(a:Vec3, b:Vec3):Vec3 return p(a.x - b.x, a.y - b.y);

  static function add(a:Vec3, b:Vec3):Vec3 return p(a.x + b.x, a.y + b.y);

  static function scale(a:Vec3, value:Float):Vec3 return p(a.x * value, a.y * value);

  static function mix(a:Vec3, b:Vec3, t:Float):Vec3 return add(scale(a, 1 - t), scale(b, t));
}

private typedef CornerDirections = {
  ia:Vec3,
  ib:Vec3,
  oa:Vec3,
  ob:Vec3,
  da:Vec3,
  db:Vec3,
  sign:Float
}

private typedef SpanLead = {
  a:PathGeometry,
  b:PathGeometry,
  sa:Vec3,
  sb:Vec3,
  da:Vec3,
  db:Vec3
}

private typedef DomainBox = {
  s0:Float,
  s1:Float,
  t0:Float,
  t1:Float
}

private struct LeadBound {
  public final lo:Float;
  public final hi:Float;
}
