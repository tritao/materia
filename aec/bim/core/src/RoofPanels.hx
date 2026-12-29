package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofSurface.RoofVertex;

/** Convex, counterclockwise patches of a piecewise planar height field. */
class RoofPanels {
  public final faces:Array<Array<RoofVertex>> = [];
  public private(set) var area:Float = 0;
  public private(set) var peak:Float = Math.NEGATIVE_INFINITY;

  public function new(polygons:Array<Array<RoofVertex>>) {
    for (polygon in polygons) {
      final face:Array<RoofVertex> = [];
      var last = polygon[polygon.length - 1];
      for (p in polygon) {
        if (p.x != last.x || p.y != last.y) face.push(p);
        last = p;
      }
      if (face.length < 3) continue;
      var sum = 0.0;
      for (i in 2...face.length) sum += triangle(face[0], face[i - 1], face[i]);
      if (sum <= 0) continue;
      area += sum;
      faces.push(face);
      for (p in face) peak = Math.max(peak, p.z);
    }
  }

  static function triangle(a:RoofVertex, b:RoofVertex, c:RoofVertex):Float
    return ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)) / 2;

  public function volumeAbove(base:Float):Float {
    var total = 0.0;
    for (face in faces) {
      for (i in 2...face.length) {
        final a = face[0];
        final b = face[i - 1];
        final c = face[i];
        total += triangle(a, b, c) * ((a.z - base) + (b.z - base) + (c.z - base)) / 3;
      }
    }
    return total;
  }

  public function key(x:Float, y:Float, z:Float):String
    return [for (face in faces) [for (p in face)(p.x - x) + "," + (p.y - y) + "," + (p.z - z)].join("/")].join(";");

  static function clip(face:Array<RoofVertex>, horizontal:Bool, bound:Float, above:Bool):Array<RoofVertex> {
    final result:Array<RoofVertex> = [];
    if (face.length == 0) return result;
    var a = face[face.length - 1];
    for (b in face) {
      final u = horizontal ? a.x : a.y;
      final v = horizontal ? b.x : b.y;
      if ((u < bound && v > bound) || (u > bound && v < bound)) {
        final t = (bound - u) / (v - u);
        result.push({
          x: horizontal ? bound : a.x + t * (b.x - a.x),
          y: horizontal ? a.y + t * (b.y - a.y) : bound,
          z: a.z + t * (b.z - a.z)
        });
      }
      if (above ? v >= bound : v <= bound) result.push(b);
      a = b;
    }
    return result;
  }

  public function band(acrossX:Bool, low:Float, high:Float):RoofPanels {
    final parts:Array<Array<RoofVertex>> = [];
    for (face in faces) {
      final strip = clip(clip(face, acrossX, low, true), acrossX, high, false);
      if (strip.length >= 3) parts.push(strip);
    }
    return RoofPanels(parts);
  }

  public function over(w:Wall):RoofPanels {
    final parts:Array<Array<RoofVertex>> = [];
    for (face in faces) {
      final strip = clip(clip(face, true, w.left(), true), true, w.right(), false);
      final panel = clip(clip(strip, false, w.bottom(), true), false, w.top(), false);
      if (panel.length >= 3) parts.push(panel);
    }
    return RoofPanels(parts);
  }

  /** Return distinct connected spans, including the two sides of a courtyard.
      With no offset, project the skyline. For an elevation's underside,
      choose the nearest edge in plan so a distant slope cannot hide a gable. */
  public function profiles(alongX:Bool, ?offset:Float, upper:Bool = true,
      fromHigh:Bool = false):Array<Array<ProfilePoint>> {
    final segments:Array<{a:ProfilePoint, b:ProfilePoint, near:Float, far:Float}> = [];
    final breaks:Array<Float> = [];
    function add(a:ProfilePoint, b:ProfilePoint, u:Float = 0, v:Float = 0):Void {
      if (a.u == b.u) return;
      segments.push(a.u < b.u ? {a: a, b: b, near: u, far: v} : {a: b, b: a, near: v, far: u});
      breaks.push(a.u);
      breaks.push(b.u);
    }
    for (face in faces) {
      var a = face[face.length - 1];
      final hits:Array<ProfilePoint> = [];
      for (b in face) {
        final l = alongX ? a.x : a.y;
        final r = alongX ? b.x : b.y;
        final u = alongX ? a.y : a.x;
        final v = alongX ? b.y : b.x;
        if (offset == null) add({u: l, z: a.z}, {u: r, z: b.z}, u, v);
        else if (u != v && offset >= Math.min(u, v) && offset < Math.max(u, v)) {
          final t = (offset - u) / (v - u);
          hits.push({u: l + t * (r - l), z: a.z + t * (b.z - a.z)});
        }
        a = b;
      }
      if (hits.length == 2) add(hits[0], hits[1]);
    }
    function at(a:ProfilePoint, b:ProfilePoint, x:Float):Float return a.z + (x - a.u) / (b.u - a.u) * (b.z - a.z);
    if (offset == null && upper) {
      for (i in 0...segments.length) {
        for (j in 0...i) {
          final p = segments[i];
          final q = segments[j];
          final l = Math.max(p.a.u, q.a.u);
          final r = Math.min(p.b.u, q.b.u);
          if (r <= l) continue;
          final f = at(p.a, p.b, l) - at(q.a, q.b, l);
          final g = at(p.a, p.b, r) - at(q.a, q.b, r);
          if (f * g < 0) breaks.push(l + (r - l) * f / (f - g));
        }
      }
    }
    breaks.sort((a, b) -> std.Comparison.compare(a, b));
    final paths:Array<Array<ProfilePoint>> = [];
    var path:Array<ProfilePoint> = [];
    for (i in 1...breaks.length) {
      final l = breaks[i - 1];
      final r = breaks[i];
      if (r - l < 1e-7) continue;
      var z = Math.NEGATIVE_INFINITY;
      var start = 0.0;
      var end = 0.0;
      for (s in segments) {
        if (s.a.u <= l && s.b.u >= r) {
          final mid = (l + r) / 2;
          final h = if (upper) at(s.a, s.b,
            mid) else (if (fromHigh) 1 else -1) * (s.near + (s.far - s.near) * (mid - s.a.u) / (s.b.u - s.a.u));
          if (h > z) {
            z = h;
            start = at(s.a, s.b, l);
            end = at(s.a, s.b, r);
          }
        }
      }
      if (!Math.isFinite(z)) continue;
      if (path.length == 0 || l - path[path.length - 1].u > 1e-7) {
        path = [];
        paths.push(path);
      }
      if (path.length == 0 || Math.abs(path[path.length - 1].z - start) > 1e-7) path.push({u: l, z: start});
      path.push({u: r, z: end});
    }
    return paths;
  }
}
