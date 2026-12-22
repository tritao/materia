package bimkit.core;

import bimkit.core.PolygonRoom.Corner;
import bimkit.core.PolygonRoom.PolygonPart;

private class Node {
  public final p:Corner;
  public final rays:Array<Ray> = [];
  public var outside:Corner;
  public function new(p:Corner) {
    this.p = p;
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
  public var left = "";
  public var right = "";
  public var l:Corner;
  public var r:Corner;
  public function new(a:Node,b:Node,id:String) {
    from = a;
    to = b;
    owner = id;
    l = a.p;
    r = a.p;
    final dx = b.p.x-a.p.x, dy = b.p.y-a.p.y;
    final length = Math.sqrt(dx*dx+dy*dy);
    x = dx/length;
    y = dy/length;
    angle = Math.atan2(y,x);
  }
  public function shared():Bool return left != "" && right != "";
}

private typedef Span = {a:Ray,b:Ray}
private typedef Run = {wall:PolygonPart,spans:Array<Span>}

/** Split centrelines only for incidence. Each span has two directed rays,
    one physical owner and at most one room on either side. */
class PolygonNetwork {
  static inline var eps = 0.0001;

  static function same(a:Corner,b:Corner):Bool
    return Math.abs(a.x-b.x) < eps && Math.abs(a.y-b.y) < eps;

  static function clean(path:Array<Corner>):Array<Corner> {
    final result:Array<Corner> = [];
    for (p in path) if (result.length == 0 || !same(p,result[result.length-1])) result.push(p);
    if (result.length > 1 && same(result[0],result[result.length-1])) result.pop();
    var i = 0;
    while (i < result.length && result.length >= 3) {
      final n = result.length;
      final a = result[(i+n-1)%n], b = result[i], c = result[(i+1)%n];
      final x = b.x-a.x, y = b.y-a.y, u = c.x-b.x, v = c.y-b.y;
      if (Math.abs(x*v-y*u) < eps && x*u+y*v > 0) {
        result.splice(i,1);
        if (i > 0) i--;
      } else i++;
    }
    return result;
  }

  // Consecutive rays bound one sector. Their parallel offsets intersect
  // on its bisector, including a straight continuation (opposite rays).
  static function mitres(node:Node,half:Float):Result<Void,String> {
    final rays = node.rays;
    rays.sort((a,b) -> std.Comparison.compare(a.angle,b.angle));
    var gaps = 0;
    for (i in 0...rays.length) {
      final a = rays[i], b = rays[(i+1)%rays.length];
      if (a.left != b.right) return Err('Overlapping rooms at #${node.p.id}');
      final d = 1-a.x*b.x-a.y*b.y;
      if (d < 0.02) return Err('Junction too sharp at #${node.p.id}');
      final p = new Corner("","",node.p.x+(b.y-a.y)*half/d,node.p.y+(a.x-b.x)*half/d);
      a.l = b.r = p;
      if (a.left == "") {
        if (++gaps > 1) return Err("Rooms must share a wall instead of touching at a single point");
        node.outside = p;
      }
    }
    return Ok();
  }

  static function slab(spans:Array<Span>):Array<Corner> {
    final path:Array<Corner> = [];
    var previous = spans[spans.length-1].a.shared();
    for (s in spans) {
      final n = s.a.from, shared = s.a.shared();
      if (!previous) path.push(n.outside);
      if (previous || shared) path.push(n.p);
      if (previous && !shared) path.push(n.outside);
      previous = shared;
    }
    return clean(path);
  }

  static function profile(spans:Array<Span>,first:Int,end:Int):Array<Corner> {
    final right:Array<Corner> = [], left:Array<Corner> = [];
    for (i in first...end) {
      final a = spans[i].a, b = spans[i].b;
      if (i > first) {
        if (!same(spans[i-1].b.l,a.r)) right.push(a.from.p);
        if (!same(spans[i-1].b.r,a.l)) left.push(a.from.p);
      }
      right.push(a.r);
      right.push(b.l);
      left.push(a.l);
      left.push(b.r);
    }
    left.reverse();
    right.push(spans[end-1].b.from.p);
    final path = right.concat(left);
    path.push(spans[first].a.from.p);
    return clean(path);
  }

  static function emit(room:PolygonRoom,run:Run):Result<Void,String> {
    final w = run.wall, spans = run.spans;
    var i = 0, emitted = 0, placed = 0;
    while (i < spans.length) {
      if (spans[i].a.owner != w.id) {
        i++;
        continue;
      }
      final first = i;
      while (i < spans.length && spans[i].a.owner == w.id) i++;
      final path = profile(spans,first,i);
      if (path.length < 3 || !PolygonRoom.simple(path) || PolygonRoom.area(path) <= eps)
        return Err('Overlapping junctions on wall #${w.id}');
      final id = emitted++ == 0 ? w.id : w.id+"-span-"+spans[first].a.from.p.id;
      final part = new PolygonPart(id,w.label,false,path,w.bottom,w.height,w.start,w.end,w.depth);
      for (o in w.openings) {
        final u = o.along+o.width/2;
        final p = spans[first].a.from.p, q = spans[i-1].b.from.p;
        if (u >= w.along(p.x,p.y) && u < w.along(q.x,q.y)) {
          part.openings.push(o);
          placed++;
        }
      }
      room.parts.push(part);
    }
    if (placed != w.openings.length) return Err('Place shared openings on the first room owning the wall beside #${w.id}');
    return Ok();
  }

  public static function resolve(rooms:Array<PolygonRoom>):Result<Void,String> {
    if (rooms.length < 2) return Ok();
    final vertices:Map<String,Node> = [];
    final walls:Array<PolygonPart> = [];
    final depth = rooms[0].parts[1].depth;
    for (room in rooms) {
      for (p in room.corners) {
        final key = p.x+","+p.y;
        if (!vertices.exists(key)) vertices.set(key,new Node(p));
      }
      for (w in room.parts) if (!w.floor) {
        if (w.depth != depth) return Err("Use equal thickness for adjoining polygon rooms");
        for (v in walls) {
          final a = w.across(v.start.x,v.start.y), b = w.across(v.end.x,v.end.y);
          if (a*b >= 0 || Math.abs(a) < eps || Math.abs(b) < eps) continue;
          final c = v.across(w.start.x,w.start.y), d = v.across(w.end.x,w.end.y);
          if (c*d < 0 && Math.abs(c) >= eps && Math.abs(d) >= eps) return Err('Walls #${w.id} and #${v.id} cross');
        }
        walls.push(w);
      }
    }
    final outlines:Array<Array<Run>> = [];
    for (room in rooms) {
      final runs:Array<Run> = [];
      final ccw = PolygonRoom.area(room.corners) > 0;
      for (w in room.parts) if (!w.floor) {
        final points:Array<Node> = [];
        for (n in vertices) {
          final u = w.along(n.p.x,n.p.y);
          if (u >= -eps && u <= w.length()+eps && Math.abs(w.across(n.p.x,n.p.y)) < eps) points.push(n);
        }
        points.sort((a,b) -> std.Comparison.compare(w.along(a.p.x,a.p.y),w.along(b.p.x,b.p.y)));
        final spans:Array<Span> = [];
        for (i in 1...points.length) {
          final p = points[i-1], q = points[i];
          var a = p.rays.find(ray -> ray.to == q);
          var b = q.rays.find(ray -> ray.to == p);
          if (a == null || b == null) {
            a = new Ray(p,q,w.id);
            b = new Ray(q,p,w.id);
            p.rays.push(a);
            q.rays.push(b);
          }
          if ((ccw ? a.left : a.right) != "") return Err('Rooms overlap on wall #${w.id}');
          if (ccw) a.left = b.right = room.id;
          else a.right = b.left = room.id;
          spans.push({a:a,b:b});
        }
        runs.push({wall:w,spans:spans});
      }
      outlines.push(runs);
    }
    for (node in vertices) try mitres(node,depth/2);
    // Distinct centrelines can still put two exterior faces through each other.
    final exterior:Array<Span> = [];
    for (runs in outlines) for (run in runs) for (s in run.spans) if (!s.a.shared()) {
      final a = s.a.from, b = s.b.from;
      for (t in exterior) {
        final c = t.a.from, d = t.b.from;
        if (a == c || a == d || b == c || b == d) continue;
        if (PolygonRoom.intersects(a.outside,b.outside,c.outside,d.outside))
          return Err('Exterior faces overlap on #${s.a.owner} and #${t.a.owner}');
      }
      exterior.push(s);
    }
    for (i in 0...rooms.length) {
      final room = rooms[i], runs = outlines[i];
      final spans = [for (run in runs) for (s in run.spans) s];
      for (s in spans) {
        final a = s.a, b = s.b;
        if ((b.l.x-a.r.x)*a.x+(b.l.y-a.r.y)*a.y < eps || (b.r.x-a.l.x)*a.x+(b.r.y-a.l.y)*a.y < eps)
          return Err('Not enough space for junctions on #${a.owner}');
        final x = (a.from.p.x+a.to.p.x)/2, y = (a.from.p.y+a.to.p.y)/2;
        for (other in rooms) if (other.id != a.left && other.id != a.right && PolygonRoom.contains(other.corners,x,y))
          return Err('Room overlaps #${other.id}');
      }
      final floor = slab(spans);
      if (floor.length < 3 || !PolygonRoom.simple(floor)) return Err('Invalid slab for #${room.id}');
      room.outer.splice(0,room.outer.length);
      for (p in floor) room.outer.push(p);
      room.parts.splice(1,room.parts.length-1);
      for (run in runs) try emit(room,run);
    }
    return Ok();
  }
}
