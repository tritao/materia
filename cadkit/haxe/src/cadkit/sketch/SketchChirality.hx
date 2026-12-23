package cadkit.sketch;

/**
	Which way a sketch's shape is facing: for every pair of lines that share an end
	point, the sign of the turn from one to the other; for every arc, the sign of its sweep's turn; for every
	line-and-circle tangency, which side of the line the circle is on. A solve that keeps these signs kept the
	shape's branch; one that flips a sign (and was not forced through zero) has jumped to a mirror image.
*/
class SketchChirality {
  /** Smaller than this (of a normalized measure of 1) counts as zero: a sign that small means nothing. */
  public static inline var SIGNIFICANT:Float = 0.05;

  /** Each measure's normalized value in [-1, 1], by a key naming it; items whose geometry is not in `coordinates` are left out. */
  public static function signature(sketch:ConstrainedSketch, coordinates:Map<String, Array<Float>>,
      radii:Map<String, Float>):Map<String, Float> {
    var result = new Map<String, Float>();
    // Lines meeting at a point, found through the points, so the work grows with the sketch and not with its square.
    var linesAt = new Map<String, Array<SketchEntity>>();
    for (entity in sketch.entities()) {
      final lineSecond = entity.second;
      if (entity.kind == "line" && lineSecond != null)
        for (end in [entity.first, lineSecond]) {
          var list = linesAt.get(end);
          if (list == null) {
            list = [];
            linesAt.set(end, list);
          }
          list.push(entity);
        }
    }
    for (shared => meeting in linesAt)
      for (i in 0...meeting.length)
        for (j in i + 1...meeting.length) {
          var a = meeting[i], b = meeting[j];
          var u = away(a, shared, coordinates), v = away(b, shared, coordinates);
          if (u == null || v == null)
            continue;
          var length = Math.sqrt((u[0] * u[0] + u[1] * u[1]) * (v[0] * v[0] + v[1] * v[1]));
          if (length > 1e-12)
            result.set("junction:" + a.id + ":" + b.id + ":" + shared, (u[0] * v[1] - u[1] * v[0]) / length);
        }
    for (entity in sketch.entities()) {
      if (entity.kind != "arc" || entity.second == null || entity.third == null)
        continue;
      var c = coordinates.get(entity.first), s = coordinates.get(entity.second), t = coordinates.get(entity.third);
      if (c == null || s == null || t == null)
        continue;
      var su = [s[0] - c[0], s[1] - c[1]], tv = [t[0] - c[0], t[1] - c[1]];
      var length = Math.sqrt((su[0] * su[0] + su[1] * su[1]) * (tv[0] * tv[0] + tv[1] * tv[1]));
      if (length > 1e-12)
        result.set("arc:" + entity.id, (su[0] * tv[1] - su[1] * tv[0]) / length);
    }
    for (constraint in sketch.constraints()) {
      if (constraint.kind != "tangent" || constraint.inactive || constraint.second == null)
        continue;
      var first = entityNamed(sketch, constraint.first), second = entityNamed(sketch, constraint.second);
      if (first == null || second == null || (first.kind == "line") == (second.kind == "line"))
        continue;
      var line = first.kind == "line" ? first : second, round = first.kind == "line" ? second : first;
      final lineSecond = line.second;
      var a = lineSecond == null ? null : coordinates.get(line.first),
        b = lineSecond == null ? null : coordinates.get(lineSecond);
      var c = coordinates.get(round.first), r = radii.get(round.id);
      if (a == null || b == null || c == null || r == null || r <= 0)
        continue;
      var d = [b[0] - a[0], b[1] - a[1]], length = Math.sqrt(d[0] * d[0] + d[1] * d[1]);
      if (length > 1e-12)
        result.set("tangent:" + constraint.id,
          Math.max(-1, Math.min(1, ((c[0] - a[0]) * d[1] - (c[1] - a[1]) * d[0]) / length / r)));
    }
    return result;
  }

  /** Whether some measure that was clearly one way in `before` is clearly the other way in `after`. */
  public static function flipped(before:Map<String, Float>, after:Map<String, Float>):Bool {
    for (key => was in before) {
      var now = after.get(key);
      if (now != null && Math.abs(was) >= SIGNIFICANT && Math.abs(now) >= SIGNIFICANT && (was < 0) != (now < 0))
        return true;
    }
    return false;
  }

  private static function away(line:SketchEntity, shared:String,
      coordinates:Map<String, Array<Float>>):Null<Array<Float>> {
    var other = line.first == shared ? line.second : line.first;
    var from = coordinates.get(shared), to = other == null ? null : coordinates.get(other);
    return from == null || to == null ? null : [to[0] - from[0], to[1] - from[1]];
  }

  private static function entityNamed(sketch:ConstrainedSketch, id:String):Null<SketchEntity> {
    for (entity in sketch.entities())
      if (entity.id == id)
        return entity;
    return null;
  }
}
