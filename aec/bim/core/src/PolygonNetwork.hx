package materia.bim.core;

import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.PolygonRoom.PolygonPart;

private class Node {
  public final rays:Array<Ray> = [];
  public var outside:Corner;
  public function new(public final p:Corner) {
    outside = p;
  }
}

private class Ray {
  public final from:Node;
  public final to:Node;
  public final x:Float;
  public final y:Float;
  public final angle:Float;
  public final owner:String;
  public var bearing = "auto";
  public var peer = "";
  public var left = "";
  public var right = "";
  public var l:Corner;
  public var r:Corner;
  public function new(a:Node, b:Node, id:String) {
    from = a;
    to = b;
    owner = id;
    l = a.p;
    r = a.p;
    final dx = b.p.x - a.p.x;
    final dy = b.p.y - a.p.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    x = dx / length;
    y = dy / length;
    angle = Math.atan2(y, x);
  }
  public function shared():Bool return left != "" && right != "";
}

private typedef Span = {a:Ray, b:Ray}
private typedef Run = {wall:PolygonPart, spans:Array<Span>}

/** Split centrelines only for incidence. Each span has two directed rays,
    one physical owner and at most one room on either side. */
class PolygonNetwork {
  static inline final eps = 0.0001;

  static function same(a:Corner, b:Corner):Bool
    return Math.abs(a.x - b.x) < eps && Math.abs(a.y - b.y) < eps;

  static function clean(path:Array<Corner>):Array<Corner> {
    final result:Array<Corner> = [];
    for (p in path) {
      if (result.length == 0 || !same(p, result[result.length - 1])) result.push(p);
    }
    if (result.length > 1 && same(result[0], result[result.length - 1])) result.pop();
    var i = 0;
    while (i < result.length && result.length >= 3) {
      final n = result.length;
      final a = result[(i + n - 1) % n];
      final b = result[i];
      final c = result[(i + 1) % n];
      final x = b.x - a.x;
      final y = b.y - a.y;
      final u = c.x - b.x;
      final v = c.y - b.y;
      if (Math.abs(x * v - y * u) < eps && x * u + y * v > 0) {
        result.splice(i, 1);
        if (i > 0) i--;
      } else {
        i++;
      }
    }
    return result;
  }

  // Consecutive rays bound one sector. Their parallel offsets intersect
  // on its bisector, including a straight continuation (opposite rays).
  static function mitres(node:Node, half:Float, strip:Bool = false):Result<Void, String> {
    final rays = node.rays;
    if (strip && rays.length == 1) {
      // Square end, extending half a strip width beyond the wall axis.
      final a = rays[0];
      final x = node.p.x - a.x * half;
      final y = node.p.y - a.y * half;
      a.l = Corner("", "", x - a.y * half, y + a.x * half);
      a.r = Corner("", "", x + a.y * half, y - a.x * half);
      return Ok();
    }
    rays.sort((a, b) -> std.Comparison.compare(a.angle, b.angle));
    var gaps = 0;
    for (i in 0...rays.length) {
      final a = rays[i];
      final b = rays[(i + 1) % rays.length];
      if (!strip && a.left != b.right) return Err('Overlapping rooms at #${node.p.id}');
      final d = 1 - a.x * b.x - a.y * b.y;
      if (d < 0.02) return Err('Junction too sharp at #${node.p.id}');
      final p = Corner("", "", node.p.x + (b.y - a.y) * half / d, node.p.y + (a.x - b.x) * half / d);
      a.l = p;
      b.r = p;
      if (!strip && a.left == "") {
        if (++gaps > 1) return Err("Rooms must share a wall instead of touching at a single point");
        node.outside = p;
      }
    }
    return Ok();
  }

  static function slab(spans:Array<Span>):Array<Corner> {
    final path:Array<Corner> = [];
    var previous = spans[spans.length - 1].a.shared();
    for (s in spans) {
      final n = s.a.from;
      final shared = s.a.shared();
      if (!previous) path.push(n.outside);
      if (previous || shared) path.push(n.p);
      if (previous && !shared) path.push(n.outside);
      previous = shared;
    }
    return clean(path);
  }

  static function profile(spans:Array<Span>, first:Int, end:Int):Array<Corner> {
    final right:Array<Corner> = [];
    final left:Array<Corner> = [];
    for (i in first...end) {
      final a = spans[i].a;
      final b = spans[i].b;
      if (i > first) {
        if (!same(spans[i - 1].b.l, a.r)) right.push(a.from.p);
        if (!same(spans[i - 1].b.r, a.l)) left.push(a.from.p);
      }
      right.push(a.r);
      right.push(b.l);
      left.push(a.l);
      left.push(b.r);
    }
    left.reverse();
    if (spans[end - 1].b.from.rays.length > 1) right.push(spans[end - 1].b.from.p);
    final path = right.concat(left);
    if (spans[first].a.from.rays.length > 1) path.push(spans[first].a.from.p);
    return clean(path);
  }

  static function emit(room:PolygonRoom, run:Run):Result<Void, String> {
    final w = run.wall;
    final spans = run.spans;
    var i = 0;
    var emitted = 0;
    var placed = 0;
    while (i < spans.length) {
      if (spans[i].a.owner != w.id) {
        i++;
        continue;
      }
      final first = i;
      while (i < spans.length && spans[i].a.owner == w.id) i++;
      final path = profile(spans, first, i);
      if (path.length < 3 || !PolygonRoom.simple(path) || PolygonRoom.area(path) <= eps)
        return Err('Overlapping junctions on wall #${w.id}');
      final id = emitted++ == 0 ? w.id : w.id + "-span-" + spans[first].a.from.p.id;
      final part = PolygonPart(id, w.label, false, path, w.bottom, w.height, w.start, w.end, w.depth);
      for (o in w.openings) {
        final u = o.along + o.width / 2;
        final p = spans[first].a.from.p;
        final q = spans[i - 1].b.from.p;
        if (u >= w.along(p.x, p.y) && u < w.along(q.x, q.y)) {
          part.openings.push(o);
          placed++;
        }
      }
      room.parts.push(part);
    }
    if (placed != w.openings.length)
      return Err('Place shared openings on the first room owning the wall beside #${w.id}');
    return Ok();
  }

  static function incidence(vertices:Map<String, Node>, w:PolygonPart, roomId:String,
      ccw:Bool):Result<Array<Span>, String> {
    final points:Array<Node> = [];
    for (n in vertices) {
      final u = w.along(n.p.x, n.p.y);
      if (u >= -eps && u <= w.length() + eps && Math.abs(w.across(n.p.x, n.p.y)) < eps) points.push(n);
    }
    points.sort((a, b) -> std.Comparison.compare(w.along(a.p.x, a.p.y), w.along(b.p.x, b.p.y)));
    final spans:Array<Span> = [];
    for (i in 1...points.length) {
      final p = points[i - 1];
      final q = points[i];
      var a = p.rays.find(ray -> ray.to == q);
      var b = q.rays.find(ray -> ray.to == p);
      if (a == null || b == null) {
        a = Ray(p, q, w.id);
        b = Ray(q, p, w.id);
        p.rays.push(a);
        q.rays.push(b);
      }
      if (a.owner != w.id) {
        a.peer = w.id;
        b.peer = w.id;
      }
      final mode = w.start.bearing;
      if (mode != "auto") {
        if (a.bearing != "auto" && a.bearing != mode)
          return Err('Conflicting bearing settings on #${a.owner} and #${w.id}');
        a.bearing = mode;
        b.bearing = mode;
      }
      if ((ccw ? a.left : a.right) != "") return Err('Rooms overlap on wall #${w.id}');
      if (ccw) {
        a.left = roomId;
        b.right = roomId;
      } else {
        a.right = roomId;
        b.left = roomId;
      }
      spans.push({a: a, b: b});
    }
    return Ok(spans);
  }

  // Rebuild from authored edges because a resolved room can have lost
  // part or all of a shared wall to its neighbour. Remove both directions
  // before mitring so the remaining rays meet across an omitted branch.
  internal static function supports(rooms:Array<PolygonRoom>, width:Float):Result<Array<Array<Corner>>, String> {
    final vertices:Map<String, Node> = [];
    function node(p:Corner):Node {
      final key = p.x + "," + p.y;
      final found = vertices.get(key);
      if (found != null) return found;
      final fresh = Node(p);
      vertices.set(key, fresh);
      return fresh;
    }
    final spans:Array<Span> = [];
    for (room in rooms) {
      for (edge in room.supports) {
        if (edge.included()) {
          final p = node(edge.start);
          final q = node(edge.end);
          final a = Ray(p, q, edge.owner.id);
          final b = Ray(q, p, edge.owner.id);
          p.rays.push(a);
          q.rays.push(b);
          spans.push({a: a, b: b});
        }
      }
    }
    for (n in vertices) try mitres(n, width / 2, true);
    final paths:Array<Array<Corner>> = [];
    final active:Array<Span> = [];
    for (s in spans) {
      final a = s.a;
      final b = s.b;
      final path = profile([s], 0, 1);
      if ((b.l.x - a.r.x) * a.x + (b.l.y - a.r.y) * a.y < eps || (b.r.x - a.l.x) * a.x + (b.r.y - a.l.y) * a.y < eps
        || path.length < 3 || !PolygonRoom.simple(path) || PolygonRoom.area(path) <= eps) {
        return Err('Not enough space for strip junctions on #${a.owner}');
      }
      for (i in 0...active.length) {
        final t = active[i];
        if (a.from == t.a.from || a.from == t.b.from || b.from == t.a.from || b.from == t.b.from) continue;
        final other = paths[i];
        for (j in 0...path.length) {
          for (k in 0...other.length) {
            if (PolygonRoom.intersects(path[j], path[(j + 1) % path.length], other[k], other[(k + 1) % other.length]))
              return Err('Strip profiles overlap on #${a.owner} and #${t.a.owner}');
          }
        }
      }
      active.push(s);
      paths.push(path);
    }
    return Ok(paths);
  }

  public static function resolve(rooms:Array<PolygonRoom>):Result<Void, String> {
    if (rooms.length < 2) {
      if (rooms.exists(r -> r.corners.exists(p -> p.bearingSpans != ""))) return Err("Missing shared bearing span");
      return Ok();
    }
    final vertices:Map<String, Node> = [];
    final walls:Array<PolygonPart> = [];
    final depth = rooms[0].parts[1].depth;
    for (room in rooms) {
      for (p in room.corners) {
        final key = p.x + "," + p.y;
        if (!vertices.exists(key)) vertices.set(key, Node(p));
      }
      for (w in room.parts) {
        if (!w.floor) {
          if (w.depth != depth) return Err("Use equal thickness for adjoining polygon rooms");
          for (v in walls) {
            final a = w.across(v.start.x, v.start.y);
            final b = w.across(v.end.x, v.end.y);
            if (a * b >= 0 || Math.abs(a) < eps || Math.abs(b) < eps) continue;
            final c = v.across(w.start.x, w.start.y);
            final d = v.across(w.end.x, w.end.y);
            if (c * d < 0 && Math.abs(c) >= eps && Math.abs(d) >= eps) return Err('Walls #${w.id} and #${v.id} cross');
          }
          walls.push(w);
        }
      }
    }
    final outlines:Array<Array<Run>> = [];
    for (room in rooms) {
      final runs:Array<Run> = [];
      final ccw = PolygonRoom.area(room.corners) > 0;
      for (w in room.parts) {
        if (!w.floor) {
          final spans = try incidence(vertices, w, room.id, ccw);
          runs.push({wall: w, spans: spans});
        }
      }
      outlines.push(runs);
    }
    for (node in vertices) try mitres(node, depth / 2);
    // Distinct centrelines can still put two exterior faces through each other.
    final exterior:Array<Span> = [];
    for (runs in outlines) {
      for (run in runs) {
        for (s in run.spans) {
          if (!s.a.shared()) {
            final a = s.a.from;
            final b = s.b.from;
            for (t in exterior) {
              final c = t.a.from;
              final d = t.b.from;
              if (a == c || a == d || b == c || b == d) continue;
              if (PolygonRoom.intersects(a.outside, b.outside, c.outside, d.outside))
                return Err('Exterior faces overlap on #${s.a.owner} and #${t.a.owner}');
            }
            exterior.push(s);
          }
        }
      }
    }
    for (i in 0...rooms.length) {
      final room = rooms[i];
      final runs = outlines[i];
      room.supports.splice(0, room.supports.length);
      for (run in runs) {
        final owner = run.wall.start;
        final modes:Map<String, String> = [];
        if (owner.bearingSpans != "") {
          for (entry in owner.bearingSpans.split(",")) {
            final pair = entry.split(":");
            if (pair.length != 2 || pair[0] == "" || (switch pair[1] {
              case "yes" | "no": false;
              default: true;
            }) || modes.exists(pair[0])
              || !run.spans.exists(s -> s.a.owner == owner.id && s.a.peer == pair[0])) {
              return Err('Invalid shared bearing span "$entry" on #${owner.id}');
            }
            modes.set(pair[0], pair[1]);
          }
        }
        for (s in run.spans) {
          if (s.a.owner == owner.id) {
            room.supports.push(PolygonRoom.BearingSpan(owner, s.a.peer, s.a.from.p, s.b.from.p, s.a.bearing,
              modes.get(s.a.peer) ?? ""));
          }
        }
      }
      final spans = [for (run in runs) for (s in run.spans) s];
      for (s in spans) {
        final a = s.a;
        final b = s.b;
        if ((b.l.x - a.r.x) * a.x + (b.l.y - a.r.y) * a.y < eps || (b.r.x - a.l.x) * a.x + (b.r.y - a.l.y) * a.y < eps)
          return Err('Not enough space for junctions on #${a.owner}');
        final x = (a.from.p.x + a.to.p.x) / 2;
        final y = (a.from.p.y + a.to.p.y) / 2;
        for (other in rooms) {
          if (other.id != a.left && other.id != a.right && PolygonRoom.contains(other.corners, x, y))
            return Err('Room overlaps #${other.id}');
        }
      }
      final floor = slab(spans);
      if (floor.length < 3 || !PolygonRoom.simple(floor)) return Err('Invalid slab for #${room.id}');
      room.outer.splice(0, room.outer.length);
      for (p in floor) room.outer.push(p);
      room.parts.splice(1, room.parts.length - 1);
      for (run in runs) try emit(room, run);
    }
    return Ok();
  }
}
