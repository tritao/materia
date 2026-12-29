package materia.robot.spatial;

import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Immutable spatial force: force (N) and torque (N*m) parts, both expressed in the same frame. */
class Wrench3 {
  public final force:Vec3;
  public final torque:Vec3;

  public function new(force:Vec3, torque:Vec3) {
    this.force = Vec3.checked(force, "Wrench3 force");
    this.torque = Vec3.checked(torque, "Wrench3 torque");
  }

  public static function zero():Wrench3 return Wrench3(Vec3.zero(), Vec3.zero());

  /** Adjoint action: expresses this local-frame wrench in `frame`'s parent frame. */
  public function transformedBy(frame:Transform3):Wrench3 return SpatialOps.transformWrench(frame, this);
}
