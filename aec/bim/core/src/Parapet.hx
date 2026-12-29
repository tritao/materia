package materia.bim.core;

import materia.bim.core.RoofSurface.RoofVertex;

struct ParapetEdge {
  public final name:String;
  public final a:RoofVertex;
  public final b:RoofVertex;
}

/** Full straight runs of an orthogonal flat roof, including courtyard edges. */
struct Parapet {
  public final layer:Layer;
  public final height:Int;
  public final open:Array<String>;

  public static function edges(surface:RoofSurface):Array<ParapetEdge> {
    final boundary = surface.edges.filter(e -> e.kind == Perimeter);
    final v = surface.vertices;
    function direction(a:Int, b:Int):String {
      final p = v[a];
      final q = v[b];
      return if (p.x == q.x)(if (p.y < q.y) "east" else "west") else if (p.x < q.x) "south" else "north";
    }
    final result:Array<ParapetEdge> = [];
    for (side in ["south", "east", "north", "west"]) {
      final runs:Array<ParapetEdge> = [];
      for (e in boundary) {
        if (direction(e.a, e.b) != side || boundary.exists(k -> k.b == e.a && direction(k.a, k.b) == side)) continue;
        var last = e.b;
        for (_ in 0...boundary.length) {
          final next = boundary.find(k -> k.a == last && direction(k.a, k.b) == side);
          if (next == null) break;
          last = next.b;
        }
        runs.push(ParapetEdge(side, v[e.a], v[last]));
      }
      final horizontal = side == "north" || side == "south";
      runs.sort((p, q) -> {
        final order = std.Comparison.compare(horizontal ? p.a.x : p.a.y, horizontal ? q.a.x : q.a.y);
        return order == 0 ? std.Comparison.compare(horizontal ? p.a.y : p.a.x, horizontal ? q.a.y : q.a.x) : order;
      });
      for (i in 0...runs.length) result.push(ParapetEdge(i == 0 ? side : side + '${i+1}', runs[i].a, runs[i].b));
    }
    return result;
  }

  public function build(id:String, surface:RoofSurface, z:Float, openings:Array<RoofOpening>,
      runs:Array<RoofDrainage.GutterRun>, drainage:Null<RoofDrainage>):Result<RoofTrim, String> {
    final t = layer.thickness;
    if (t <= 0 || height <= 0 || z + height > 2147483647.0) return Err("Invalid parapet dimensions");
    final all = edges(surface);
    for (name in open) {
      if (!all.exists(e -> e.name == name)) return Err('Unknown parapet edge "$name"');
    }
    final active = all.filter(e -> !open.contains(e.name));
    if (active.length == 0) return Err("Disable the parapet to leave all edges open");
    final roof = RoofPanels([for (face in surface.faces) [for (i in face) surface.vertices[i]]]);
    final faces:Array<Array<RoofVertex>> = [];
    final footprints:Array<Array<RoofVertex>> = [];
    final notched:Array<RoofTrim.RoofPrism> = [];
    for (edge in active) {
      final a = edge.a;
      final b = edge.b;
      final length = Math.abs(b.x - a.x) + Math.abs(b.y - a.y);
      final dx = (b.x - a.x) / length;
      final dy = (b.y - a.y) / length;
      // Horizontal runs own convex corners and fill the inside of re-entrant corners.
      function inset(other:Null<ParapetEdge>, start:Bool):Float {
        if (other == null) return 0;
        final turn = (start ? -1 : 1) * (dx * (other.b.y - other.a.y) - dy * (other.b.x - other.a.x));
        return if (turn > 0)(if (dx == 0) t else 0) else if (dx == 0) 0 else -t;
      }
      final first = inset(active.find(k -> k.b == a), true);
      final last = length - inset(active.find(k -> k.a == b), false);
      if (last <= first) return Err("Parapet too thick for roof return");
      function point(u:Float, d:Float):RoofVertex return {x: a.x + dx * u - dy * d, y: a.y + dy * u + dx * d, z: z};
      final face = [point(first, 0), point(last, 0), point(last, t), point(first, t)];
      final x = Math.min(face[0].x, face[2].x);
      final y = Math.min(face[0].y, face[2].y);
      final right = Math.max(face[0].x, face[2].x);
      final north = Math.max(face[0].y, face[2].y);
      if (roof.band(true, x, right).band(false, y, north).area < (last - first) * t - 0.001)
        return Err("Parapet extends beyond the roof");
      for (f in footprints) {
        if (Math.min(f[0].x, f[2].x) < right && Math.max(f[0].x, f[2].x) > x
          && Math.min(f[0].y, f[2].y) < north && Math.max(f[0].y, f[2].y) > y) {
          return Err("Parapets overlap on a narrow roof");
        }
      }
      footprints.push(face);
      final strip = RoofOpening(id, 0, 0, 0, 0, face);
      for (cut in openings) {
        if (strip.overlaps(cut)) return Err('Parapet meets roof opening #${cut.id}');
      }
      final run = runs.find(r -> r.edge == edge.name);
      final at = run?.outlet;
      if (at == null || drainage == null) {
        faces.push(face);
        continue;
      }
      // Extrude the whole elevation across its thickness so the lintel and
      // jambs have no internal faces or artificial joints above the opening.
      final left = dx == 0 ? y : x;
      final end = dx == 0 ? north : right;
      final l = at - drainage.width / 2;
      final h = at + drainage.width / 2;
      if (l <= left || h >= end) return Err("Scupper crosses a parapet corner");
      final head = z + drainage.depth;
      final top = z + height;
      notched.push(RoofTrim.RoofPrism(dx == 0, dx == 0 ? x : y, dx == 0 ? right : north,
        [
          {u: left, z: z},
          {u: l, z: z},
          {u: l, z: head},
          {u: h, z: head},
          {u: h, z: z},
          {u: end, z: z},
          {u: end, z: top},
          {u: left, z: top}
        ]));
    }
    return Ok(RoofTrim(id + ":derived:parapet", "Parapet", layer, RoofPanels(faces), height, notched));
  }
}
