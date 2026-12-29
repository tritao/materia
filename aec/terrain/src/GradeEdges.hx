package materia.terrain;

import materia.terrain.Grading.Patch;
import materia.terrain.Terrain.Segment;
import materia.terrain.Terrain.Vertex;

private struct Span {
  public final start:Float;
  public final end:Float;
  public final a:Vertex;
  public final b:Vertex;

  public function point(u:Float):Vertex {
    final t = (u - start) / (end - start);
    return Vertex(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z));
  }
}

private class Seam {
  public final forward:Array<Span> = [];
  public final back:Array<Span> = [];
  public function new() {}
}

/** Match both sides of each interior grid line, even when clipped at
    different triangle or grade intersections. Never close a survey hole. */
internal class GradeEdges {
  final seams:Map<Int, Seam> = [];
  final trenches:Array<GradeFootprint>;
  final trenchOffsets:Array<Int> = [];
  final trenchEdgeTotal:Int;
  final channel:Null<GradeFootprint>;

  public function new(final work:Earthworks, final spec:Grading, ?trenches:Array<GradeFootprint>,
      ?channel:GradeFootprint) {
    this.channel = channel;
    this.trenches = trenches ?? [];
    var total = 0;
    for (t in this.trenches) {
      trenchOffsets.push(total);
      total += t.edges.length;
    }
    trenchEdgeTotal = total;
  }

  // Project coincident spans onto a common axis for each polygon edge.
  // Clip extensions to the finite edge before matching the two sides.
  function polygonSpan(p:Vertex, q:Vertex, part:Patch, shape:GradeFootprint, keyBase:Int, sign:Int):Bool {
    var matched = false;
    for (i in 0...shape.edges.length) {
      final e = shape.edges[i];
      final dx = e.b.x - e.a.x;
      final dy = e.b.y - e.a.y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (Math.abs((p.x - e.a.x) * dy - (p.y - e.a.y) * dx) > len * 1e-6
        || Math.abs((q.x - e.a.x) * dy - (q.y - e.a.y) * dx) > len * 1e-6) {
        continue;
      }
      final u = ((p.x - e.a.x) * dx + (p.y - e.a.y) * dy) / len;
      final v = ((q.x - e.a.x) * dx + (q.y - e.a.y) * dy) / len;
      final l = Math.max(0, Math.min(u, v));
      final r = Math.min(len, Math.max(u, v));
      if (r - l < 1e-7) continue;
      // Negative polygon keys join trench faces without generating platform
      // outlines or retaining walls on the seams between adjacent strips.
      final key = keyBase + sign * i;
      var seam = seams.get(key);
      if (seam == null) {
        seam = Seam();
        seams.set(key, seam);
      }
      final a = Vertex(p.x, p.y, part.plane.value(p));
      final b = Vertex(q.x, q.y, part.plane.value(q));
      final span = Span(u, v, a, b);
      (u < v ? seam.forward : seam.back).push(Span(l, r, span.point(l), span.point(r)));
      matched = true;
    }
    return matched;
  }

  public function collect(part:Patch, xs:Array<Float>, ys:Array<Float>, i:Int, j:Int, others:Array<GradeEdges>):Void {
    var p = part.poly[part.poly.length - 1];
    for (q in part.poly) {
      if (spec.bounded && spec.footprint != null && polygonSpan(p, q, part, spec.footprint, 100001, 1)) {
        p = q;
        continue;
      }
      var matched = false;
      for (other in others) {
        final shape = other.spec.footprint;
        if (shape != null && other.polygonSpan(p, q, part, shape, 100001, 1)) {
          matched = true;
          break;
        }
      }
      if (!matched) {
        for (ti in 0...trenches.length) {
          if (polygonSpan(p, q, part, trenches[ti], -100001 - trenchOffsets[ti], -1)) {
            matched = true;
            break;
          }
        }
      }
      if (matched) {
        p = q;
        continue;
      }
      final vertical = p.x == q.x;
      final k = if (vertical)(if (p.x == xs[i]) i else if (p.x == xs[i + 1]) i + 1 else -1) else if (p.y != q.y)
        -1 else if (p.y == ys[j]) j else if (p.y == ys[j + 1]) j + 1 else -1;
      final u = vertical ? p.y : p.x;
      final v = vertical ? q.y : q.x;
      if (k > 0 && k + 1 < (vertical ? xs.length : ys.length) && Math.abs(u - v) > 1e-7) {
        final key = vertical ? k : -k;
        var seam = seams.get(key);
        if (seam == null) {
          seam = Seam();
          seams.set(key, seam);
        }
        final a = Vertex(p.x, p.y, part.plane.value(p));
        final b = Vertex(q.x, q.y, part.plane.value(q));
        if (u < v) seam.forward.push(Span(u, v, a, b));
        else seam.back.push(Span(v, u, b, a));
      } else if (channel != null) polygonSpan(p, q, part, channel, -100001 - trenchEdgeTotal, -1);
      p = q;
    }
  }

  public function finish():Void {
    for (key => seam in seams) {
      function order(a:Span, b:Span):Int return std.Comparison.compare(a.start, b.start);
      seam.forward.sort(order);
      seam.back.sort(order);
      var i = 0;
      var j = 0;
      while (i < seam.forward.length && j < seam.back.length) {
        final a = seam.forward[i];
        final b = seam.back[j];
        final l = Math.max(a.start, b.start);
        final r = Math.min(a.end, b.end);
        if (r - l > 1e-7) join(a.point(l), a.point(r), b.point(l), b.point(r), key > 100000 ? key - 100001 : -1);
        if (a.end <= b.end) i++;
        if (b.end <= a.end) j++;
      }
    }
  }

  function join(a:Vertex, b:Vertex, c:Vertex, d:Vertex, polygon:Int):Void {
    final u = a.z - c.z;
    final v = b.z - d.z;
    final g = spec;
    final x = (a.x + b.x) / 2;
    final y = (a.y + b.y) / 2;
    final perimeter = polygon >= 0 || (g.bounded && g.footprint == null
      && (((x == g.west || x == g.east()) && y >= g.south && y <= g.north())
      || ((y == g.south || y == g.north()) && x >= g.west && x <= g.east())));
    if (Math.abs(u) < 1e-6 && Math.abs(v) < 1e-6) {
      if (perimeter) work.edges.push(Segment(a, b));
      return;
    }
    if (u * v < 0 && Math.min(Math.abs(u), Math.abs(v)) > 1e-7) {
      final t = u / (u - v);
      final m = Vertex(a.x + t * (b.x - a.x), a.y + t * (b.y - a.y), a.z + t * (b.z - a.z));
      join(a, m, c, m, polygon);
      join(m, b, m, d, polygon);
      return;
    }
    if (u + v < 0) {
      join(d, c, b, a, polygon);
      return;
    }
    work.edges.push(Segment(a, b));
    if (u > 1e-7) work.triangle(a, c, d);
    if (v > 1e-7) work.triangle(a, d, b);
    final mode = polygon >= 0 && g.footprint != null ? g.footprint.treatment(polygon, g.edge) : g.edge;
    if (perimeter && mode == "retained") work.wall(a, b, c, d, g, polygon);
  }
}
