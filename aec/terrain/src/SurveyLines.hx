package materia.terrain;

import materia.terrain.Terrain.SurveyPoint;
import materia.terrain.Terrain.Triangle;
import materia.terrain.Terrain.Vertex;

/** Recover survey segments as mesh edges before clipping the plot.
    The original point array (including off-site controls) stays intact. */
internal class SurveyLines {
  final v:Array<Vertex>;
  final faces:Array<Triangle>;
  final supplied:Bool;
  final index:Map<String, Int> = [];
  final directed:Map<Int, Int> = [];
  final locked:Map<Int, Bool> = [];
  final n:Int;

  public function new(points:Array<SurveyPoint>, vertices:Array<Vertex>, triangles:Array<Triangle>, fixed:Bool) {
    v = vertices;
    n = v.length;
    faces = triangles;
    supplied = fixed;
    for (i in 0...n) index.set(points[i].id, i);
    for (i in 0...faces.length) register(i);
  }

  function register(i:Int):Void {
    final t = faces[i];
    directed.set(t.a * n + t.b, i);
    directed.set(t.b * n + t.c, i);
    directed.set(t.c * n + t.a, i);
  }

  function side(a:Int, b:Int, c:Int):Int {
    final p = v[a];
    final q = v[b];
    final r = v[c];
    final dx = q.x - p.x;
    final dy = q.y - p.y;
    final cross = dx * (r.y - p.y) - dy * (r.x - p.x);
    final tolerance = (Math.abs(dx) + Math.abs(dy)) * 1e-6;
    return if (cross > tolerance) 1 else if (cross < -tolerance) -1 else 0;
  }

  function crosses(a:Int, b:Int, c:Int, d:Int):Bool
    return side(a, b, c) * side(a, b, d) < 0 && side(c, d, a) * side(c, d, b) < 0;

  function edge(a:Int, b:Int):Bool return directed.exists(a * n + b) || directed.exists(b * n + a);
  function key(a:Int, b:Int):Int return a.min(b) * n + a.max(b);

  static function opposite(t:Triangle, a:Int, b:Int):Int
    return if (t.a != a && t.a != b) t.a else if (t.b != a && t.b != b) t.b else t.c;

  /** Flip a crossed diagonal only in a convex pair. Postpone nonconvex
      pairs until a neighbour changes. Never flip a previously fixed edge. */
  function recover(a:Int, b:Int):Result<Bool, String> {
    if (edge(a, b)) return Ok(true);
    if (supplied) return Err("The path must follow supplied mesh edges. Clear faces in Code to retriangulate.");
    var pending:Array<Int> = [];
    for (k in directed.keys()) {
      final i = (k / n).toInt();
      final j = k % n;
      if (i >= j || !crosses(a, b, i, j)) continue;
      if (locked.exists(k)) return Err("Paths cross. Add a shared survey point at the intersection.");
      pending.push(k);
    }
    pending.sort((x, y) -> std.Comparison.compare(x, y));
    final budget = pending.length * 2 + 2;
    for (_ in 0...budget) {
      final next:Array<Int> = [];
      var changed = false;
      for (k in pending) {
        final i = (k / n).toInt();
        final j = k % n;
        final left = directed.get(k);
        final right = directed.get(j * n + i);
        if (left == null || right == null) return Err("Path leaves the triangulated survey");
        final c = opposite(faces[left], i, j);
        final d = opposite(faces[right], j, i);
        if (!crosses(i, j, c, d)) {
          next.push(k);
          continue;
        }
        directed.remove(k);
        directed.remove(j * n + i);
        faces[left] = Triangle(c, d, j);
        faces[right] = Triangle(d, c, i);
        register(left);
        register(right);
        changed = true;
        if (edge(a, b)) return Ok(true);
        if (crosses(a, b, c, d)) next.push(key(c, d));
      }
      if (!changed) break;
      pending = next;
    }
    return Err("Cannot connect survey points. Check for very narrow triangles or missing measurements.");
  }

  // A segment through a measured point must visit that point and use its height.
  public function path(text:String, closed:Bool):Result<Array<Int>, String> {
    final ids:Array<Int> = [];
    for (token in text.trim().split(" ")) {
      if (token != "") {
        final id = index.get(token);
        if (id == null) return Err('Unknown survey point #$token. Update the boundary or breakline first.');
        ids.push(id);
      }
    }
    if (closed && ids.length > 1 && ids[0] == ids[ids.length - 1]) ids.pop();
    if (ids.length < (closed ? 3 : 2)) {
      return Err(closed
        ? "Choose at least three boundary points" : "Choose at least two breakline points");
    }
    final out:Array<Int> = [];
    final count = closed ? ids.length : ids.length - 1;
    for (i in 0...count) {
      final a = ids[i];
      final b = ids[(i + 1) % ids.length];
      if (a == b) return Err("Choose distinct consecutive survey points");
      final p = v[a];
      final dx = v[b].x - p.x;
      final dy = v[b].y - p.y;
      function along(j:Int):Float return dx * (v[j].x - p.x) + dy * (v[j].y - p.y);
      final middle =
        [for (j in 0...n) if (j != a && j != b && side(a, b, j) == 0 && along(j) > 0 && along(j) < along(b)) j];
      middle.sort((s, t) -> std.Comparison.compare(along(s), along(t)));
      out.push(a);
      for (j in middle) out.push(j);
      if (out.length > n) return Err("Repeated points in survey path");
    }
    if (!closed) out.push(ids[ids.length - 1]);
    final seen:Map<Int, Bool> = [];
    for (i in out) {
      if (seen.exists(i)) return Err("A survey path cannot double back or touch itself");
      seen.set(i, true);
    }
    for (i in 0...(closed ? out.length : out.length - 1)) {
      final a = out[i];
      final b = out[(i + 1) % out.length];
      final k = key(a, b);
      if (locked.exists(k)) return Err("The survey paths share an edge");
      _ = try recover(a, b);
      locked.set(k, true);
    }
    return Ok(out);
  }

  function inside(ring:Array<Int>, x:Float, y:Float):Bool {
    var hit = false;
    var a = v[ring[ring.length - 1]];
    for (i in ring) {
      final b = v[i];
      if ((a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)) hit = !hit;
      a = b;
    }
    return hit;
  }

  public function restrict(ring:Array<Int>, holes:Array<Array<Int>>):Result<Array<Triangle>, String> {
    if (ring.length == 0 && holes.length == 0) return Ok(faces);
    final kept:Array<Triangle> = [];
    final edges:Map<Int, Bool> = [];
    for (f in faces) {
      final a = v[f.a];
      final b = v[f.b];
      final c = v[f.c];
      // All ring edges have been recovered, so no triangle straddles a ring.
      final x = (a.x + b.x + c.x) / 3;
      final y = (a.y + b.y + c.y) / 3;
      if ((ring.length > 0 && !inside(ring, x, y)) || holes.exists(h -> inside(h, x, y))) continue;
      kept.push(f);
      edges.set(key(f.a, f.b), true);
      edges.set(key(f.b, f.c), true);
      edges.set(key(f.c, f.a), true);
    }
    if (kept.length == 0) return Err("The site boundary must enclose a surveyed area");
    for (k in locked.keys()) {
      if (!edges.exists(k))
        return Err("Keep survey paths inside the boundary and outside exclusions");
    }
    return Ok(kept);
  }
}
