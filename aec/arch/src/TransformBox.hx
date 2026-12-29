package materia.arch;

import materia.arch.PlanTransform.PlanPoint;
import materia.bim.core.Storey;

/** Directional window selection in plan millimetres. */
class TransformBox {
  public final left:Float;
  public final bottom:Float;
  public final right:Float;
  public final top:Float;
  public final crossing:Bool;

  public function new(x:Float, y:Float, u:Float, v:Float) {
    left = Math.min(x, u);
    bottom = Math.min(y, v);
    right = Math.max(x, u);
    top = Math.max(y, v);
    crossing = u < x;
  }

  function inside(p:PlanPoint):Bool return p.x >= left && p.x <= right && p.y >= bottom && p.y <= top;

  // Clip a segment to the two coordinate intervals, including tangencies.
  function intersects(a:PlanPoint, b:PlanPoint):Bool {
    var lo = 0.0;
    var hi = 1.0;
    function clip(start:Float, end:Float, min:Float, max:Float):Bool {
      if (start == end) return start >= min && start <= max;
      final u = (min - start) / (end - start);
      final v = (max - start) / (end - start);
      lo = Math.max(lo, Math.min(u, v));
      hi = Math.min(hi, Math.max(u, v));
      return lo <= hi;
    }
    return clip(a.x, b.x, left, right) && clip(a.y, b.y, bottom, top);
  }

  function hits(path:Array<PlanPoint>):Bool {
    if (!crossing) return !path.exists(p -> !inside(p));
    if (path.length == 2) return intersects(path[0], path[1]);
    // A window wholly inside a room need not cross any of its edges.
    var enclosed = false;
    var a = path[path.length - 1];
    for (b in path) {
      if (intersects(a, b)) return true;
      if ((a.y > bottom) != (b.y > bottom) && left < a.x + (bottom - a.y) * (b.x - a.x) / (b.y - a.y))
        enclosed = !enclosed;
      a = b;
    }
    return enclosed;
  }

  public function select(plan:Plan, level:Storey):Array<String> {
    final ids:Array<String> = [];
    // A multipart room needs every piece inside a window, or any piece touching a crossing.
    final matches:Map<String, Bool> = [];
    PlanTransform.outlines(level, id -> !plan.followsWalls(id), (id, path) -> {
      if (!matches.exists(id)) {
        ids.push(id);
        matches.set(id, hits(path));
      } else if (matches.get(id) != crossing) matches.set(id, hits(path));
    });
    return ids.filter(id -> matches.get(id) == true);
  }
}
