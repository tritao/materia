package materia.arch;

import materia.bim.core.Space;
import materia.bim.core.Wall;

/** Physical bounds include joint trims. Touching walls are allowed, positive overlap is not. */
internal class WallBounds {
  final ordered:Array<Wall>;
  final right:Array<Float> = [];

  public function new(walls:Array<Wall>) {
    ordered = walls.copy();
    ordered.sort((a, b) -> if (a.left() < b.left()) -1 else if (a.left() > b.left()) 1 else 0);
    var limit = Math.NEGATIVE_INFINITY;
    for (w in ordered) {
      limit = Math.max(limit, w.right());
      right.push(limit);
    }
  }

  public function validate():Result<Void, String> {
    for (i in 0...ordered.length) {
      final a = ordered[i];
      var j = i;
      while (j > 0 && right[j - 1] > a.left()) {
        final b = ordered[--j];
        if (b.right() > a.left() && b.bottom() < a.top() && a.bottom() < b.top())
          return Err('Unresolved wall intersection ${a.id} and ${b.id}');
      }
    }
    return Ok();
  }

  public function near(room:Space):Array<Wall> {
    var lo = 0;
    var hi = ordered.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (ordered[mid].left() < room.east()) lo = mid + 1;
      else hi = mid;
    }
    final result:Array<Wall> = [];
    while (lo > 0 && right[lo - 1] > room.x) {
      final w = ordered[--lo];
      if (w.right() > room.x && w.bottom() < room.north() && w.top() > room.y) result.push(w);
    }
    return result;
  }
}
