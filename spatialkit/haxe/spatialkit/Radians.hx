package spatialkit;

/**
 * Zero-cost angle in SI radians.
 *
 * No implicit conversion to or from `Float` is provided so radians and degrees
 * cannot be mixed silently at API seams. Never place inside `@:wire` types.
 */
abstract Radians(Float) {
  inline function new(value:Float) this = value;

  public var value(get, never):Float;

  inline function get_value():Float return this;

  public static inline function of(value:Float):Radians return new Radians(value);

  public static inline function zero():Radians return new Radians(0.0);

  public static function checked(value:Float, what:String = "Radians"):Radians {
    if (!Math.isFinite(value)) throw new Exception('$what must be finite');
    return new Radians(value);
  }

  public inline function isFinite():Bool return Math.isFinite(this);

  public inline function abs():Radians return new Radians(Math.abs(this));

  public inline function toDegrees():Degrees return Degrees.of(this * (180.0 / Math.PI));

  @:op(A + B)
  public static inline function add(a:Radians, b:Radians):Radians return new Radians(a.value + b.value);

  @:op(A - B)
  public static inline function sub(a:Radians, b:Radians):Radians return new Radians(a.value - b.value);

  @:op(-A)
  public static inline function negate(a:Radians):Radians return new Radians(-a.value);

  @:op(A * B)
  public static inline function scaleRight(a:Radians, factor:Float):Radians return new Radians(a.value * factor);

  @:op(A * B)
  public static inline function scaleLeft(factor:Float, a:Radians):Radians return new Radians(factor * a.value);

  @:op(A / B)
  public static inline function divScalar(a:Radians, divisor:Float):Radians return new Radians(a.value / divisor);

  @:op(A / B)
  public static inline function ratio(a:Radians, b:Radians):Float return a.value / b.value;

  @:op(A < B)
  public static inline function lt(a:Radians, b:Radians):Bool return a.value < b.value;

  @:op(A <= B)
  public static inline function lte(a:Radians, b:Radians):Bool return a.value <= b.value;

  @:op(A > B)
  public static inline function gt(a:Radians, b:Radians):Bool return a.value > b.value;

  @:op(A >= B)
  public static inline function gte(a:Radians, b:Radians):Bool return a.value >= b.value;

  @:op(A == B)
  public static inline function eq(a:Radians, b:Radians):Bool return a.value == b.value;

  @:op(A != B)
  public static inline function neq(a:Radians, b:Radians):Bool return a.value != b.value;
}
