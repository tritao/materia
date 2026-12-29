package materia.arch;

import materia.bim.core.PolygonRoom.BearingSpan;
import materia.bim.core.Storey;

/** The display and hit test use the same physical spans, in plan millimetres. */
struct BearingPlan {
  public final id:String;
  public final x:Float;
  public final y:Float;
  public final endX:Float;
  public final endY:Float;
  public final included:Bool;
  public final span:Null<BearingSpan> = null;

  public static function lines(level:Storey):Array<BearingPlan> {
    final lines:Array<BearingPlan> = [];
    for (r in level.polygons) {
      for (s in r.supports)
        lines.push(BearingPlan(s.owner.id, s.start.x, s.start.y, s.end.x, s.end.y, s.included(), s));
    }
    for (w in level.walls) {
      lines.push(BearingPlan(w.id, w.x, w.y, w.endX(), w.endY(),
        w.bearing == "yes" || (w.bearing == "auto" && !w.independent() && w.neighbor == "")));
    }
    return lines;
  }

  public static function pick(level:Storey, x:Float, y:Float, radius:Float):Null<BearingPlan> {
    var best = radius * radius;
    var hit:Null<BearingPlan> = null;
    for (s in lines(level)) {
      final dx = s.endX - s.x;
      final dy = s.endY - s.y;
      final t = ((x - s.x) * dx + (y - s.y) * dy) / (dx * dx + dy * dy);
      if (t <= 0 || t >= 1) continue;
      final u = x - s.x - t * dx;
      final v = y - s.y - t * dy;
      if (u * u + v * v < best) {
        best = u * u + v * v;
        hit = s;
      }
    }
    return hit;
  }
}
