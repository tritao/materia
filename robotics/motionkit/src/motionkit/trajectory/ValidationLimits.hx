package motionkit.trajectory;

import TrajectoryCore;
import std.Int64;
import trajectorykit.validation.ClockStepAdmission;
/** Explicit claims about one native trajectory. Each derivative claim carries its presence separately from its value. */
class ValidationLimits {
  public final jointCount:Int;
  public final modelRevision:Int64;
  public final calibrationRevision:Int64;
  final native:mk_limits;
  var clockStepPolicy:Null<ClockStepAdmission> = null;

  public function new(jointCount:Int, modelRevision:Int64, calibrationRevision:Int64) {
    if (jointCount < 1 || jointCount > TrajectoryCoreConstants.MK_MAX_JOINTS) throw "Invalid validation joint count";
    this.jointCount = jointCount;
    this.modelRevision = modelRevision;
    this.calibrationRevision = calibrationRevision;
    native = new mk_limits();
    native.set_struct_size(mk_limits.byteSize());
    native.set_joint_count(jointCount);
    native.set_model_revision(modelRevision);
    native.set_calibration_revision(calibrationRevision);
  }

  public function position(joint:Int, lower:Float, upper:Float):Void {
    validJoint(joint);
    if (!Math.isFinite(lower) || !Math.isFinite(upper) || lower > upper) throw "Invalid position bounds";
    native.set_position_claimed(joint, 1);
    native.set_position_lower(joint, lower);
    native.set_position_upper(joint, upper);
  }

  public function velocity(joint:Int, maximum:Float):Void {
    validJoint(joint);
    validMaximum(maximum);
    native.set_max_velocity(joint, maximum);
    native.set_derivative_claimed(joint, native.get_derivative_claimed(joint) | 1);
  }

  public function acceleration(joint:Int, maximum:Float):Void {
    validJoint(joint);
    validMaximum(maximum);
    native.set_max_acceleration(joint, maximum);
    native.set_derivative_claimed(joint, native.get_derivative_claimed(joint) | 2);
  }

  public function jerk(joint:Int, maximum:Float):Void {
    validJoint(joint);
    validMaximum(maximum);
    native.set_max_jerk(joint, maximum);
    native.set_derivative_claimed(joint,
      (native.get_derivative_claimed(joint) & ~TrajectoryCoreConstants.MK_DERIVATIVE_JERK_SUMMARY_ONLY) | 4);
  }

  public function continuity(order:Int, maximumJump:Float):Void {
    if (order < 0 || order > 2) throw "Continuity order must be 0, 1, or 2";
    validMaximum(maximumJump);
    native.set_max_continuity_jump(order, maximumJump);
  }

  /** Executor clock resolution in nanoseconds; zero uses 1 ns. Round fractional device ticks up. */
  public function timeResolutionNs(resolution:Int64):Void {
    if (Int64.compare(resolution, Int64.ofInt(0)) < 0) throw "Validation time resolution must be nonnegative";
    native.set_executor_time_resolution_ns(resolution);
  }

  /** Explicit per-coordinate modal and executed-coefficient allocations. */
  public function admitClockSteps(admission:ClockStepAdmission):Void {
    if (admission == null
      || admission.jointCount != jointCount) {
      throw "Clock-step admission must cover the indexed trajectory coordinates";
    }
    native.set_executor_time_resolution_ns(admission.resolutionNs);
    native.set_jerk_clock_step_window_ns(admission.windowNs);
    for (joint in 0...jointCount) {
      var row = admission.coordinate(joint);
      native.set_acceleration_step_allocation(joint, row?.accelerationStep ?? 0);
    }
    clockStepPolicy = admission;
  }

  /** Revalidate clock claims and reject changes that lose their provenance. */
  public function clockAdmission():Null<ClockStepAdmission> {
    var window = native.get_jerk_clock_step_window_ns();
    if (Int64.compare(window, Int64.ofInt(0)) == 0) return null;
    var policy = clockStepPolicy;
    if (policy == null) throw "Clock-step admission lost its provenance";
    for (joint in 0...jointCount) {
      var row = policy.coordinate(joint), allocation = row?.accelerationStep ?? 0;
      if (native.get_acceleration_step_allocation(joint)
        != allocation) {
        throw "Clock-step allocation changed without coordinate provenance";
      }
    }
    var resolution = native.get_executor_time_resolution_ns();
    if (Int64.compare(resolution, Int64.ofInt(0)) == 0) resolution = Int64.ofInt(1);
    return new ClockStepAdmission(window, resolution, policy.coordinates());
  }

  public function nativeValue():mk_limits return native;

  /** Preserve machine claims while leaving path-timed jerk unclaimed. */
  public function withoutJerk():ValidationLimits {
    var result = copy(false, null);
    for (joint in 0...jointCount) {
      result.native.set_derivative_claimed(joint,
        result.native.get_derivative_claimed(joint) | TrajectoryCoreConstants.MK_DERIVATIVE_JERK_SUMMARY_ONLY);
    }
    return result;
  }

  /**
   * The same claims for a plan that starts at a state with these position tolerances. A joint resting just outside a
   * claimed position bound, within its tolerance (a stepper homed onto a limit comes to rest a step or two past it), may
   * begin there: the validator widens its bound to the start position and no further (`mk_limits_admit_start`).
   */
  public function withStartTolerance(tolerances:Array<Float>):ValidationLimits return copy(true, tolerances);

  /** The position bounds a joint starting at `start` is held to, by the validator's own start-at-limit rule. */
  public function admittedBounds(joint:Int, start:Float, tolerance:Float):{lower:Float, upper:Float} {
    validJoint(joint);
    if (native.get_position_claimed(joint) == 0) return {lower: Math.NEGATIVE_INFINITY, upper: Math.POSITIVE_INFINITY};
    var result = TrajectoryCore.mk_limits_admit_start(native, joint, start, tolerance);
    if (result.status != 0) throw "Invalid start position or tolerance";
    return {lower: result.out_lower, upper: result.out_upper};
  }

  function copy(keepJerk:Bool, startTolerances:Null<Array<Float>>):ValidationLimits {
    var result = new ValidationLimits(jointCount, modelRevision, calibrationRevision);
    for (joint in 0...jointCount) {
      if (native.get_position_claimed(joint) != 0) {
        result.position(joint, native.get_position_lower(joint), native.get_position_upper(joint));
        if (startTolerances != null) result.native.set_position_start_tolerance(joint, startTolerances[joint]);
      }
      if ((native.get_derivative_claimed(joint) & 1) != 0) result.velocity(joint, native.get_max_velocity(joint));
      if ((native.get_derivative_claimed(joint) & 2) != 0) {
        result.acceleration(joint,
          native.get_max_acceleration(joint));
      }
      if (keepJerk && (native.get_derivative_claimed(joint) & 4) != 0) result.jerk(joint, native.get_max_jerk(joint));
      if (keepJerk && (native.get_derivative_claimed(joint) & TrajectoryCoreConstants.MK_DERIVATIVE_JERK_SUMMARY_ONLY)
        != 0) {
        result.native.set_derivative_claimed(joint,
          result.native.get_derivative_claimed(joint) | TrajectoryCoreConstants.MK_DERIVATIVE_JERK_SUMMARY_ONLY);
      }
    }
    for (order in 0...3) result.continuity(order, native.get_max_continuity_jump(order));
    result.timeResolutionNs(native.get_executor_time_resolution_ns());
    var clock = clockAdmission();
    if (keepJerk && clock != null) result.admitClockSteps(clock);
    return result;
  }

  function validJoint(joint:Int):Void {
    if (joint < 0 || joint >= jointCount) throw "Validation joint out of range";
  }

  static function validMaximum(value:Float):Void {
    if (!Math.isFinite(value) || value < 0.0) throw "Invalid nonnegative limit";
  }
}
