package materia.spatial;

/** Canonical length-unit conversions between authored units, millimetres, and SI metres. */
class LengthUnit {
  public static inline final METRES_PER_MM:Float = 0.001;
  public static inline final MM_PER_METRE:Float = 1000.0;

  public static inline function mmToMetres(mm:Float):Float return mm * METRES_PER_MM;

  public static inline function metresToMm(metres:Float):Float return metres * MM_PER_METRE;

  /** Scale factor converting `unit` to metres; throws on unsupported units. */
  public static function metresPerUnit(unit:String):Float return switch (unit) {
    case "mm":
      0.001;
    case "cm":
      0.01;
    case "m":
      1.0;
    case "in":
      0.0254;
    case "ft":
      0.3048;
    default:
      throw 'Unsupported length unit "$unit"';
  };

  /** Scale factor converting `unit` to millimetres; throws on unsupported units. */
  public static function millimetresPerUnit(unit:String):Float {
    final mm = tryMillimetresPerUnit(unit);
    if (mm == null) throw 'Unsupported length unit "$unit"';
    return mm;
  }

  /** Scale factor converting `unit` to millimetres, or `null` if `unit` is unsupported. */
  public static function tryMillimetresPerUnit(unit:String):Null<Float> return switch (unit) {
    case "mm":
      1.0;
    case "cm":
      10.0;
    case "m":
      1000.0;
    case "in":
      25.4;
    case "ft":
      304.8;
    default:
      null;
  };

  /** Recovers the canonical unit name from a metres-per-unit scale; throws on unknown scales. */
  public static function fromScale(scale:Float):String {
    for (unit in ["mm", "cm", "m", "in", "ft"]) {
      if (Math.abs(metresPerUnit(unit) - scale) < 1e-12) return unit;
    }
    throw "Unsupported model length scale";
  }
}
