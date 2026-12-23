package archkit;

import bimkit.core.Assembly;
import bimkit.core.Building;
import bimkit.core.Layer;
import bimkit.core.Opening;
import bimkit.core.PolygonRoom;
import bimkit.core.PolygonRoom.Corner;
import bimkit.core.PolygonRoom.PolygonPart;
import bimkit.core.Storey;

/** The back edge measures installed length. The two front corners meet
    adjacent boards on the bisector, including at a re-entrant corner. */
private struct Run {
  public final a:Corner;
  public final b:Corner;
  public final nx:Float;
  public final ny:Float;

  public function front(p:Corner, depth:Float, runs:Array<Run>):Corner {
    for (r in runs) {
      final dot = nx * r.nx + ny * r.ny;
      if (Math.abs(dot) > 0.999999) continue;
      if ((Math.abs(p.x - r.a.x) < 1e-6 && Math.abs(p.y - r.a.y) < 1e-6)
        || (Math.abs(p.x - r.b.x) < 1e-6 && Math.abs(p.y - r.b.y) < 1e-6))
        return new Corner("", "", p.x + depth * (nx + r.nx) / (1 + dot), p.y + depth * (ny + r.ny) / (1 + dot));
    }
    return new Corner("", "", p.x + depth * nx, p.y + depth * ny);
  }
}

private struct Gap {
  public final start:Float;
  public final end:Float;
}

internal class Skirting {
  static function gap(gaps:Array<Gap>, o:Opening, at:Float, side:Int, top:Float):Void {
    if (o.kind != "door" && o.sill - o.sillThickness >= top) return;
    final trim = o.trim;
    final extra = trim != null && (side == o.inside ? trim.interior : trim.exterior) != "none" ? trim.overhang(o) : 0.0;
    gaps.push(new Gap(at - extra, at + o.width + extra));
  }

  static function face(runs:Array<Run>, a:Corner, b:Corner, nx:Float, ny:Float, gaps:Array<Gap>):Void {
    final x = b.x - a.x, y = b.y - a.y, length = Math.sqrt(x * x + y * y);
    if (length < 1e-6) return;
    function point(u:Float):Corner return new Corner("", "", a.x + x * u / length, a.y + y * u / length);
    gaps.sort((u, v) -> u.start < v.start ? -1 : u.start > v.start ? 1 : 0);
    var start = 0.0;
    for (g in gaps) {
      if (g.start >= length) break;
      if (g.start > start + 1e-6) runs.push(new Run(point(start), point(g.start), nx, ny));
      start = Math.max(start, g.end);
    }
    if (start < length - 1e-6) runs.push(new Run(point(start), b, nx, ny));
  }

  static function angled(level:Storey, room:PolygonRoom, top:Float, runs:Array<Run>):Void {
    final ring = room.inner, sign = PolygonRoom.area(ring) > 0 ? 1 : -1;
    for (i in 0...ring.length) {
      final a = ring[i], b = ring[(i + 1) % ring.length];
      final dx = b.x - a.x, dy = b.y - a.y, length = Math.sqrt(dx * dx + dy * dy);
      final ux = dx / length, uy = dy / length;
      final gaps:Array<Gap> = [];
      // A shared edge may be physically owned by the other polygon.
      for (peer in level.polygons) for (wall in peer.parts) if (wall.openings.length > 0) {
        final c = room.corners[i];
        if (Math.abs(wall.across(c.x, c.y)) > 1e-6 || Math.abs(wall.ux() * uy - wall.uy() * ux) > 1e-6) continue;
        final forward = wall.ux() * ux + wall.uy() * uy > 0;
        for (o in wall.openings) {
          final p = wall.point(o.along + (forward ? 0 : o.width), 0);
          gap(gaps, o, (p.x - a.x) * ux + (p.y - a.y) * uy, forward ? sign : -sign, top);
        }
      }
      face(runs, a, b, -uy * sign, ux * sign, gaps);
    }
  }

  static function straight(level:Storey, room:bimkit.core.Space, top:Float, runs:Array<Run>):Void {
    // Intersect clear room edges with actual wall faces. Internal seams,
    // open boundaries and the edges of floor voids are not walls.
    final spans = FloorMeasure.room(level, room).parts;
    // At a concave junction the exposed end of the perpendicular wall
    // can continue the run. Clip both long faces and end caps.
    for (w in level.walls) for (p in spans) for (v in [false, true]) for (side in [-1, 1]) {
      final cross = v ? (side > 0 ? w.left() : w.right()) : (side > 0 ? w.top() : w.bottom());
      final edge = v ? (side > 0 ? p.east : p.west) : (side > 0 ? p.south : p.north);
      if (Math.abs(cross - edge) > 1e-6) continue;
      final lo = Math.max(v ? p.south : p.west, v ? w.bottom() : w.left());
      final hi = Math.min(v ? p.north : p.east, v ? w.top() : w.right());
      if (hi <= lo) continue;
      final gaps:Array<Gap> = [];
      if (v == w.vertical) for (o in w.openings) gap(gaps, o, (v ? w.y : w.x) + o.along - lo, side, top);
      if (v) face(runs, new Corner("", "", cross, lo), new Corner("", "", cross, hi), -side, 0, gaps);
      else face(runs, new Corner("", "", lo, cross), new Corner("", "", hi, cross), 0, side, gaps);
    }
  }

  public static function resolve(building:Building, input:BuildingInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (spec in input.level) {
      final found = building.storeys.find(l -> l.id == spec.header.id);
      if (found == null) return Err("Missing skirting level");
      final level:Storey = found;
      function add(id:String, key:String, mm:std.schema.Quantity):Result<Bool, String> {
        final assembly = assemblies.get(key);
        if (assembly == null || assembly.layers.length != 1 || assembly.wallContribution != "")
          return Err('Choose a single-layer skirting assembly for room #$id');
        final height = try Plan.mm(mm, id + ".skirtingHeight", true);
        final floor = building.floorFinishes.get(id), ceiling = building.roomCeilings.get(id);
        final base = floor == null ? 0.0 : floor[0].height;
        final limit = ceiling == null ? level.clearHeight : ceiling[0].bottom - level.elevation;
        if (base + height > limit) return Err('Skirting exceeds the clear height in room #$id');
        final runs:Array<Run> = [];
        final polygon = level.polygons.find(p -> p.id == id);
        final room = level.spaces.find(s -> s.id == id);
        if (polygon != null) angled(level, polygon, base + height, runs);
        else if (room != null) straight(level, room, base + height, runs);
        else return Ok(true);
        final label = polygon?.label ?? room?.label ?? id;
        final depth = assembly.thickness, board = assembly.layers[0];
        // Polygon solids stack vertically. Keep the actual board depth on
        // the part for the material takeoff.
        final solid = new Assembly(key, assembly.label, height, [new Layer(board.id, board.material, height,
          definition: board.definition, origin: board.origin)]);
        final parts:Array<PolygonPart> = [];
        for (r in runs) {
          final a = r.front(r.a, depth, runs), b = r.front(r.b, depth, runs);
          if ((b.x - a.x) * (r.b.x - r.a.x) + (b.y - a.y) * (r.b.y - r.a.y) <= 0)
            return Err('Skirting is too thick for a wall return in room #$id');
          final path = [r.a, r.b, b, a];
          if (PolygonRoom.area(path) < 0) path.reverse();
          parts.push(new PolygonPart(id + ":derived:skirting-" + parts.length, label + " / Skirting", true,
            path, level.elevation + base, height, r.a, r.b, depth, assembly: solid));
        }
        if (parts.length == 0) return Err('No wall faces for skirting in room #$id');
        building.skirtings.set(id, parts);
        return Ok(true);
      }
      for (r in spec.space) if (r.skirtingAssembly != "") _ = try add(try Plan.identity(r.header), r.skirtingAssembly,
        r.skirtingHeight);
      for (r in spec.room) if (r.skirtingAssembly != "") _ = try add(try Plan.identity(r.header), r.skirtingAssembly,
        r.skirtingHeight);
      for (r in spec.polygonRoom) if (r.skirtingAssembly != "") _ = try add(try Plan.identity(r.header),
        r.skirtingAssembly, r.skirtingHeight);
    }
    return Ok(true);
  }
}
