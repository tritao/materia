package spatialkit;

/** Immutable 2D point or vector value struct. */
struct Vec2 implements Hashable {
  public final x:Float;
  public final y:Float;

  public function new(x:Float = 0.0, y:Float = 0.0) {
    this.x = x;
    this.y = y;
  }

  public static function zero():Vec2 return new Vec2(0.0, 0.0);

  public static function unitX():Vec2 return new Vec2(1.0, 0.0);

  public static function unitY():Vec2 return new Vec2(0.0, 1.0);

  public static function fromArray(values:Array<Float>):Vec2 {
    if (values == null || values.length != 2) throw "Vec2 requires exactly two components";
    return new Vec2(values[0], values[1]);
  }

  public static function checked(value:Vec2, what:String = "Vec2"):Vec2 {
    if (!value.isFinite()) throw '$what must be finite';
    return value;
  }

  public function isFinite():Bool return Math.isFinite(x) && Math.isFinite(y);

  public function add(other:Vec2):Vec2 return new Vec2(x + other.x, y + other.y);

  public function sub(other:Vec2):Vec2 return new Vec2(x - other.x, y - other.y);

  public function scale(factor:Float):Vec2 return new Vec2(x * factor, y * factor);

  public function negate():Vec2 return new Vec2(-x, -y);

  public function dot(other:Vec2):Float return x * other.x + y * other.y;

  /** 2D scalar cross product (z-component of `this x other`). */
  public function cross(other:Vec2):Float return x * other.y - y * other.x;

  public function normSquared():Float return x * x + y * y;

  public function lengthSquared():Float return normSquared();

  public function norm():Float return Math.sqrt(normSquared());

  public function length():Float return norm();

  public function distanceTo(other:Vec2):Float return sub(other).norm();

  /** Returns a unit vector; throws for a zero (or near-zero) or non-finite vector. */
  public function normalized():Vec2 {
    var len = norm();
    if (!Math.isFinite(len) || len <= 1e-12) throw "Vec2 cannot be normalized: zero length";
    return scale(1.0 / len);
  }

  /** Counterclockwise 90-degree perpendicular `(-y, x)`. */
  public function perp():Vec2 return new Vec2(-y, x);

  /** Rotates counterclockwise by `angleRadians`. */
  public function rotated(angleRadians:Float):Vec2 {
    var c = Math.cos(angleRadians), s = Math.sin(angleRadians);
    return new Vec2(c * x - s * y, s * x + c * y);
  }

  public function lerp(other:Vec2, t:Float):Vec2 return new Vec2(x + (other.x - x) * t, y + (other.y - y) * t);

  public function toArray():Array<Float> return [x, y];
}
