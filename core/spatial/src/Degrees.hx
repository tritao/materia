package materia.spatial;

/**
 * Zero-cost angle in degrees (UI / authoring / specification units).
 *
 * No implicit conversion to or from `Float` is provided so degrees and radians
 * cannot be mixed silently at API seams. Never place inside `@:wire` types.
 */
abstract Degrees(Float) {
  inline function new(value:Float) this = value;

  public var value:Float {
    inline get return this;
  }

  public static inline function of(value:Float):Degrees return Degrees(value);

  public static inline function zero():Degrees return Degrees(0.0);

  public static function checked(value:Float, what:String = "Degrees"):Degrees {
    if (!Math.isFinite(value)) throw Exception('$what must be finite');
    return Degrees(value);
  }

  public inline function isFinite():Bool return Math.isFinite(this);

  public inline function abs():Degrees return Degrees(Math.abs(this));

  public inline function toRadians():Radians return Radians.of(this * (Math.PI / 180.0));

  @:op(A + B)
  public static inline function add(a:Degrees, b:Degrees):Degrees return Degrees(a.value + b.value);

  @:op(A - B)
  public static inline function sub(a:Degrees, b:Degrees):Degrees return Degrees(a.value - b.value);

  @:op(-A)
  public static inline function negate(a:Degrees):Degrees return Degrees(-a.value);

  @:op(A * B)
  public static inline function scaleRight(a:Degrees, factor:Float):Degrees return Degrees(a.value * factor);

  @:op(A * B)
  public static inline function scaleLeft(factor:Float, a:Degrees):Degrees return Degrees(factor * a.value);

  @:op(A / B)
  public static inline function divScalar(a:Degrees, divisor:Float):Degrees return Degrees(a.value / divisor);

  @:op(A / B)
  public static inline function ratio(a:Degrees, b:Degrees):Float return a.value / b.value;

  @:op(A < B)
  public static inline function lt(a:Degrees, b:Degrees):Bool return a.value < b.value;

  @:op(A <= B)
  public static inline function lte(a:Degrees, b:Degrees):Bool return a.value <= b.value;

  @:op(A > B)
  public static inline function gt(a:Degrees, b:Degrees):Bool return a.value > b.value;

  @:op(A >= B)
  public static inline function gte(a:Degrees, b:Degrees):Bool return a.value >= b.value;

  @:op(A == B)
  public static inline function eq(a:Degrees, b:Degrees):Bool return a.value == b.value;

  @:op(A != B)
  public static inline function neq(a:Degrees, b:Degrees):Bool return a.value != b.value;
}
