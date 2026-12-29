package materia.bim.core;

import materia.bim.core.Roof.ProfilePoint;
import materia.bim.core.RoofSurface.RoofVertex;

typedef HostPlane = {z:Float, dx:Float, dy:Float}

/** Convex plan cut shared by CAD, drawing sections and quantities. */
struct RoofOpening {
  public final id:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;

  // An empty outline denotes the nominal rectangle. Joined dormers supply
  // a CCW cut polygon and a separate clearance envelope for projecting trim.
  public final outline:Array<RoofVertex> = [];
  public final clearance:Array<RoofVertex> = [];
  public final round:Bool = false;

  public function polygon():Array<RoofVertex> {
    if (outline.length > 0) return outline;
    if (round) {
      return [for (i in 0...64) {
        final a = i * Math.PI / 32;
        {
          x: x + width / 2 * Math.cos(a), y: y + width / 2 * Math.sin(a), z: 0.0
        };
      }];
    }
    final l = x - width / 2;
    final h = x + width / 2;
    final b = y - depth / 2;
    final n = y + depth / 2;
    return [{x: l, y: b, z: 0.0}, {x: h, y: b, z: 0.0}, {x: h, y: n, z: 0.0}, {x: l, y: n, z: 0.0}];
  }
  function bounds(horizontal:Bool, high:Bool):Float {
    var value = high ? Math.NEGATIVE_INFINITY : Math.POSITIVE_INFINITY;
    for (p in polygon()) {
      final u = horizontal ? p.x : p.y;
      value = high ? Math.max(value, u) : Math.min(value, u);
    }
    return value;
  }
  public function left():Float return bounds(true, false);
  public function right():Float return bounds(true, true);
  public function south():Float return bounds(false, false);
  public function north():Float return bounds(false, true);
  public function area():Float return if (round) Math.PI * (width / 2) * (width / 2) else if (outline.length == 0)
    width * 1.0 * depth else RoofPanels([outline]).area;
  public function envelope():Array<RoofVertex> return clearance.length == 0 ? polygon() : clearance;

  static function side(a:RoofVertex, b:RoofVertex, u:Float, v:Float):Float
    return (b.x - a.x) * (v - a.y) - (b.y - a.y) * (u - a.x);

  public function contains(u:Float, v:Float):Bool {
    if (round) return (u - x) * (u - x) + (v - y) * (v - y) <= (width / 2) * (width / 2);
    final points = polygon();
    var a = points[points.length - 1];
    for (b in points) {
      if (side(a, b, u, v) < 0) return false;
      a = b;
    }
    return true;
  }

  static function separated(one:Array<RoofVertex>, two:Array<RoofVertex>):Bool {
    var a = one[one.length - 1];
    for (b in one) {
      if (!two.exists(p -> side(a, b, p.x, p.y) >= -1e-6)) return true;
      a = b;
    }
    return false;
  }

  public function overlaps(other:RoofOpening):Bool {
    final a = envelope();
    final b = other.envelope();
    return !separated(a, b) && !separated(b, a);
  }

  // Clip a fold or perimeter segment against every inward half-plane.
  function crosses(points:Array<RoofVertex>, p:RoofVertex, q:RoofVertex):Bool {
    var lo = 0.0;
    var hi = 1.0;
    var a = points[points.length - 1];
    for (b in points) {
      final l = side(a, b, p.x, p.y);
      final h = side(a, b, q.x, q.y);
      if (l < 0 && h < 0) return false;
      if (l < 0) lo = Math.max(lo, l / (l - h));
      if (h < 0) hi = Math.min(hi, l / (l - h));
      if (lo > hi) return false;
      a = b;
    }
    return true;
  }

  public function validate(surface:RoofSurface):Result<Void, String> {
    final points = envelope();
    for (edge in surface.edges) {
      if (edge.kind != Seam
        && crosses(points, surface.vertices[edge.a], surface.vertices[edge.b])) {
        return Err('Keep opening #$id and its trim on one roof slope, clear of folds and edges');
      }
    }
    return Ok();
  }

  public static function plane(surface:RoofSurface, x:Int, y:Int):Result<HostPlane, String> {
    for (face in surface.faces) {
      final points = surface.vertices;
      var a = points[face[face.length - 1]];
      var inside = false;
      for (index in face) {
        final b = points[index];
        if ((a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) inside = !inside;
        a = b;
      }
      if (!inside) continue;
      final p = points[face[0]];
      for (i in 2...face.length) {
        final q = points[face[i - 1]];
        final r = points[face[i]];
        final det = (q.x - p.x) * (r.y - p.y) - (r.x - p.x) * (q.y - p.y);
        if (Math.abs(det) < 1e-8) continue;
        final dx = ((q.z - p.z) * (r.y - p.y) - (r.z - p.z) * (q.y - p.y)) / det;
        final dy = ((q.x - p.x) * (r.z - p.z) - (r.x - p.x) * (q.z - p.z)) / det;
        return Ok({z: p.z + (x - p.x) * dx + (y - p.y) * dy, dx: dx, dy: dy});
      }
    }
    return Err("Place the opening on the roof");
  }

  public function cut(paths:Array<Array<ProfilePoint>>, alongX:Bool, offset:Float):Array<Array<ProfilePoint>> {
    var l:Float;
    var h:Float;
    if (round) {
      final delta = offset - (alongX ? y : x);
      final chord = (width / 2) * (width / 2) - delta * delta;
      if (chord <= 0) return paths;
      final half = Math.sqrt(chord);
      l = (alongX ? x : y) - half;
      h = l + 2 * half;
    } else {
      final spans = RoofPanels([polygon()]).profiles(alongX, offset);
      if (spans.length == 0) return paths;
      final span = spans[0];
      l = span[0].u;
      h = span[span.length - 1].u;
    }
    final result:Array<Array<ProfilePoint>> = [];
    for (path in paths) {
      final before:Array<ProfilePoint> = [];
      final after:Array<ProfilePoint> = [];
      var a = path[0];
      for (b in path) {
        function at(u:Float):ProfilePoint return {u: u, z: a.z + (u - a.u) * (b.z - a.z) / (b.u - a.u)};
        if (b.u <= l) before.push(b);
        if (a.u < l && b.u > l) before.push(at(l));
        if (a.u < h && b.u > h) after.push(at(h));
        if (b.u >= h) after.push(b);
        a = b;
      }
      if (before.length > 1) result.push(before);
      if (after.length > 1) result.push(after);
    }
    return result;
  }
}
