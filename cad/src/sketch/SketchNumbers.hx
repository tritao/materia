package materia.cad.sketch;

/** Number helpers for sketch code. `Math.round` returns an Int, which wraps past 2^31 (so 5.2e9 became -2.1e9): these stay Floats. */
class SketchNumbers {
  /** The nearest whole number, halves away from zero, for any finite value. */
  public static function round(value:Float):Float {
    final fraction = value % 1.0;
    final whole = value - fraction;
    if (fraction >= 0.5)
      return whole + 1;
    if (fraction <= -0.5)
      return whole - 1;
    return whole;
  }

  /** The value to `places` decimal places. */
  public static function toPlaces(value:Float, places:Int):Float {
    final factor = Math.pow(10, places);
    return round(value * factor) / factor;
  }
}
