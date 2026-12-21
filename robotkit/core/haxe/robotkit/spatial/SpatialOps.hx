package robotkit.spatial;

import robotkit.mobile.Pose2;
import spatialkit.Quat;
import spatialkit.Transform3;

/** Rigid-body screw operations and planar bridges on `spatialkit.Transform3`. */
class SpatialOps {
  /**
   * Adjoint action: moves a twist expressed in `frame`'s local frame into its parent frame.
   * If `frame` is `a_T_b`, a twist known in `b` becomes the equivalent twist in `a`.
   */
  public static function transformTwist(frame:Transform3, twist:Twist3):Twist3 {
    var rotation = frame.rotation();
    var angular = rotation.rotate(twist.angular);
    var linear = rotation.rotate(twist.linear).add(frame.translation().cross(angular));
    return new Twist3(linear, angular);
  }

  /** Adjoint action for wrenches; same block structure as `transformTwist`. */
  public static function transformWrench(frame:Transform3, wrench:Wrench3):Wrench3 {
    var rotation = frame.rotation();
    var force = rotation.rotate(wrench.force);
    var torque = rotation.rotate(wrench.torque).add(frame.translation().cross(force));
    return new Wrench3(force, torque);
  }

  /**
   * First-order integration of a body-frame twist over `dt`: composes `frame`
   * with the small motion the twist produces in its own frame.
   * Exact for a static twist only in the limit dt -> 0.
   */
  public static function integrate(frame:Transform3, twist:Twist3, dt:Float):Transform3 {
    if (!Math.isFinite(dt) || dt < 0.0) throw "Transform3 integration requires a finite non-negative duration";
    var angle = twist.angular.norm() * dt;
    var deltaRotation = angle <= 1e-12 ? Quat.identity() : Quat.fromAxisAngle(twist.angular.normalized(), angle);
    return frame.compose(Transform3.from(twist.linear.scale(dt), deltaRotation));
  }

  /** Bridges from the planar stack: `Pose2` becomes a `Transform3` at height `z`. */
  public static function fromPose2(pose:Pose2, z:Float = 0.0):Transform3 {
    if (pose == null) throw "SpatialOps.fromPose2 requires a pose";
    return Transform3.fromPlanar(pose.x, pose.y, pose.yaw, z);
  }

  /** Lossy yaw projection for driving the planar stack from a 3D pose. */
  public static function toPose2(frame:Transform3):Pose2 return new Pose2(frame.x, frame.y, frame.toYaw());
}
