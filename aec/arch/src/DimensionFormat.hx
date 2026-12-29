package materia.arch;

import std.text.Numbers;

/** Project display and direct dimension entry. Geometry always uses millimetres. */
class DimensionFormat {
  public final unit:String;
  public final precision:Int;
  public final marker:String;
  public final textHeight:Float;
  final factor:Int;

  // Pens and witness extensions are measured on paper, independently of model scale.
  public static inline final linePen = 0.18;
  public static inline final witnessPen = 0.13;
  public static inline final witnessLength = 4.0;
  public static inline final witnessOverrun = 1.3;
  public static inline final tickPen = 0.28;
  public static inline final tickHalf = 0.85;
  public static inline final dotRadius = 0.6;
  public static inline final screenScale = 5.0;

  public static function arrowLength(span:Float):Float return Math.min(2.5, span * 0.3);

  public function screenHeight():Float return textHeight * screenScale;

  /** Use the same footprint to position rows and mask the line behind a value. */
  public function screenGap(span:Float, characters:Int):Float {
    final inset = marker == "arrow" ? Math.min(9.0, span * 0.15) : 5.0;
    return Math.max(0, Math.min(span - 2 * inset, 6 + characters * screenHeight() * 0.59));
  }

  internal function new(input:BuildingInput) {
    unit = input.dimensionUnit;
    precision = input.dimensionPrecision;
    marker = input.dimensionMarker;
    textHeight = input.dimensionTextHeight.amount;
    factor = if (unit == "m") 1000 else if (unit == "cm") 10 else 1;
  }

  public static function setMarker(plan:Plan, marker:String):Result<Plan, String> {
    if (marker == plan.dimensions.marker) return Ok(plan);
    return Authoring.option(plan, plan.id, "dimensionMarker", Text(marker));
  }

  public static function setTextHeight(plan:Plan, height:Float):Result<Plan, String> {
    if (height == plan.dimensions.textHeight) return Ok(plan);
    return Authoring.option(plan, plan.id, "dimensionTextHeight", Number(height, "length"));
  }

  public static function setUnit(plan:Plan, unit:String):Result<Plan, String> {
    if (unit == plan.dimensions.unit) return Ok(plan);
    return Authoring.option(plan, plan.id, "dimensionUnit", Text(unit));
  }

  public static function setPrecision(plan:Plan, digits:Int):Result<Plan, String> {
    if (digits == plan.dimensions.precision) return Ok(plan);
    return Authoring.option(plan, plan.id, "dimensionPrecision", Number(digits, ""));
  }

  public function value(mm:Float):String {
    if (precision == -1 && unit == "mm") return '$mm';
    final digits = if (precision == -1)(if (unit == "m") 3 else 1) else precision;
    // Round in model units first so decimal ties such as 1005 mm at 2 places stay exact.
    final places = [1, 10, 100, 1000][digits];
    final rounded = Math.fround(Math.abs(mm) * places / factor) / places;
    return Numbers.fixed(mm < 0 && rounded != 0 ? -rounded : rounded, digits);
  }

  public function label(mm:Float):String return value(mm) + (unit == "mm" ? "" : " " + unit);

  /** Reveal the full measurement on edit, even with a rounded drawing label. */
  public function editable(mm:Float):String {
    final shown = value(mm);
    return millimetres(shown) == mm ? shown : '${mm / factor}';
  }

  public function millimetres(input:String):Float {
    final mm = Float.parse(input).unwrapOr(Math.NaN) * factor;
    // Decimal metres may be a few ulps from an exact millimetre or half-millimetre.
    final half = Math.fround(mm * 2) / 2;
    return Math.abs(mm - half) < 0.0000001 ? half : mm;
  }
}
