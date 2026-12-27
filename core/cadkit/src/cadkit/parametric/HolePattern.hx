package cadkit.parametric;

/** Hole centres in a face's own x/y, for hole records (`HoleSpec`) and the parts that make them. */
class HolePattern {
  /** `count` centres evenly round a circle of `diameter`, the first at `startAngle` (radians, from +x, counter-clockwise). */
  public static function polar(count:Int, diameter:Float, startAngle:Float = 0):Array<{x:Float, y:Float}> {
    if (count < 1
      || !(diameter > 0)) {
      throw new ParametricError("a polar hole pattern needs a hole and a positive diameter");
    }
    return [for (k in 0...count) {
      var angle = startAngle + 2 * Math.PI * k / count;
      {
        x: diameter / 2 * Math.cos(angle), y: diameter / 2 * Math.sin(angle)
      };
    }];
  }

  /** `columns` x `rows` centres `pitchX` and `pitchY` apart, centred on the origin, row by row from -y. */
  public static function rectangular(columns:Int, rows:Int, pitchX:Float, pitchY:Float):Array<{x:Float, y:Float}> {
    if (columns < 1
      || rows < 1) {
      throw new ParametricError("a rectangular hole pattern needs at least one column and row");
    }
    return [for (r in 0...rows) for (c in 0...columns) {
      x: (c - (columns - 1) / 2) * pitchX,
      y: (r - (rows - 1) / 2) * pitchY
    }];
  }
}
