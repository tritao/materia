package materia.arch;

import materia.bim.core.PolygonRoom;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Polygon rooms share a storey with rectangular rooms and standalone walls. Faces may touch, solids may not overlap. */
internal class PolygonClearance {
  /** Cut the ends of standalone walls back to the face of the polygon wall they are drawn to. */
  public static function butt(walls:Array<Wall>, rooms:Array<PolygonRoom>):Result<Array<Wall>, String> {
    if (rooms.length == 0) return Ok(walls);
    final result:Array<Wall> = [];
    for (w in walls) {
      if (!w.independent()) {
        result.push(w);
        continue;
      }
      final spans:Array<{lo:Float, hi:Float}> = [];
      var reach = 0.0;
      for (room in rooms) {
        for (part in room.parts) {
          if (!part.floor) {
            final path = PolygonRoom.clip(part.path, w.left(), w.bottom(), w.right(), w.top());
            if (Math.abs(PolygonRoom.area(path)) <= 1) continue;
            var lo = Math.POSITIVE_INFINITY;
            var hi = Math.NEGATIVE_INFINITY;
            for (p in path) {
              final u = w.vertical ? p.y - w.y : p.x - w.x;
              lo = Math.min(lo, u);
              hi = Math.max(hi, u);
            }
            spans.push({lo: lo, hi: hi});
            reach = Math.max(reach, 2 * (part.depth + w.assembly.thickness));
          }
        }
      }
      if (spans.length == 0) {
        result.push(w);
        continue;
      }
      // Two polygon walls can meet at the end, so continue from one span into the next.
      final eps = 0.0001;
      final first = w.startTrim;
      final last = w.length - w.endTrim;
      var start = first;
      var end = last;
      var changed = true;
      while (changed) {
        changed = false;
        for (s in spans) {
          if (s.lo <= start + eps && s.hi > start + eps && s.hi - first <= reach) {
            start = s.hi;
            changed = true;
          }
          if (s.hi >= end - eps && s.lo < end - eps && last - s.lo <= reach) {
            end = s.lo;
            changed = true;
          }
        }
      }
      if (end - start <= eps) return Err('Wall #${w.id} lies inside a polygon wall');
      final joined = Junctions.trimmed(w, start, w.length - end);
      try Junctions.checkOpenings(joined);
      result.push(joined);
    }
    return Ok(result);
  }

  /** Reject solids that would occupy the same space. Call this once wall-defined rooms are resolved. */
  public static function check(level:Storey):Result<Void, String> {
    for (room in level.polygons) {
      for (space in level.spaces) {
        for (p in space.parts) {
          if (PolygonRoom.overlaps(room.outer, p.x, p.y, p.east(), p.north()))
            return Err('Polygon room #${room.id} overlaps room #${space.id}');
        }
      }
      for (w in level.walls) {
        for (part in room.parts) {
          if (!part.floor
            && PolygonRoom.overlaps(part.path, w.left(), w.bottom(), w.right(), w.top())) {
            return Err(w.independent() ? 'Wall #${w.id} crosses polygon wall #${part.id}. End it at the polygon wall'
              : 'Wall #${w.id} overlaps polygon wall #${part.id}. Leave space between polygon and rectangular rooms');
          }
        }
      }
    }
    return Ok();
  }
}
