package materia.robot.spatial;

import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Immutable spatial velocity: linear (m/s) and angular (rad/s) parts, both expressed in the same frame. */
class Twist3 {
  public final linear:Vec3;
  public final angular:Vec3;

  public function new(linear:Vec3, angular:Vec3) {
    this.linear = Vec3.checked(linear, "Twist3 linear");
    this.angular = Vec3.checked(angular, "Twist3 angular");
  }

  public static function zero():Twist3 return Twist3(Vec3.zero(), Vec3.zero());

  /** Adjoint action: expresses this local-frame twist in `frame`'s parent frame. */
  public function transformedBy(frame:Transform3):Twist3 return SpatialOps.transformTwist(frame, this);
}
