package materia.spatial;

/**
 * Zero-cost SI length in metres.
 *
 * No implicit conversion to or from `Float` is provided so metres and
 * millimetres cannot be mixed silently at API seams. Never place inside
 * `@:wire` types.
 */
abstract Metres(Float) {
  inline function new(value:Float) this = value;

  public var value:Float {
    inline get return this;
  }

  public static inline function of(value:Float):Metres return Metres(value);

  public static inline function zero():Metres return Metres(0.0);

  public static function checked(value:Float, what:String = "Metres"):Metres {
    if (!Math.isFinite(value)) throw Exception('$what must be finite');
    return Metres(value);
  }

  public inline function isFinite():Bool return Math.isFinite(this);

  public inline function abs():Metres return Metres(Math.abs(this));

  public inline function toMillimetres():Millimetres return Millimetres.of(this * LengthUnit.MM_PER_METRE);

  @:op(A + B)
  public static inline function add(a:Metres, b:Metres):Metres return Metres(a.value + b.value);

  @:op(A - B)
  public static inline function sub(a:Metres, b:Metres):Metres return Metres(a.value - b.value);

  @:op(-A)
  public static inline function negate(a:Metres):Metres return Metres(-a.value);

  @:op(A * B)
  public static inline function scaleRight(a:Metres, factor:Float):Metres return Metres(a.value * factor);

  @:op(A * B)
  public static inline function scaleLeft(factor:Float, a:Metres):Metres return Metres(factor * a.value);

  @:op(A / B)
  public static inline function divScalar(a:Metres, divisor:Float):Metres return Metres(a.value / divisor);

  @:op(A / B)
  public static inline function ratio(a:Metres, b:Metres):Float return a.value / b.value;

  @:op(A < B)
  public static inline function lt(a:Metres, b:Metres):Bool return a.value < b.value;

  @:op(A <= B)
  public static inline function lte(a:Metres, b:Metres):Bool return a.value <= b.value;

  @:op(A > B)
  public static inline function gt(a:Metres, b:Metres):Bool return a.value > b.value;

  @:op(A >= B)
  public static inline function gte(a:Metres, b:Metres):Bool return a.value >= b.value;

  @:op(A == B)
  public static inline function eq(a:Metres, b:Metres):Bool return a.value == b.value;

  @:op(A != B)
  public static inline function neq(a:Metres, b:Metres):Bool return a.value != b.value;
}
