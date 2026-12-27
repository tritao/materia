package motionkit.trajectory;

import MotionKitNative;
import TrajectoryCore;
import std.Int64;
/** Initial joint position, velocity and acceleration for state-to-state trajectory generation. */
typedef StateToStateStart = {
  position:Array<Float>,
  velocity:Array<Float>,
  acceleration:Array<Float>
}

/** Per-joint velocity, acceleration and jerk limits for state-to-state trajectory generation. */
typedef StateToStateLimits = {
  velocity:Array<Float>,
  acceleration:Array<Float>,
  jerk:Array<Float>
}

/** Optional target velocity and phase-synchronization mode for state-to-state trajectory generation. */
typedef StateToStateOptions = {
  ?phase:Bool,
  ?targetVelocity:Array<Float>
}

/** Per-joint deviation tolerances for quintic segment merging. */
typedef MergeSegmentTolerances = {
  position:Array<Float>,
  velocity:Array<Float>,
  acceleration:Array<Float>
}

/** Per-joint kinematic limits and position bounds preserved during segment merging. */
typedef MergeSegmentLimits = {
  velocity:Array<Float>,
  acceleration:Array<Float>,
  positionLower:Array<Float>,
  positionUpper:Array<Float>
}

/** Owns a native piecewise-polynomial joint trajectory. */
@:allow(motionkit.trajectory.ExecutionPlan) @:allow(motionkit.path.NativeJointPath) @:allow(motionkit.path.PathTimeLaw) class Trajectory implements TimedJointTrajectory implements std.Disposable {
  var disposed:Bool = false;
  /** Requested joint acceleration for controlled stops; independent of physical ratings. */
  public var controlAcceleration:Null<Array<Float>> = null;

  @:allow(motionkit.planner.PathTimingStream) private function new(final owner:Ownedmk_trajectory_handle) {}

  /** Builds a native trajectory from already-timed polynomial segments. */
  public static function fromSegments(segments:Array<{
    timeFromStartNs:Int64,
    durationNs:Int64,
    coefficients:Array<Array<Float>>
  }>):Trajectory {
    if (segments == null
      || segments.length == 0 || segments[0].coefficients == null) {
      throw "Native trajectory needs segments";
    }
    final count = segments[0].coefficients.length;
    final created = TrajectoryCore.mk_trajectory_create(count);
    check(created.status, "trajectory.create");
    final result = Trajectory(created.out_trajectory);
    try {
      final value = new mk_segment();
      value.set_struct_size(mk_segment.byteSize());
      value.set_joint_count(count);
      final coefficients = new mk_joint_coefficients();
      for (segment in segments) {
        if (segment.coefficients == null
          || segment.coefficients.length != count) {
          throw "Native trajectory joint count changed";
        }
        final degree = segment.coefficients[0].length - 1;
        if (degree < 0
          || degree > TrajectoryCoreConstants.MK_MAX_DEGREE) {
          throw "Native trajectory degree is out of range";
        }
        value.set_t0_ns(segment.timeFromStartNs);
        value.set_duration_ns(segment.durationNs);
        value.set_degree(degree);
        for (joint in 0...count) {
          if (segment.coefficients[joint].length
            != degree + 1) {
            throw "Native trajectory degree changed within a segment";
          }
          for (index in 0...(degree + 1)) coefficients.set_value(index, segment.coefficients[joint][index]);
          value.set_coefficients(joint, coefficients);
        }
        check(TrajectoryCore.mk_trajectory_append_segment(result.owner.borrow(), value), "trajectory.appendSegment");
      }
      return result;
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
  }

  /** Lower these already materialized coefficients under a cubic source clock.
   * No shaping is reapplied; normal plan certification remains required.
   */
  public function retimed(clock:motionkit.path.PathTimeLaw, tolerance:Float):Trajectory {
    ensureLive();
    if (clock == null) throw "Materialized retiming requires a source clock";
    final result = MotionKitNative.mk_trajectory_retime(owner.borrow(), clock.borrow(), tolerance);
    check(result.status, "trajectory.retime");
    return Trajectory(result.out_trajectory);
  }

  /** Owned native polynomial copy of the selected joints; preserves the clock origin. */
  public function selectJoints(indices:Array<Int>):Trajectory {
    ensureLive();
    if (indices == null || indices.length == 0) throw "Joint selection needs indices";
    final count = jointCount();
    for (index in indices) {
      if (index < 0 || index >= count) throw "Joint selection index is out of range";
    }
    final made = TrajectoryCore.mk_trajectory_select_joints(owner.borrow(), indices);
    check(made.status, "trajectory.selectJoints");
    final result = Trajectory(made.out_trajectory);
    final accel = controlAcceleration;
    if (accel != null) result.controlAcceleration = [for (index in indices) accel[index]];
    return result;
  }

  /** Copy an integer-clock range and rebase its first instant to zero. */
  public function sliceTicks(begin:Int64, end:Int64):Trajectory {
    if (disposed) throw "Trajectory has been disposed";
    final made = TrajectoryCore.mk_trajectory_slice(owner.borrow(), begin, end);
    check(made.status, "trajectory.slice");
    final result = Trajectory(made.out_trajectory);
    result.controlAcceleration = controlAcceleration?.copy();
    return result;
  }

  /** A representable cut inside a polynomial, avoiding its one-sided knot states. */
  public function interiorTimeAtOrBefore(latest:Int64):Null<Int64> {
    ensureLive();
    final found = TrajectoryCore.mk_trajectory_interior_time(owner.borrow(), latest);
    check(found.status, "trajectory.interiorTime");
    return found.out_found == 0 ? null : found.out_time_ns;
  }

  /** Copy polynomial pieces in native code, without converting segments to Haxe objects.
   * This preserves each piece; the caller still certifies its joining boundaries.
   */
  public static function concatenate(parts:Array<Trajectory>):Trajectory {
    if (parts == null || parts.length == 0) throw "Trajectory concatenation needs parts";
    for (part in parts) {
      if (part == null || part.disposed) throw "Cannot concatenate a released trajectory";
    }
    final made = TrajectoryCore.mk_trajectory_create(parts[0].jointCount());
    check(made.status, "trajectory.concatenate.create");
    final result = Trajectory(made.out_trajectory);
    try {
      for (part in parts) {
        check(TrajectoryCore.mk_trajectory_append_copy(result.owner.borrow(), part.owner.borrow()),
          "trajectory.concatenate.append");
      }
      // Preserve every explicit stop policy conservatively across the joined range.
      for (part in parts) {
        final policy = part.controlAcceleration;
        if (policy == null) continue;
        if (policy.length != result.jointCount()) throw "Control acceleration count does not match the trajectory";
        final combined = result.controlAcceleration;
        if (combined == null) result.controlAcceleration = policy.copy();
        else for (joint in 0...policy.length) combined[joint] = Math.min(combined[joint], policy[joint]);
      }
      return result;
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
  }

  /** Builds a degree-1 trajectory directly from authored positions. */
  public static function fromPositionSamples(times:Array<Float>, positions:Array<Array<Float>>):Trajectory {
    if (times == null || positions == null || times.length < 2 || times.length != positions.length
      || positions[0] == null) {
      throw "Native trajectory needs at least two position samples";
    }
    final count = positions[0].length;
    if (count < 1 || count > TrajectoryCoreConstants.MK_MAX_JOINTS) throw "Native trajectory exceeds the joint limit";
    final samples:Array<mk_sample> = [];
    var previous = Int64.ofInt(-1);
    for (index in 0...times.length) {
      if (positions[index] == null
        || positions[index].length != count) {
        throw "Native trajectory position count changed";
      }
      final time = nanoseconds(times[index]);
      if (Int64.compare(time, previous) <= 0) {
        var duplicate = Int64.compare(time, previous) == 0;
        if (duplicate) {
          for (joint in 0...count) {
            if (positions[index][joint]
              != positions[index - 1][joint]) {
              duplicate = false;
            }
          }
        }
        if (duplicate) continue;
        throw "Native trajectory has conflicting or decreasing sample times after nanosecond rounding";
      }
      final value = new mk_sample();
      value.set_struct_size(mk_sample.byteSize());
      value.set_time_ns(time);
      value.set_joint_count(count);
      for (joint in 0...count) {
        if (!Math.isFinite(positions[index][joint])) throw "Non-finite trajectory position";
        value.set_position(joint, positions[index][joint]);
      }
      samples.push(value);
      previous = time;
    }
    if (samples.length < 2) throw "Native trajectory needs two distinct sample times";
    final created = TrajectoryCore.mk_trajectory_from_samples(count, samples);
    check(created.status, "trajectory.fromSamples");
    return Trajectory(created.out_trajectory);
  }

  /**
   * Offline, jerk-limited synchronized state-to-state motion. With `phase`,
   * every joint follows one profile scaled to its distance, so a move from
   * rest to rest is a straight line in joint space (a planned edge).
   * `targetVelocity` (default rest) lets the motion pass its target moving.
   */
  public static function generateStateToState(start:StateToStateStart,
      targetPosition:Array<Float>,
      limits:StateToStateLimits,
      ?options:StateToStateOptions):Trajectory {
    if (start == null || limits == null) throw "Invalid generated trajectory joint count";
    final currentPosition = start.position;
    final currentVelocity = start.velocity;
    final currentAcceleration = start.acceleration;
    final maximumVelocity = limits.velocity;
    final maximumAcceleration = limits.acceleration;
    final maximumJerk = limits.jerk;
    final phase = options?.phase ?? false;
    final targetVelocity = options?.targetVelocity;
    if (currentPosition == null || currentPosition.length < 1 || currentPosition.length
      > TrajectoryCoreConstants.MK_MAX_JOINTS) {
      throw "Invalid generated trajectory joint count";
    }
    final count = currentPosition.length;
    for (values in [
      currentVelocity,
      currentAcceleration,
      targetPosition,
      maximumVelocity,
      maximumAcceleration,
      maximumJerk
    ]) {
      if (values == null || values.length != count) throw "Generated trajectory vector count mismatch";
    }
    if (targetVelocity != null && targetVelocity.length != count) throw "Generated trajectory vector count mismatch";
    final request = new mk_state_to_state_request();
    request.set_struct_size(mk_state_to_state_request.byteSize());
    request.set_joint_count(count);
    request.set_synchronization(phase
      == true ? MotionKitNativeConstants.MK_SYNCHRONIZATION_PHASE : MotionKitNativeConstants.MK_SYNCHRONIZATION_TIME);
    request.set_control_mode(MotionKitNativeConstants.MK_CONTROL_POSITION);
    for (joint in 0...count) {
      request.set_current_position(joint, currentPosition[joint]);
      request.set_current_velocity(joint, currentVelocity[joint]);
      request.set_current_acceleration(joint, currentAcceleration[joint]);
      request.set_target_position(joint, targetPosition[joint]);
      request.set_target_velocity(joint, targetVelocity == null ? 0.0 : targetVelocity[joint]);
      request.set_target_acceleration(joint, 0.0);
      request.set_max_velocity(joint, maximumVelocity[joint]);
      request.set_max_acceleration(joint, maximumAcceleration[joint]);
      request.set_max_jerk(joint, maximumJerk[joint]);
    }
    final created = MotionKitNative.mk_generate_state_to_state(request);
    check(created.status, 'trajectory.generateStateToState (Ruckig ${created.out_ruckig_result})');
    return Trajectory(created.out_trajectory);
  }

  /** Whole-interval position enclosure; null when finite bounds cannot be represented. */
  public function positionBounds(startNs:Int64, endNs:Int64):Null<{lower:Array<Float>, upper:Array<Float>}> {
    ensureLive();
    final bounds = new mk_position_bounds();
    bounds.set_struct_size(mk_position_bounds.byteSize());
    final status = TrajectoryCore.mk_trajectory_position_bounds(owner.borrow(), startNs, endNs, bounds);
    if (status == TrajectoryCoreConstants.MK_ERROR_UNSUPPORTED) return null;
    check(status, "trajectory.positionBounds");
    return {
      lower: [for (joint in 0...bounds.get_joint_count()) bounds.get_lower(joint)],
      upper: [for (joint in 0...bounds.get_joint_count()) bounds.get_upper(joint)]
    };
  }

  /** Native piece count without copying coefficient arrays. */
  public function segmentCount():Int {
    ensureLive();
    final count = TrajectoryCore.mk_trajectory_segment_count(owner.borrow());
    check(count.status, "trajectory.segmentCount");
    return count.out_segment_count;
  }

  /** Copies polynomial coefficients for submission to an executor. */
  public function segments():Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> {
    ensureLive();
    final count = TrajectoryCore.mk_trajectory_segment_count(owner.borrow());
    check(count.status, "trajectory.segmentCount");
    final segmentCount = count.out_segment_count;
    final result:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> = [];
    final native = new mk_segment();
    native.set_struct_size(mk_segment.byteSize());
    for (index in 0...segmentCount) {
      check(TrajectoryCore.mk_trajectory_get_segment(owner.borrow(), index, native), "trajectory.segment");
      final joints = native.get_joint_count();
      final degreeCount = native.get_degree() + 1;
      final coefficients:Array<Array<Float>> = [];
      for (joint in 0...joints) {
        final source = native.get_coefficients(joint);
        final row:Array<Float> = [];
        row.resize(degreeCount);
        for (degree in 0...degreeCount) row[degree] = source.get_value(degree);
        coefficients.push(row);
      }
      result.push({
        timeFromStartNs: native.get_t0_ns(),
        durationNs: native.get_duration_ns(),
        coefficients: coefficients
      });
    }
    return result;
  }

  /**
    A copy whose coupled joints are exactly the sum of their terms (`follower = ratio * leader + offset`, summed
    over its terms): `followers`, `leaders`, `ratios` and `offsets` list the terms grouped by follower, each
    follower after the joints it follows. Done in native memory: a long trajectory has millions of coefficients.
   **/
  public function projectCouplings(followers:Array<Int>,
      leaders:Array<Int>, ratios:Array<Float>, offsets:Array<Float>):Trajectory {
    ensureLive();
    if (followers.length != leaders.length || followers.length != ratios.length
      || followers.length != offsets.length) {
      throw "Coupling terms must list a follower, leader, ratio and offset each";
    }
    final created = MotionKitNative.mk_project_couplings(owner.borrow(), followers, leaders, ratios, offsets);
    check(created.status, "trajectory.projectCouplings");
    return Trajectory(created.out_trajectory);
  }

  /**
    A copy in which runs of segments are one quintic each where that quintic stays within the per-joint tolerances of
    what it replaces (see `mk_merge_segments`): a path lowered to hundreds of short segments a second becomes a few
    hundred, which fit a robot's queue and a device's link. Joints that follow others are to be projected again after.
   **/
  public function mergeSegments(tolerances:MergeSegmentTolerances,
      limits:MergeSegmentLimits,
      maxSeconds:Float):Trajectory {
    ensureLive();
    final positionTolerance = tolerances.position;
    final velocityTolerance = tolerances.velocity;
    final accelerationTolerance = tolerances.acceleration;
    final velocityLimit = limits.velocity;
    final accelerationLimit = limits.acceleration;
    final positionLower = limits.positionLower;
    final positionUpper = limits.positionUpper;
    final count = positionTolerance.length;
    if (velocityTolerance.length != count || accelerationTolerance.length != count || velocityLimit.length != count
      || accelerationLimit.length != count || positionLower.length != count || positionUpper.length
      != count) {
      throw "Merging segments needs a position, velocity and acceleration tolerance and limit and position bounds for each joint";
    }
    final created = MotionKitNative.mk_merge_segments(owner.borrow(),
      positionTolerance,
      velocityTolerance,
      accelerationTolerance,
      velocityLimit,
      accelerationLimit,
      positionLower,
      positionUpper,
      maxSeconds);
    check(created.status, "trajectory.mergeSegments");
    return Trajectory(created.out_trajectory);
  }

  /** Merge within joint-position allowances and physical bounds, including jerk when claimed.
   * Derivative error bounds use each candidate's actual duration.
   */
  public function mergePositionBudget(positionTolerance:Array<Float>,
      velocityLimit:Array<Float>,
      accelerationLimit:Array<Float>,
      positionLower:Array<Float>,
      positionUpper:Array<Float>,
      maxSeconds:Float,
      ?jerkLimit:Array<Float>):Trajectory {
    ensureLive();
    final count = positionTolerance.length;
    if (velocityLimit.length != count || accelerationLimit.length != count || positionLower.length != count
      || positionUpper.length != count) {
      throw "Position-budget merging needs matching joint arrays";
    }
    if (jerkLimit != null && jerkLimit.length != count) throw "Position-budget merging needs one jerk bound per joint";
    final jerk = jerkLimit ?? [for (_ in 0...count) Math.POSITIVE_INFINITY];
    final created = MotionKitNative.mk_merge_segments_position_budget(owner.borrow(),
      positionTolerance,
      velocityLimit,
      accelerationLimit,
      jerk,
      positionLower,
      positionUpper,
      maxSeconds);
    check(created.status, "trajectory.mergePositionBudget");
    return Trajectory(created.out_trajectory);
  }

  /** The most impulses one joint's shaper may have (`MK_MAX_SHAPER_IMPULSES`). */
  public static inline final MAX_SHAPER_IMPULSES:Int = 8;

  /**
    A copy convolved with an input shaper (see `mk_shape_trajectory`): joint `j` is the sum of its original motion
    delayed by each of `delays[j]`, weighted by `amplitudes[j]` (positive, adding up to 1). The motion is held at rest
    beyond its ends, so the copy is as much longer as the longest delay. Joints that follow others are to be projected
    again afterwards.
   **/
  public function shape(delays:Array<Array<Float>>, amplitudes:Array<Array<Float>>):Trajectory {
    ensureLive();
    final count = delays.length;
    if (amplitudes.length != count) throw "Shaping needs delays and amplitudes for each joint";
    final counts:Array<Int> = [];
    final flatDelays:Array<Float> = [];
    final flatAmplitudes:Array<Float> = [];
    for (joint in 0...count) {
      final impulses = delays[joint].length;
      if (impulses < 1 || impulses > MAX_SHAPER_IMPULSES
        || amplitudes[joint].length != impulses) {
        throw "A joint's shaper needs between one and "
          + MAX_SHAPER_IMPULSES + " impulses, each with a delay and an amplitude";
      }
      counts.push(impulses);
      for (slot in 0...MAX_SHAPER_IMPULSES) {
        flatDelays.push(slot < impulses ? delays[joint][slot] : 0.0);
        flatAmplitudes.push(slot < impulses ? amplitudes[joint][slot] : 0.0);
      }
    }
    final created = MotionKitNative.mk_shape_trajectory(owner.borrow(), counts, flatDelays, flatAmplitudes);
    check(created.status, "trajectory.shape");
    return Trajectory(created.out_trajectory);
  }

  /**
    A copy in which joint `joint` runs `leadSeconds` ahead of itself, the lead taken on its velocity averaged over
    `windowSeconds`: an extruder's pressure advance. The joints that follow it are to be projected again afterwards.
   **/
  public function advanceJoint(joint:Int, leadSeconds:Float, windowSeconds:Float):Trajectory {
    ensureLive();
    final created = MotionKitNative.mk_advance_joint(owner.borrow(), joint, leadSeconds, windowSeconds);
    check(created.status, "trajectory.advanceJoint");
    return Trajectory(created.out_trajectory);
  }

  /** Pressure advance with the true continuous-motion origin and end flag.
   * The caller retains filter context and crops artificial context edges.
   */
  public function advanceJointContext(joint:Int,
      leadSeconds:Float,
      windowSeconds:Float,
      origin:Int64,
      finalContext:Bool):Trajectory {
    ensureLive();
    final created = MotionKitNative.mk_advance_joint_context(owner.borrow(),
      joint,
      leadSeconds,
      windowSeconds,
      origin,
      finalContext ? 1 : 0);
    check(created.status, "trajectory.advanceJointContext");
    return Trajectory(created.out_trajectory);
  }

  /** Evaluates the same native state while copying only joint positions into caller-owned storage. */
  public function evaluatePositionsInto(timeSeconds:Float, positions:Array<Float>):Void {
    ensureLive();
    final state = TrajectoryStateBuffer.acquire();
    defer TrajectoryStateBuffer.release();
    check(TrajectoryCore.mk_trajectory_evaluate(owner.borrow(), nanoseconds(timeSeconds), state),
      "trajectory.evaluate");
    TrajectoryStateBuffer.copyPositionsInto(positions);
  }

  /** Evaluates the same native state while copying only joint positions. */
  public function evaluatePositions(timeSeconds:Float):Array<Float> {
    final result:Array<Float> = [];
    evaluatePositionsInto(timeSeconds, result);
    return result;
  }

  public function evaluate(timeSeconds:Float):TrajectoryState {
    return evaluateNanoseconds(nanoseconds(timeSeconds));
  }

  /** Evaluate on the executor clock without losing nanoseconds through a floating timestamp. */
  public function evaluateNanoseconds(timeNs:Int64):TrajectoryState {
    ensureLive();
    final state = TrajectoryStateBuffer.acquire();
    defer TrajectoryStateBuffer.release();
    check(TrajectoryCore.mk_trajectory_evaluate(owner.borrow(), timeNs, state), "trajectory.evaluate");
    final result = TrajectoryStateBuffer.copyOut();
    return result;
  }

  /** Degree-1 uses chord differences; degree 0 and degree >= 2 use analytic derivatives. */
  public function estimatePathDerivatives(timeSeconds:Float, windowSeconds:Float):PathDerivativeEstimate {
    ensureLive();
    final estimate = new mk_path_derivative_estimate();
    estimate.set_struct_size(mk_path_derivative_estimate.byteSize());
    check(TrajectoryCore.mk_trajectory_estimate_path_derivatives(owner.borrow(),
      nanoseconds(timeSeconds),
      nanoseconds(windowSeconds),
      estimate),
      "trajectory.estimatePathDerivatives");
    return PathDerivativeEstimate(estimate);
  }

  public function durationSeconds():Float {
    return Int64.toFloat(durationNanoseconds()) * 1e-9;
  }

  public function durationNanoseconds():Int64 {
    ensureLive();
    final result = TrajectoryCore.mk_trajectory_duration_ns(owner.borrow());
    check(result.status, "trajectory.duration");
    return result.out_duration_ns;
  }

  public function duration():Float return durationSeconds();

  public function jointCount():Int {
    ensureLive();
    final result = TrajectoryCore.mk_trajectory_joint_count(owner.borrow());
    check(result.status, "trajectory.jointCount");
    return result.out_joint_count;
  }

  public function validate(limits:ValidationLimits):ValidationReport {
    ensureLive();
    if (limits.jointCount != jointCount()) throw "Validation joint count mismatch";
    final report = new mk_validation_report();
    report.set_struct_size(mk_validation_report.byteSize());
    check(TrajectoryCore.mk_validate(owner.borrow(), limits.nativeValue(), report), "trajectory.validate");
    return ValidationReport(report);
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }

  static final NANOS_PER_SECOND:Int64 = Int64.ofInt(1000000000);

  public static function nanoseconds(seconds:Float):Int64 {
    if (!Math.isFinite(seconds)
      || seconds < 0.0 || seconds > 2e9) {
      throw "Trajectory time must be finite and non-negative";
    }
    // Round only the fractional second as a 32-bit value. Rounding the full
    // nanosecond Float can overflow 32-bit Int at 2.147 s and can misround a
    // decimal time such as 2.21 s by one nanosecond.
    var whole = seconds.toInt();
    var fraction = ((seconds - whole) * 1e9 + 0.5).toInt();
    if (fraction == 1000000000) {
      whole++;
      fraction = 0;
    }
    return Int64.add(Int64.mul(Int64.ofInt(whole), NANOS_PER_SECOND), Int64.ofInt(fraction));
  }

  static function check(status:Int, operation:String):Void {
    if (status != TrajectoryCoreConstants.MK_OK) throw '$operation failed with MotionKit error $status';
  }

  function ensureLive():Void {
    if (disposed) throw "Native trajectory has been disposed";
  }
}
