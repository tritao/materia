package bimkit.core;

import bimkit.core.PadFooting.ConcreteBox;
import bimkit.core.PolygonRoom.Corner;
import terrainkit.GradeFootprint;
import terrainkit.Terrain.Vertex;

/** Only exposed centrelines bound the raft. Orient each with occupied
    space on the left so the same offset works around courtyards. */
class PolygonMat {
  public final loops:Array<Array<Corner>>;
  public final deck:GradeFootprint;
  public final rim:Null<GradeFootprint>;

  function new(loops:Array<Array<Corner>>, deck:GradeFootprint, rim:Null<GradeFootprint>) {
    this.loops = loops;
    this.deck = deck;
    this.rim = rim;
  }

  public static function outline(rooms:Array<PolygonRoom>):Result<Array<Array<Corner>>, String> {
    final edges:Array<{a:Corner, b:Corner}> = [];
    for (room in rooms) {
      final forward = PolygonRoom.area(room.corners) > 0;
      for (s in room.supports) {
        if (s.peer == "")
          edges.push({a: forward ? s.start : s.end, b: forward ? s.end : s.start});
      }
    }
    function same(a:Corner, b:Corner):Bool return a.x == b.x && a.y == b.y;
    final loops:Array<Array<Corner>> = [];
    while (edges.length > 0) {
      final first = edges[0];
      edges.splice(0, 1);
      final ring = [first.a];
      var p = first.b;
      while (!same(p, first.a)) {
        ring.push(p);
        var i = -1;
        for (k in 0...edges.length) {
          if (same(edges[k].a, p)) {
            i = k;
            break;
          }
        }
        if (i < 0) return Err("Raft perimeter is not closed");
        p = edges[i].b;
        edges.splice(i, 1);
      }
      loops.push(ring);
    }
    return Ok(loops);
  }

  /** Exposed centrelines of every room on a level, polygon rooms first. */
  public static function footprint(level:Storey):Result<Array<Array<Corner>>, String> {
    final loops = try outline(level.polygons);
    for (loop in try level.perimeters()) loops.push([for (p in loop.points) new Corner("", "", p.x, p.y)]);
    return Ok(loops);
  }

  // Reject offsets that collapse a narrow return or join separate rafts.
  // Never send a self-intersecting footprint to CAD or the quantity model.
  public static function offset(loops:Array<Array<Corner>>, distance:Float):Result<Array<Array<Corner>>, String> {
    final result:Array<Array<Corner>> = [];
    for (ring in loops) {
      final points = [for (v in ring) new Vertex(v.x, v.y, 0)];
      final path:Array<Corner> = [];
      for (i in 0...ring.length) {
        final v = GradeFootprint.mitre(points, i, -distance);
        if (!v.x.isFinite() || !v.y.isFinite() || Math.abs(v.x) > 2147483647 || Math.abs(v.y) > 2147483647)
          return Err("Raft offset exceeds coordinate range");
        path.push(new Corner("", "", v.x, v.y));
      }
      if (!PolygonRoom.simple(path) || PolygonRoom.area(path) * PolygonRoom.area(ring) <= 0)
        return Err("Raft offsets intersect. Reduce the projection, edge width or clearance");
      for (i in 0...ring.length) {
        final j = (i + 1) % ring.length, a = path[i], b = path[j];
        if ((b.x - a.x) * (ring[j].x - ring[i].x) + (b.y - a.y) * (ring[j].y - ring[i].y) <= 1e-6)
          return Err("Raft offset collapses an edge");
        for (other in result) {
          for (k in 0...other.length) {
            if (PolygonRoom.intersects(a, b, other[k], other[(k + 1) % other.length]))
              return Err("Raft perimeters intersect");
          }
        }
      }
      result.push(path);
    }
    return Ok(result);
  }

  // Even-odd scan across every loop keeps holes open and yields convex
  // disjoint pours for the CAD and earthwork consumers.
  static function cells(paths:Array<Array<Corner>>):GradeFootprint {
    final shape = new GradeFootprint([for (path in paths) [for (p in path) new Vertex(p.x, p.y, 0)]]);
    var east = shape.west;
    for (edge in shape.edges) east = Math.max(east, edge.a.x);
    return shape.band(true, shape.west, east);
  }

  public static function resolve(level:Storey, margin:Float, width:Float):Result<PolygonMat, String>
    return build(try footprint(level), margin, width);

  static function build(loops:Array<Array<Corner>>, margin:Float, width:Float):Result<PolygonMat, String> {
    final outer = try offset(loops, margin);
    final deck = cells(outer);
    if (deck.areaM2 <= 0) return Err("Raft needs an enclosed area");
    final rim = width == 0 ? null : cells(outer.concat(try offset(loops, margin - width)));
    if (rim != null && rim.areaM2 > deck.areaM2) return Err("Raft edge exceeds footprint");
    return Ok(new PolygonMat(loops, deck, rim));
  }

  public function trench(spec:RaftFoundation.RaftSpec, top:Float,
      clearance:Float):Result<terrainkit.Earthworks.PolygonTrench, String> {
    final dig = clearance == 0 ? this : try build(loops, spec.projection + clearance,
      spec.edgeDrop == 0 ? 0 : spec.edgeWidth + 2 * clearance);
    final seat = top - spec.thickness;
    return Ok(new terrainkit.Earthworks.PolygonTrench(dig.deck, deck, seat, top, rim: dig.rim,
      rimBase: seat - spec.edgeDrop));
  }

  public static function pour(shape:GradeFootprint, base:Float, top:Float, parts:Array<ConcreteBox>):Float {
    for (ring in shape.rings) {
      var w = ring[0].x, e = w, s = ring[0].y, n = s;
      final path:Array<Corner> = [];
      for (p in ring) {
        w = Math.min(w, p.x);
        e = Math.max(e, p.x);
        s = Math.min(s, p.y);
        n = Math.max(n, p.y);
        path.push(new Corner("", "", p.x, p.y));
      }
      parts.push(new ConcreteBox(w, s, base, e, n, top, path));
    }
    return shape.areaM2 * 1e6;
  }

  public static function section(shape:GradeFootprint, x:Bool, at:Float):Array<{left:Float, right:Float}> {
    final hits:Array<Float> = [];
    for (edge in shape.edges) {
      final a = edge.a, b = edge.b;
      final u = x ? a.y : a.x, v = x ? b.y : b.x;
      if ((u > at) == (v > at)) continue;
      final t = (at - u) / (v - u);
      hits.push(x ? a.x + t * (b.x - a.x) : a.y + t * (b.y - a.y));
    }
    hits.sort((a, b) -> std.Comparison.compare(a, b));
    return [for (i in 0...(hits.length >> 1)) if (hits[i * 2 + 1] - hits[i * 2] > 1e-6)
      {left: hits[i * 2], right: hits[i * 2 + 1]}];
  }
}
