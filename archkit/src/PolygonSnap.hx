package archkit;

import bimkit.core.PolygonRoom.Corner;
import bimkit.core.Storey;

/** Whole-mm polygon target. Guide witnesses are the opposite coordinates
    of the corners that supplied the X and Y alignments. */
struct PolygonSnap {
  public final x:Int;
  public final y:Int;
  public final label:String;
  public final guideX:Null<Float> = null;
  public final guideY:Null<Float> = null;
  public final close:Bool = false;

  /** Compare against the unsnapped pointer. A moving junction can be
      represented by several corner IDs at the same original coordinate. */
  public static function geometry(level:Storey, x:Float, y:Float, radius:Float, ?moving:Corner):Null<PolygonSnap> {
    var best = radius * radius;
    var hit:Null<PolygonSnap> = null;
    function excluded(p:Corner):Bool {
      final point = moving;
      return point != null && p.x == point.x && p.y == point.y;
    }
    function consider(u:Int, v:Int, label:String):Void {
      final d = (x - u) * (x - u) + (y - v) * (y - v);
      final previous = hit;
      if (d > best
        || (previous != null && d == best && (u > previous.x || (u == previous.x && v >= previous.y)))) return;
      best = d;
      hit = new PolygonSnap(u, v, label);
    }
    for (room in level.polygons) for (p in room.corners) if (!excluded(p))
      consider(Math.round(p.x), Math.round(p.y), "Corner");
    if (hit != null) return hit;
    for (midpoint in [true, false]) {
      for (room in level.polygons) for (i in 0...room.corners.length) {
        final a = room.corners[i], b = room.corners[(i + 1) % room.corners.length];
        if (excluded(a) || excluded(b)) continue;
        final dx = b.x - a.x, dy = b.y - a.y;
        if (midpoint) {
          if (dx % 2 == 0 && dy % 2 == 0) consider(Math.round(a.x + dx / 2), Math.round(a.y + dy / 2), "Midpoint");
          continue;
        }
        final t = ((x - a.x) * dx + (y - a.y) * dy) / (dx * dx + dy * dy);
        if (t <= 0 || t >= 1) continue;
        // Only lattice points on the exact centreline can form a shared edge.
        var n = Math.abs(dx), m = Math.abs(dy);
        while (m > 0) {
          final rest = n % m;
          n = m;
          m = rest;
        }
        final k = Math.round(t * n);
        consider(Math.round(a.x + k * dx / n), Math.round(a.y + k * dy / n), "Wall");
      }
      if (hit != null) return hit;
    }
    return null;
  }

  public static function pick(level:Storey, x:Float, y:Float, scale:Float, step:Int,
      ?draft:Array<{x:Int, y:Int}>, ?moving:Corner):PolygonSnap {
    final radius = 8 / scale;
    if (draft != null && draft.length >= 3 && Math.abs(x - draft[0].x) <= radius && Math.abs(y - draft[0].y) <= radius)
      return new PolygonSnap(draft[0].x, draft[0].y, "Close outline", null, null, true);
    if (step <= 1) return new PolygonSnap(Math.round(x), Math.round(y), "");
    final hit = geometry(level, x, y, radius, moving);
    if (hit != null) return hit;
    final ox = moving == null ? 0.0 : moving.x, oy = moving == null ? 0.0 : moving.y;
    var u = Math.round(ox + Math.fround((x - ox) / step) * step);
    var v = Math.round(oy + Math.fround((y - oy) / step) * step);
    var gx:Null<Float> = null, gy:Null<Float> = null;
    function align(a:Float, b:Float):Void {
      if (moving != null && a == ox && b == oy) return;
      final dx = Math.abs(a - x), dy = Math.abs(b - y);
      if (dx <= radius && (gx == null || dx < Math.abs(u - x)
        || (dx == Math.abs(u - x) && (a < u || (a == u && dy < Math.abs(gx - y)))))) {
        u = Math.round(a);
        gx = b;
      }
      if (dy <= radius && (gy == null || dy < Math.abs(v - y)
        || (dy == Math.abs(v - y) && (b < v || (b == v && dx < Math.abs(gy - x)))))) {
        v = Math.round(b);
        gy = a;
      }
    }
    for (room in level.polygons) for (p in room.corners) align(p.x, p.y);
    if (draft != null) for (p in draft) align(p.x, p.y);
    return new PolygonSnap(u, v, gx != null || gy != null ? "Align" : "Grid", gx, gy);
  }
}
