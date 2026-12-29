package materia.cad.parametric;

/** Shared physical quantity types used by CAD parameters and persistent properties. */
class QuantityKind {
  public static inline final Scalar:String = "scalar";
  public static inline final Length:String = "length";
  public static inline final Angle:String = "angle";
  public static inline final Count:String = "count";
  public static inline final Area:String = "area";
  public static inline final Volume:String = "volume";

  public static function validate(value:String):String {
    return switch value {
      case Scalar, Length, Angle, Count, Area, Volume:
        value;
      default:
        throw ParametricError("unsupported quantity type: " + value);
    };
  }
}
