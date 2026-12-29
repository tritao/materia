package materia.arch;

import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** A single whole-mm target on a wall baseline. Never mix axes from different objects. */
struct ObjectSnap {
  public final x:Int;
  public final y:Int;
  public final label:String;

  /** Crossings and T junctions, excluding ordinary end-to-end corners. */
  public static function junction(a:Wall, b:Wall):Null<ObjectSnap> {
    if (a.vertical == b.vertical) return null;
    final h = a.vertical ? b : a;
    final v = a.vertical ? a : b;
    if (v.x < h.x || v.x > h.endX() || h.y < v.y || h.y > v.endY()) return null;
    if ((v.x == h.x || v.x == h.endX()) && (h.y == v.y || h.y == v.endY())) return null;
    return ObjectSnap(v.x, h.y, "Intersection");
  }

  public static function pick(level:Storey, x:Float, y:Float, scale:Float, ?from:{x:Int, y:Int}):Null<ObjectSnap> {
    final radius = 6 / scale;
    final near:Array<Wall> = [];
    var hit:Null<ObjectSnap> = null;
    var best = radius * radius;
    var rank = 4;
    function offer(u:Int, v:Int, label:String, priority:Int):Void {
      final d = (x - u) * (x - u) + (y - v) * (y - v);
      final previous = hit;
      if (d > best || (d == best && (priority > rank
        || (priority == rank && previous != null && (u > previous.x || (u == previous.x && v >= previous.y)))))) {
        return;
      }
      best = d;
      rank = priority;
      hit = ObjectSnap(u, v, label);
    }
    for (w in level.walls) {
      if (x < w.x - radius || y < w.y - radius || x > w.endX() + radius || y > w.endY() + radius) continue;
      for (other in near) {
        final cross = junction(w, other);
        if (cross != null) offer(cross.x, cross.y, cross.label, 0);
      }
      near.push(w);
      offer(w.x, w.y, "Endpoint", 1);
      offer(w.endX(), w.endY(), "Endpoint", 1);
      if (w.length % 2 == 0) {
        final half = Math.round(w.length / 2);
        offer(w.vertical ? w.x : w.x + half, w.vertical ? w.y + half : w.y, "Midpoint", 2);
      }
      if (from != null) {
        if (w.vertical && from.x != w.x && from.y > w.y && from.y < w.endY())
          offer(w.x, from.y, "Perpendicular", 3);
        if (!w.vertical && from.y != w.y && from.x > w.x && from.x < w.endX())
          offer(from.x, w.y, "Perpendicular", 3);
      }
    }
    return hit;
  }
}
