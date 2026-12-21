package spatialkit;

/** Immutable 3D point or vector value struct. */
struct Vec3 implements Hashable {
  public final x:Float;
  public final y:Float;
  public final z:Float;

  public function new(x:Float = 0.0, y:Float = 0.0, z:Float = 0.0) {
    this.x = x;
    this.y = y;
    this.z = z;
  }

  public static function zero():Vec3 return new Vec3(0.0, 0.0, 0.0);

  public static function unitX():Vec3 return new Vec3(1.0, 0.0, 0.0);

  public static function unitY():Vec3 return new Vec3(0.0, 1.0, 0.0);

  public static function unitZ():Vec3 return new Vec3(0.0, 0.0, 1.0);

  public static function fromArray(values:Array<Float>):Vec3 {
    if (values == null || values.length != 3) throw "Vec3 requires exactly three components";
    return new Vec3(values[0], values[1], values[2]);
  }

  public static function checked(value:Vec3, what:String = "Vec3"):Vec3 {
    if (!value.isFinite()) throw '$what must be finite';
    return value;
  }

  public function isFinite():Bool return Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(z);

  public function add(other:Vec3):Vec3 return new Vec3(x + other.x, y + other.y, z + other.z);

  public function sub(other:Vec3):Vec3 return new Vec3(x - other.x, y - other.y, z - other.z);

  public function scale(factor:Float):Vec3 return new Vec3(x * factor, y * factor, z * factor);

  public function negate():Vec3 return new Vec3(-x, -y, -z);

  public function dot(other:Vec3):Float return x * other.x + y * other.y + z * other.z;

  public function cross(other:Vec3):Vec3 return new Vec3(y * other.z - z * other.y,
    z * other.x - x * other.z,
    x * other.y - y * other.x);

  public function lengthSquared():Float return x * x + y * y + z * z;

  public function length():Float return Math.sqrt(lengthSquared());

  public function norm():Float return length();

  public function distanceTo(other:Vec3):Float return sub(other).length();

  /** Returns a unit vector; throws for a zero (or near-zero) or non-finite vector. */
  public function normalized():Vec3 {
    var len = length();
    if (!Math.isFinite(len) || len <= 1e-12) throw "Vec3 cannot be normalized: zero length";
    return scale(1.0 / len);
  }

  public function lerp(other:Vec3, t:Float):Vec3 return new Vec3(x + (other.x - x) * t,
    y + (other.y - y) * t,
    z + (other.z - z) * t);

  public function toArray():Array<Float> return [x, y, z];
}
