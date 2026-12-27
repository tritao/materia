package spatialkit;

/**
 * Immutable planar rigid pose `(x, y, yaw)` value struct, with heading `yaw`
 * wrapped into `[-pi, pi)` radians.
 * `parent.compose(local)` computes `parent · local`, expressing `local` in
 * `parent`'s frame.
 */
struct Pose2 implements Hashable {
  public final x:Float;
  public final y:Float;
  public final yaw:Float;

  public function new(x:Float = 0.0, y:Float = 0.0, yaw:Float = 0.0) {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(yaw)) throw "Pose2 values must be finite";
    this.x = x;
    this.y = y;
    this.yaw = wrapAngle(yaw);
  }

  public static function identity():Pose2 return new Pose2(0.0, 0.0, 0.0);

  public static function from(position:Vec2, yaw:Float = 0.0):Pose2 return new Pose2(position.x, position.y, yaw);

  public static function checked(value:Pose2, what:String = "Pose2"):Pose2 {
    if (!value.isFinite()) throw '$what must be finite';
    return value;
  }

  /** Lossy Z-up planar projection of a 3D rigid transform. */
  public static function fromTransform3(frame:Transform3):Pose2 return new Pose2(frame.x, frame.y, frame.toYaw());

  /** Wraps an angle in radians into `[-pi, pi)`. */
  public static function wrapAngle(value:Float):Float {
    var tau = Math.PI * 2.0;
    var wrapped = (value + Math.PI) % tau;
    if (wrapped < 0.0) wrapped += tau;
    return wrapped - Math.PI;
  }

  public function isFinite():Bool return Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(yaw);

  public function translation():Vec2 return new Vec2(x, y);

  /** Applies a pose expressed in this pose's local frame (`this · local`). */
  public function compose(local:Pose2):Pose2 {
    var c = Math.cos(yaw), s = Math.sin(yaw);
    return new Pose2(x + c * local.x - s * local.y, y + s * local.x + c * local.y, yaw + local.yaw);
  }

  public function inverse():Pose2 {
    var c = Math.cos(yaw), s = Math.sin(yaw);
    return new Pose2(-(c * x + s * y), s * x - c * y, -yaw);
  }

  /** Returns this pose expressed relative to `origin` (`origin^-1 · this`). */
  public function relativeTo(origin:Pose2):Pose2 {
    var dx = x - origin.x;
    var dy = y - origin.y;
    var c = Math.cos(origin.yaw);
    var s = Math.sin(origin.yaw);
    return new Pose2(c * dx + s * dy, -s * dx + c * dy, yaw - origin.yaw);
  }

  /** Maps a point in this pose's local frame into the parent frame. */
  public function transformPoint(point:Vec2):Vec2 {
    var c = Math.cos(yaw), s = Math.sin(yaw);
    return new Vec2(x + c * point.x - s * point.y, y + s * point.x + c * point.y);
  }

  /** Rotates a free vector (no translation) into the parent frame. */
  public function transformVec(vector:Vec2):Vec2 {
    var c = Math.cos(yaw), s = Math.sin(yaw);
    return new Vec2(c * vector.x - s * vector.y, s * vector.x + c * vector.y);
  }

  /** Euclidean distance between the translations of this pose and `other`. */
  public function distanceTo(other:Pose2):Float {
    var dx = x - other.x, dy = y - other.y;
    return Math.sqrt(dx * dx + dy * dy);
  }

  /** Lifts this planar pose into a Z-up `Transform3` at height `z`. */
  public function toTransform3(z:Float = 0.0):Transform3 return Transform3.fromPlanar(x, y, yaw, z);

  /** Integrates body-frame forward/lateral displacement and heading change exactly. */
  public function integrateDisplacement(distance:Float, headingChange:Float, lateralDistance:Float = 0.0):Pose2 {
    if (!Math.isFinite(distance)
      || !Math.isFinite(headingChange) || !Math.isFinite(lateralDistance)) {
      throw "Pose2 displacement must be finite";
    }
    var nextYaw = yaw + headingChange;
    var localX:Float;
    var localY:Float;
    if (Math.abs(headingChange) < 1e-9) {
      localX = distance;
      localY = lateralDistance;
    } else {
      var sine = Math.sin(headingChange);
      var versine = 1.0 - Math.cos(headingChange);
      localX = (distance * sine - lateralDistance * versine) / headingChange;
      localY = (distance * versine + lateralDistance * sine) / headingChange;
    }
    var c = Math.cos(yaw), s = Math.sin(yaw);
    return new Pose2(x + c * localX - s * localY, y + s * localX + c * localY, nextYaw);
  }
}
