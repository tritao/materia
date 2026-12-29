package materia.arch;

import materia.bim.core.Opening;
import materia.bim.core.PolygonRoom;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.Storey;

/** The back edge measures installed length. The two front corners meet
    adjacent boards on the bisector, including at a re-entrant corner. */
internal struct Run {
  public final a:Corner;
  public final b:Corner;
  public final nx:Float;
  public final ny:Float;
  public final bottom:Float;
  public final top:Float;

  public function front(p:Corner, depth:Float, runs:Array<Run>):Corner {
    for (r in runs) {
      if (r.top <= bottom || r.bottom >= top) continue;
      final dot = nx * r.nx + ny * r.ny;
      if (Math.abs(dot) > 0.999999) continue;
      if ((Math.abs(p.x - r.a.x) < 1e-6 && Math.abs(p.y - r.a.y) < 1e-6)
        || (Math.abs(p.x - r.b.x) < 1e-6 && Math.abs(p.y - r.b.y) < 1e-6)) {
        return Corner("", "", p.x + depth * (nx + r.nx) / (1 + dot), p.y + depth * (ny + r.ny) / (1 + dot));
      }
    }
    return Corner("", "", p.x + depth * nx, p.y + depth * ny);
  }
}

private struct Gap {
  public final start:Float;
  public final end:Float;
  public final bottom:Float;
  public final top:Float;
}

private typedef FaceSpan = {
  final a:Corner;
  final b:Corner;
  final nx:Float;
  final ny:Float;
}

internal class RoomFaces {
  static function gap(gaps:Array<Gap>, o:Opening, at:Float, side:Int, top:Float, bottom:Null<Float>):Void {
    if (bottom != null) {
      final low = Math.max(bottom, o.cutBase());
      final high = Math.min(top, o.sill + o.height);
      if (high > low) gaps.push(Gap(at, at + o.width, low, high));
      return;
    }
    if (o.kind != "door" && o.sill - o.sillThickness >= top) return;
    final trim = o.trim;
    final extra = if (trim != null && (if (side == o.inside) trim.interior else trim.exterior) != "none")
      trim.overhang(o) else 0.0;
    gaps.push(Gap(at - extra, at + o.width + extra, 0, top));
  }

  static function face(runs:Array<Run>, span:FaceSpan, gaps:Array<Gap>, bottom:Float, top:Float):Void {
    final a = span.a;
    final b = span.b;
    final nx = span.nx;
    final ny = span.ny;
    final x = b.x - a.x;
    final y = b.y - a.y;
    final length = Math.sqrt(x * x + y * y);
    if (length < 1e-6) return;
    function point(u:Float):Corner return Corner("", "", a.x + x * u / length, a.y + y * u / length);
    gaps.sort((u, v) -> std.Comparison.compare(u.start, v.start));
    // Split only this face at opening heads and sills. Union overlapping cuts in each band.
    final heights = [bottom, top];
    for (g in gaps) {
      if (g.end > 0 && g.start < length) {
        if (!heights.contains(g.bottom)) heights.push(g.bottom);
        if (!heights.contains(g.top)) heights.push(g.top);
      }
    }
    heights.sort((u, v) -> std.Comparison.compare(u, v));
    for (i in 1...heights.length) {
      final low = heights[i - 1];
      final high = heights[i];
      var start = 0.0;
      for (g in gaps) {
        if (g.start >= length) break;
        if (g.bottom >= high || g.top <= low) continue;
        if (g.start > start + 1e-6) runs.push(Run(point(start), point(g.start), nx, ny, low, high));
        start = Math.max(start, g.end);
      }
      if (start < length - 1e-6) runs.push(Run(point(start), b, nx, ny, low, high));
    }
  }

  static function angled(level:Storey, room:PolygonRoom, top:Float, bottom:Null<Float>, runs:Array<Run>):Void {
    final ring = room.inner;
    final sign = PolygonRoom.area(ring) > 0 ? 1 : -1;
    for (i in 0...ring.length) {
      final a = ring[i];
      final b = ring[(i + 1) % ring.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final length = Math.sqrt(dx * dx + dy * dy);
      final ux = dx / length;
      final uy = dy / length;
      final gaps:Array<Gap> = [];
      // A shared edge may be physically owned by the other polygon.
      for (peer in level.polygons) {
        for (wall in peer.parts) {
          if (wall.openings.length > 0) {
            final c = room.corners[i];
            if (Math.abs(wall.across(c.x, c.y)) > 1e-6 || Math.abs(wall.ux() * uy - wall.uy() * ux) > 1e-6) continue;
            final forward = wall.ux() * ux + wall.uy() * uy > 0;
            for (o in wall.openings) {
              final p = wall.point(o.along + (forward ? 0 : o.width), 0);
              gap(gaps, o, (p.x - a.x) * ux + (p.y - a.y) * uy, forward ? sign : -sign, top, bottom);
            }
          }
        }
      }
      face(runs, {a: a, b: b, nx: -uy * sign, ny: ux * sign}, gaps, bottom ?? 0, top);
    }
  }

  static function straight(level:Storey, room:materia.bim.core.Space, top:Float, bottom:Null<Float>,
      runs:Array<Run>):Void {
    // Intersect clear room edges with actual wall faces. Internal seams,
    // open boundaries and the edges of floor voids are not walls.
    final spans = FloorMeasure.room(level, room).parts;
    // At a concave junction the exposed end of the perpendicular wall
    // can continue the run. Clip both long faces and end caps.
    for (w in level.walls) {
      for (p in spans) {
        for (v in [false, true]) {
          for (side in [-1, 1]) {
            final cross = if (v)(if (side > 0) w.left() else w.right()) else if (side > 0) w.top() else w.bottom();
            final edge = if (v)(if (side > 0) p.east else p.west) else if (side > 0) p.south else p.north;
            if (Math.abs(cross - edge) > 1e-6) continue;
            final lo = Math.max(v ? p.south : p.west, v ? w.bottom() : w.left());
            final hi = Math.min(v ? p.north : p.east, v ? w.top() : w.right());
            if (hi <= lo) continue;
            final gaps:Array<Gap> = [];
            if (v == w.vertical) {
              for (o in w.openings) gap(gaps, o, (v ? w.y : w.x) + o.along - lo, side, top, bottom);
            }
            if (v) {
              face(runs, {a: Corner("", "", cross, lo), b: Corner("", "", cross, hi), nx: -side, ny: 0}, gaps,
                bottom ?? 0, top);
            } else {
              face(runs, {a: Corner("", "", lo, cross), b: Corner("", "", hi, cross), nx: 0, ny: side}, gaps,
                bottom ?? 0, top);
            }
          }
        }
      }
    }
  }

  /** A null bottom selects skirting cut rules, including side-specific casings. */
  public static function collect(level:Storey, id:String, top:Float, ?bottom:Float):Array<Run> {
    final runs:Array<Run> = [];
    final polygon = level.polygons.find(p -> p.id == id);
    final room = level.spaces.find(s -> s.id == id);
    if (polygon != null) angled(level, polygon, top, bottom, runs);
    else if (room != null) straight(level, room, top, bottom, runs);
    return runs;
  }
}
