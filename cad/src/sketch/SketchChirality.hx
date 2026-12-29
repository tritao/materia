package materia.cad.sketch;

import std.collections.HashMap;
import std.collections.ReadonlyArray;

/**
  Which way a sketch's shape is facing: for every pair of lines that share an end
  point, the sign of the turn from one to the other; for every arc, the sign of its sweep's turn; for every
  line-and-circle tangency, which side of the line the circle is on. A solve that keeps these signs kept the
  shape's branch; one that flips a sign (and was not forced through zero) has jumped to a mirror image.
 */
class SketchChirality {
  /** Smaller than this (of a normalized measure of 1) counts as zero: a sign that small means nothing. */
  public static inline final SIGNIFICANT:Float = 0.05;

  /** Each measure's normalized value in [-1, 1], by a key naming it; items whose geometry is not in `coordinates` are left out. */
  public static function signature(sketch:ConstrainedSketch, coordinates:Map<String, Array<Float>>,
      radii:Map<String, Float>):Map<String, Float> {
    final result = Map<String, Float>();
    // Lines meeting at a point, found through the points, so the work grows with the sketch and not with its square.
    final linesAt = HashMap<String, Array<SketchEntity>>();
    final entities = sketch.viewEntities();
    linesAt.reserve(entities.length);
    for (entity in entities) {
      final lineSecond = entity.second;
      if (entity.kind == "line" && lineSecond != null) {
        addLineAt(linesAt, entity.first, entity);
        addLineAt(linesAt, lineSecond, entity);
      }
    }
    for (shared in linesAt.keys()) {
      final meeting = linesAt.get(shared);
      if (meeting == null) continue;
      final from = coordinates.get(shared);
      if (from == null) continue;
      final fx = from[0];
      final fy = from[1];
      for (i in 0...meeting.length) {
        final a = meeting[i];
        final otherA = a.first == shared ? a.second : a.first;
        final toA = otherA == null ? null : coordinates.get(otherA);
        if (toA == null) continue;
        final ux = toA[0] - fx;
        final uy = toA[1] - fy;
        final uu = ux * ux + uy * uy;
        for (j in i + 1...meeting.length) {
          final b = meeting[j];
          final otherB = b.first == shared ? b.second : b.first;
          final toB = otherB == null ? null : coordinates.get(otherB);
          if (toB == null) continue;
          final vx = toB[0] - fx;
          final vy = toB[1] - fy;
          final length = Math.sqrt(uu * (vx * vx + vy * vy));
          if (length > 1e-12)
            result.set("junction:" + a.id + ":" + b.id + ":" + shared, (ux * vy - uy * vx) / length);
        }
      }
    }
    for (entity in entities) {
      if (entity.kind != "arc" || entity.second == null || entity.third == null)
        continue;
      final c = coordinates.get(entity.first);
      final s = coordinates.get(entity.second);
      final t = coordinates.get(entity.third);
      if (c == null || s == null || t == null)
        continue;
      final sux = s[0] - c[0];
      final suy = s[1] - c[1];
      final tvx = t[0] - c[0];
      final tvy = t[1] - c[1];
      final length = Math.sqrt((sux * sux + suy * suy) * (tvx * tvx + tvy * tvy));
      if (length > 1e-12)
        result.set("arc:" + entity.id, (sux * tvy - suy * tvx) / length);
    }
    for (constraint in sketch.viewConstraints()) {
      if (constraint.kind != "tangent" || constraint.inactive || constraint.second == null)
        continue;
      final first = entityNamed(entities, constraint.first);
      final second = entityNamed(entities, constraint.second);
      if (first == null || second == null || (first.kind == "line") == (second.kind == "line"))
        continue;
      final line = first.kind == "line" ? first : second;
      final round = first.kind == "line" ? second : first;
      final lineSecond = line.second;
      final a = lineSecond == null ? null : coordinates.get(line.first);
      final b = lineSecond == null ? null : coordinates.get(lineSecond);
      final c = coordinates.get(round.first);
      final r = radii.get(round.id);
      if (a == null || b == null || c == null || r == null || r <= 0)
        continue;
      final dx = b[0] - a[0];
      final dy = b[1] - a[1];
      final length = Math.sqrt(dx * dx + dy * dy);
      if (length > 1e-12) {
        result.set("tangent:" + constraint.id,
          Math.max(-1, Math.min(1, ((c[0] - a[0]) * dy - (c[1] - a[1]) * dx) / length / r)));
      }
    }
    return result;
  }

  /** Whether some measure that was clearly one way in `before` is clearly the other way in `after`. */
  public static function flipped(before:Map<String, Float>, after:Map<String, Float>):Bool {
    for (key => was in before) {
      final now = after.get(key);
      if (now != null && Math.abs(was) >= SIGNIFICANT && Math.abs(now) >= SIGNIFICANT && (was < 0) != (now < 0))
        return true;
    }
    return false;
  }

  static inline function addLineAt(linesAt:HashMap<String, Array<SketchEntity>>, end:String, entity:SketchEntity):Void {
    var list = linesAt.get(end);
    if (list == null) {
      list = [];
      linesAt.set(end, list);
    }
    list.push(entity);
  }

  private static function entityNamed(entities:ReadonlyArray<SketchEntity>, id:String):Null<SketchEntity> {
    for (entity in entities) {
      if (entity.id == id)
        return entity;
    }
    return null;
  }
}
