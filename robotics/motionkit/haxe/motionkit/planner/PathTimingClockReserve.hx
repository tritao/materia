package motionkit.planner;

import MotionKitNative;
import TrajectoryCore;
import motionkit.trajectory.ValidationLimits;

/** A snapshot of physical row claims and the complete controlled-clock
 * derivative envelope. Operating source limits remain independent. Motor
 * augmentation precedes this snapshot; it never retains predecessor plans.
 */
class PathTimingClockReserve {
  public final jointCount:Int;
  public final first:Float;
  public final second:Float;
  public final margin:Float;
  final physical:mk_limits;

  public function new(claims:ValidationLimits, operating:PathTimingLimits, first:Float, second:Float, margin:Float) {
    if (claims == null || operating == null || claims.jointCount > operating.maxVelocity.length
      || operating.maxJerk.length != operating.maxVelocity.length || !Math.isFinite(first)
      || first < 0 || !Math.isFinite(second) || second < 0 || !Math.isFinite(margin) || margin < 0 || margin
      >= 1 - 512 * 2.220446049250313e-16) {
      throw "Path clock reserve needs physical claims and finite clock derivatives";
    }
    this.first = first;
    this.second = second;
    this.margin = margin;
    jointCount = operating.maxVelocity.length;
    physical = new mk_limits();
    physical.set_struct_size(mk_limits.byteSize());
    physical.set_joint_count(jointCount);
    physical.set_model_revision(claims.modelRevision);
    physical.set_calibration_revision(claims.calibrationRevision);
    var source = claims.nativeValue();
    for (joint in 0...jointCount) {
      // Unknown stationary rows remain unclaimed. The native piece proof
      // refuses them if any derivative moves, instead of inventing a rating.
      var original = joint < claims.jointCount;
      physical.set_derivative_claimed(joint, original ? source.get_derivative_claimed(joint) : 7);
      physical.set_max_velocity(joint, original ? source.get_max_velocity(joint) : operating.maxVelocity[joint]);
      physical.set_max_acceleration(joint,
        original ? source.get_max_acceleration(joint) : operating.maxAcceleration[joint]);
      physical.set_max_jerk(joint, original ? source.get_max_jerk(joint) : operating.maxJerk[joint]);
    }
  }

  public function nativeValue():mk_path_clock_reserve {
    var result = new mk_path_clock_reserve();
    result.set_struct_size(mk_path_clock_reserve.byteSize());
    result.set_first(first);
    result.set_second(second);
    result.set_margin(margin);
    result.set_physical(physical);
    return result;
  }
}
