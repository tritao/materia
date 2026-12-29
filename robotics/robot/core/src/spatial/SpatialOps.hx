package materia.robot.spatial;

import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;

/** Rigid-body screw operations and planar bridges on `materia.spatial.Transform3`. */
class SpatialOps {
  /**
   * Adjoint action: moves a twist expressed in `frame`'s local frame into its parent frame.
   * If `frame` is `a_T_b`, a twist known in `b` becomes the equivalent twist in `a`.
   */
  public static function transformTwist(frame:Transform3, twist:Twist3):Twist3 {
    final rotation = frame.rotation();
    final angular = rotation.rotate(twist.angular);
    final linear = rotation.rotate(twist.linear).add(frame.translation().cross(angular));
    return Twist3(linear, angular);
  }

  /** Adjoint action for wrenches; same block structure as `transformTwist`. */
  public static function transformWrench(frame:Transform3, wrench:Wrench3):Wrench3 {
    final rotation = frame.rotation();
    final force = rotation.rotate(wrench.force);
    final torque = rotation.rotate(wrench.torque).add(frame.translation().cross(force));
    return Wrench3(force, torque);
  }

  /**
   * First-order integration of a body-frame twist over `dt`: composes `frame`
   * with the small motion the twist produces in its own frame.
   * Exact for a static twist only in the limit dt -> 0.
   */
  public static function integrate(frame:Transform3, twist:Twist3, dt:Float):Transform3 {
    if (!Math.isFinite(dt) || dt < 0.0) throw "Transform3 integration requires a finite non-negative duration";
    final angle = twist.angular.norm() * dt;
    final deltaRotation = angle <= 1e-12 ? Quat.identity() : Quat.fromAxisAngle(twist.angular.normalized(), angle);
    return frame.compose(Transform3.from(twist.linear.scale(dt), deltaRotation));
  }

  /** Bridges from the planar stack: `Pose2` becomes a `Transform3` at height `z`. */
  public static function fromPose2(pose:Pose2, z:Float = 0.0):Transform3 return pose.toTransform3(z);

  /** Lossy yaw projection for driving the planar stack from a 3D pose. */
  public static function toPose2(frame:Transform3):Pose2 return Pose2.fromTransform3(frame);
}
