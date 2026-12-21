package spatialkit;

/**
 * Zero-cost length in millimetres (CAD / drawing / assembly units).
 *
 * No implicit conversion to or from `Float` is provided so millimetres and
 * metres cannot be mixed silently at API seams. Never place inside `@:wire`
 * types.
 */
abstract Millimetres(Float) {
  inline function new(value:Float) this = value;

  public var value(get, never):Float;

  inline function get_value():Float return this;

  public static inline function of(value:Float):Millimetres return new Millimetres(value);

  public static inline function zero():Millimetres return new Millimetres(0.0);

  public static function checked(value:Float, what:String = "Millimetres"):Millimetres {
    if (!Math.isFinite(value)) throw new Exception('$what must be finite');
    return new Millimetres(value);
  }

  public inline function isFinite():Bool return Math.isFinite(this);

  public inline function abs():Millimetres return new Millimetres(Math.abs(this));

  public inline function toMetres():Metres return Metres.of(this * LengthUnit.METRES_PER_MM);

  @:op(A + B)
  public static inline function add(a:Millimetres, b:Millimetres):Millimetres return new Millimetres(a.value
    + b.value);

  @:op(A - B)
  public static inline function sub(a:Millimetres, b:Millimetres):Millimetres return new Millimetres(a.value
    - b.value);

  @:op(-A)
  public static inline function negate(a:Millimetres):Millimetres return new Millimetres(-a.value);

  @:op(A * B)
  public static inline function scaleRight(a:Millimetres, factor:Float):Millimetres return new Millimetres(a.value
    * factor);

  @:op(A * B)
  public static inline function scaleLeft(factor:Float, a:Millimetres):Millimetres return new Millimetres(factor
    * a.value);

  @:op(A / B)
  public static inline function divScalar(a:Millimetres, divisor:Float):Millimetres return new Millimetres(a.value
    / divisor);

  @:op(A / B)
  public static inline function ratio(a:Millimetres, b:Millimetres):Float return a.value / b.value;

  @:op(A < B)
  public static inline function lt(a:Millimetres, b:Millimetres):Bool return a.value < b.value;

  @:op(A <= B)
  public static inline function lte(a:Millimetres, b:Millimetres):Bool return a.value <= b.value;

  @:op(A > B)
  public static inline function gt(a:Millimetres, b:Millimetres):Bool return a.value > b.value;

  @:op(A >= B)
  public static inline function gte(a:Millimetres, b:Millimetres):Bool return a.value >= b.value;

  @:op(A == B)
  public static inline function eq(a:Millimetres, b:Millimetres):Bool return a.value == b.value;

  @:op(A != B)
  public static inline function neq(a:Millimetres, b:Millimetres):Bool return a.value != b.value;
}
