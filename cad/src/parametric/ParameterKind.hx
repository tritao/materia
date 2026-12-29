package materia.cad.parametric;

/** Backward-compatible names for quantity types used by CAD parameters. */
class ParameterKind {
  public static inline final Scalar:String = QuantityKind.Scalar;
  public static inline final Length:String = QuantityKind.Length;
  public static inline final Angle:String = QuantityKind.Angle;
  public static inline final Count:String = QuantityKind.Count;
  public static inline final Area:String = QuantityKind.Area;
  public static inline final Volume:String = QuantityKind.Volume;

  public static function validate(value:String):String return QuantityKind.validate(value);
}
