package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertAnchorage.AnchorEdge;
import materia.casting.InsertAnchorage.AnchorFace;
import materia.casting.InsertAnchorage.AnchorPoint;
import materia.casting.InsertAnchorage.InsertAnchorScrew;
import materia.casting.InsertAnchorage.InsertBackAnchorChoice;

/** Exact planar-boundary primitive screen implementations for `InsertAnchorScreen`. */
@:allow(materia.casting.InsertAnchorScreen)
class InsertAnchorScreenLogic {
  static inline var EPS = 1e-8;
  static function add(a:AnchorPoint, b:AnchorPoint):AnchorPoint return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub(a:AnchorPoint, b:AnchorPoint):AnchorPoint return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale(a:AnchorPoint, s:Float):AnchorPoint return {x: a.x * s, y: a.y * s, z: a.z * s};
  static function dot(a:AnchorPoint, b:AnchorPoint):Float return a.x * b.x + a.y * b.y + a.z * b.z;
  static function norm(a:AnchorPoint):Float return Math.sqrt(dot(a, a));
  static function clamp(t:Float, lo:Float, hi:Float):Float return Math.max(lo, Math.min(hi, t));
  static function vertex(frame:AssemblyFrame, x:Float, y:Float, z:Float):AnchorPoint return F.transformPoint(frame,
    x,
    y,
    z);

  static function pointSegment(p:AnchorPoint, a:AnchorPoint, b:AnchorPoint):Float {
    var v = sub(b, a), q = dot(v, v), t = q == 0 ? 0 : clamp(dot(sub(p, a), v) / q, 0, 1);
    return norm(sub(p, add(a, scale(v, t))));
  }

  /** Even/odd planar containment handles non-convex trims and inner loops. */
  static function inFace(p:AnchorPoint, face:AnchorFace):Bool {
    var n = face.normal, drop = Math.abs(n.x) > Math.abs(n.y) ? 0 : 1;
    if (Math.abs(n.z) > (drop == 0 ? Math.abs(n.x) : Math.abs(n.y))) drop = 2;
    function u(q:AnchorPoint):Float return drop == 0 ? q.y : q.x;
    function v(q:AnchorPoint):Float return drop == 2 ? q.y : q.z;
    var inside = false, px = u(p), py = v(p);
    for (edge in face.edges) {
      if (pointSegment(p, edge.a, edge.b) <= EPS) return true;
      var ax = u(edge.a), ay = v(edge.a), bx = u(edge.b), by = v(edge.b);
      if ((ay > py) != (by > py) && px < (bx - ax) * (py - ay) / (by - ay) + ax) inside = !inside;
    }
    return inside;
  }

  static function pointFace(p:AnchorPoint, face:AnchorFace):Float {
    var n = face.normal, d = dot(sub(p, face.edges[0].a), n), projected = sub(p, scale(n, d));
    if (inFace(projected, face)) return Math.abs(d);
    var best = Math.POSITIVE_INFINITY;
    for (edge in face.edges) best = Math.min(best, pointSegment(p, edge.a, edge.b));
    return best;
  }

  static function inside(p:AnchorPoint, faces:Array<AnchorFace>):Bool {
    var direction:AnchorPoint = {x: 1, y: 0.3713906763541037, z: 0.198912367379658}, hits:Array<Float> = [];
    for (face in faces) {
      var distance = dot(sub(face.edges[0].a, p), face.normal), denominator = dot(direction, face.normal);
      if (Math.abs(distance) <= EPS && inFace(p, face)) return true;
      if (Math.abs(denominator) <= 1e-12) continue;
      var t = distance / denominator;
      if (t > EPS && inFace(add(p, scale(direction, t)), face)) hits.push(t);
    }
    std.Comparison.sort(hits);
    var count = 0, last = Math.NEGATIVE_INFINITY;
    for (hit in hits) if (hit - last > EPS) {
      count++;
      last = hit;
    }
    return count % 2 == 1;
  }

  static function axialDepth(p:AnchorPoint, axis:AnchorPoint, faces:Array<AnchorFace>):Float {
    var best = Math.POSITIVE_INFINITY;
    for (face in faces) {
      var denominator = dot(axis, face.normal);
      if (Math.abs(denominator) <= 1e-12) continue;
      var t = dot(sub(face.edges[0].a, p), face.normal) / denominator;
      if (t > EPS && t < best && inFace(add(p, scale(axis, t)), face)) best = t;
    }
    return best;
  }

  static function cylinderPoint(p:AnchorPoint, origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float):Float {
    var q = sub(p, origin), z = dot(q, axis), radial = norm(sub(q, scale(axis, z)));
    var dz = z - clamp(z, 0, h), dr = Math.max(0, radial - r);
    return Math.sqrt(dz * dz + dr * dr);
  }

  /** Squared distance to a capped cylinder is convex along a line. Solve its
	 * monotone analytic derivative; this is root finding, not sampled geometry. */
  static function cylinderEdge(edge:AnchorEdge, origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float):Float {
    var v = sub(edge.b, edge.a), vz = dot(v, axis), vr = sub(v, scale(axis, vz));
    function derivative(t:Float):Float {
      var q = sub(add(edge.a,
        scale(v, t)), origin),
        z = dot(q, axis),
        radial = sub(q, scale(axis, z)),
        rho = norm(radial);
      return (z - clamp(z, 0, h)) * vz + (rho > r && rho > 0 ? (rho - r) * dot(radial, vr) / rho : 0);
    }
    var t = 0.0;
    if (derivative(0) >= 0) t = 0;
    else if (derivative(1) <= 0) t = 1;
    else {
      var lo = 0.0, hi = 1.0;
      for (_ in 0...64) {
        var middle = (lo + hi) / 2;
        if (derivative(middle) > 0) hi = middle;
        else lo = middle;
      }
      t = (lo + hi) / 2;
    }
    return cylinderPoint(add(edge.a, scale(v, t)), origin, axis, r, h);
  }

  static function cylinderSupport(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, n:AnchorPoint):AnchorPoint {
    var along = dot(n, axis), radial = sub(n, scale(axis, along)), length = norm(radial);
    return add(add(origin, scale(axis, along > EPS ? h : along < -EPS ? 0 : h / 2)),
      length > EPS ? scale(radial, r / length) : {x: 0, y: 0, z: 0});
  }

  static function cylinderFace(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, face:AnchorFace):Float {
    var n = face.normal,
      d = dot(n, face.edges[0].a),
      low = cylinderSupport(origin, axis, r, h, scale(n, -1)),
      high = cylinderSupport(origin,
        axis,
        r,
        h,
        n),
      a = dot(n,
        low) - d,
      b = dot(n,
        high) - d;
    var best = Math.POSITIVE_INFINITY;
    if (a <= 0 && b >= 0) {
      var witness = Math.abs(b - a) > 1e-14 ? add(low, scale(sub(high, low), -a / (b - a))) : low;
      if (inFace(witness, face)) return 0;
    } else {
      var support = a > 0 ? low : high, signed = a > 0 ? a : b;
      if (inFace(sub(support, scale(n, signed)), face)) return Math.abs(signed);
    }
    for (edge in face.edges) {
      best = Math.min(best, cylinderEdge(edge, origin, axis, r, h));
      if (best <= EPS) return 0;
    }
    return best;
  }

  static function segmentSegment(first:AnchorEdge, second:AnchorEdge):Float {
    var u = sub(first.b,
      first.a),
      v = sub(second.b, second.a),
      w = sub(first.a, second.a),
      a = dot(u, u),
      b = dot(u, v),
      c = dot(v,
        v),
      d = dot(u,
        w),
      e = dot(v,
        w),
      denominator = a * c - b * b;
    var best = Math.min(Math.min(pointSegment(first.a, second.a, second.b), pointSegment(first.b, second.a, second.b)),
      Math.min(pointSegment(second.a, first.a, first.b), pointSegment(second.b, first.a, first.b)));
    if (denominator > 1e-20) {
      var s = (b * e - c * d) / denominator, t = (a * e - b * d) / denominator;
      if (s >= 0 && s <= 1 && t >= 0 && t <= 1) best = Math.min(best,
        norm(sub(add(first.a, scale(u, s)), add(second.a, scale(v, t)))));
    }
    return best;
  }

  static function segmentHitsFace(edge:AnchorEdge, face:AnchorFace):Bool {
    var direction = sub(edge.b, edge.a), denominator = dot(direction, face.normal);
    if (Math.abs(denominator) < 1e-14) return false;
    var t = dot(sub(face.edges[0].a, edge.a), face.normal) / denominator;
    return t >= 0 && t <= 1 && inFace(add(edge.a, scale(direction, t)), face);
  }

  static function hexPoints(frame:AssemblyFrame, acrossFlats:Float, z:Float):Array<AnchorPoint> {
    var radius = acrossFlats / (2 * Math.cos(Math.PI / 6));
    return [for (i in 0...6) vertex(frame,
      radius * Math.cos(Math.PI / 6 + 2 * Math.PI * i / 6),
      radius * Math.sin(Math.PI / 6 + 2 * Math.PI * i / 6),
      z)];
  }

  static function hexFaces(frame:AssemblyFrame, acrossFlats:Float, z0:Float, z1:Float):Array<AnchorFace> {
    var low = hexPoints(frame, acrossFlats, z0), high = hexPoints(frame, acrossFlats, z1);
    function face(points:Array<AnchorPoint>,
        normal:AnchorPoint):AnchorFace return {
          normal: normal,
          edges: [for (i in 0...points.length) {
            a: points[i], b: points[(i + 1) % points.length]
          }]
        };
    var result = [face(low, F.transformVector(frame, 0, 0, -1)), face(high, F.transformVector(frame, 0, 0, 1))];
    for (i in 0...6) {
      var j = (i + 1) % 6, angle = 2 * Math.PI * (i + 1) / 6;
      result.push(face([low[i], low[j], high[j], high[i]],
        F.transformVector(frame, Math.cos(angle), Math.sin(angle), 0)));
    }
    return result;
  }

  static function hexFace(frame:AssemblyFrame, acrossFlats:Float, z0:Float, z1:Float, target:AnchorFace):Float {
    var hull = hexFaces(frame, acrossFlats, z0, z1), best = Math.POSITIVE_INFINITY;
    for (face in hull) for (edge in face.edges) {
      if (segmentHitsFace(edge, target)) return 0;
      best = Math.min(best, pointFace(edge.a, target));
      for (other in target.edges) best = Math.min(best, segmentSegment(edge, other));
    }
    for (edge in target.edges) {
      var p = edge.a;
      if (hull.filter(face -> dot(sub(p, face.edges[0].a), face.normal) > EPS).length == 0) return 0;
      for (face in hull) {
        if (segmentHitsFace(edge, face)) return 0;
        best = Math.min(best, pointFace(p, face));
      }
    }
    return best;
  }

  static function near(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, face:AnchorFace, cover:Float):Bool {
    var end = add(origin, scale(axis, h)),
      low = {
        x: Math.min(origin.x, end.x) - r,
        y: Math.min(origin.y, end.y) - r,
        z: Math.min(origin.z, end.z) - r
      },
      high = {
        x: Math.max(origin.x, end.x) + r,
        y: Math.max(origin.y, end.y) + r,
        z: Math.max(origin.z, end.z) + r
      };
    var minimum = {x: Math.POSITIVE_INFINITY, y: Math.POSITIVE_INFINITY, z: Math.POSITIVE_INFINITY},
      maximum = {
        x: Math.NEGATIVE_INFINITY,
        y: Math.NEGATIVE_INFINITY,
        z: Math.NEGATIVE_INFINITY
      };
    for (edge in face.edges) for (p in [edge.a, edge.b]) {
      minimum.x = Math.min(minimum.x, p.x);
      minimum.y = Math.min(minimum.y, p.y);
      minimum.z = Math.min(minimum.z, p.z);
      maximum.x = Math.max(maximum.x, p.x);
      maximum.y = Math.max(maximum.y, p.y);
      maximum.z = Math.max(maximum.z, p.z);
    }
    var dx = Math.max(0, Math.max(minimum.x - high.x, low.x - maximum.x)),
      dy = Math.max(0,
        Math.max(minimum.y - high.y, low.y - maximum.y)),
      dz = Math.max(0,
        Math.max(minimum.z - high.z, low.z - maximum.z));
    return dx * dx + dy * dy + dz * dz < cover * cover;
  }

  static function accepts(point:InsertBackAnchorChoice,
      screw:InsertAnchorScrew,
      stockZ:Float,
      pose:AssemblyFrame,
      faces:Array<AnchorFace>,
      cover:Float,
      minimumEmbedment:Float):Bool {
    var bearing = F.compose(pose,
      F.translation(point.xMm, point.yMm, stockZ + point.insertionMm - point.lengthMm)),
      origin = vertex(bearing,
        0,
        0,
        0),
      axis = F.transformVector(bearing,
        0,
        0,
        1);
    if (axialDepth(origin, axis, faces) + 1e-7 < minimumEmbedment) return false;
    // The source insert exterior is a box beginning at local Z=0. Its steel
    // occupancy removes the engaged part of the shank from exposed hardware.
    var shankHeight = point.lengthMm - point.insertionMm - stockZ;
    if (shankHeight < 0) throw "Anchor screen has an inverted exposed shank";
    var flangeOrigin = vertex(bearing, 0, 0, -screw.flangeThicknessMm),
      hexOrigin = vertex(bearing,
        0,
        0,
        -screw.headHeightMm);
    for (cylinder in [
      {origin: origin, r: screw.thread.majorDiameter / 2, h: shankHeight},
      {origin: flangeOrigin, r: screw.flangeDiameterMm / 2, h: screw.flangeThicknessMm}
    ]) {
      if (!inside(add(cylinder.origin, scale(axis, cylinder.h / 2)), faces)) return false;
      for (face in faces) if (near(cylinder.origin, axis, cylinder.r, cylinder.h, face, cover)
        && cylinderFace(cylinder.origin,
        axis,
        cylinder.r,
        cylinder.h,
        face) + 1e-7 < cover) return false;
    }
    var hexHeight = screw.headHeightMm - screw.flangeThicknessMm;
    if (!inside(add(hexOrigin, scale(axis, hexHeight / 2)), faces)) return false;
    for (face in faces) if (near(hexOrigin,
      axis, screw.headAcrossFlatsMm / Math.sqrt(3), hexHeight, face, cover) && hexFace(bearing,
      screw.headAcrossFlatsMm,
      -screw.headHeightMm,
      -screw.flangeThicknessMm,
      face) + 1e-7 < cover) return false;
    return true;
  }
}
