package materia.motion.robot;

import materia.motion.AxisTarget;
import materia.motion.MotionOptions;
import materia.motion.axis.MotionAxis;
import materia.motion.trajectory.MotionLimits;
import materia.motion.trajectory.Trajectory;
import materia.motion.trajectory.TrajectoryState;

typedef AxisPlanRequest = {
  var targets:Array<AxisTarget>;
  var options:Null<MotionOptions>;
}

/** Joint-axis planner with immutable machine configuration and no request state. */
class AxisPlanner {
  final axes:Array<MotionAxis>;
  /** The joints that follow several axes, which the planner projects (see `MotionAxisCouplings.derived`). */
  final derived:CouplingProjection;

  /** `derived` are the joints that follow several axes (see `MotionAxisCouplings.derived`); the planner projects them. */
  public function new(axes:Array<MotionAxis>, final fixedTimestepSeconds:Float, ?derived:CouplingProjection) {
    this.axes = axes.copy();
    this.derived = derived ?? CouplingProjection.of([], 0);
  }

  /** Sets each derived joint to the sum of its terms: positions take the term offsets, deltas do not. */
  function projectDerived(values:Array<Float>, position:Bool):Void derived.complete(values, position);

  function axis(id:String):Null<MotionAxis> {
    for (value in axes) {
      if (value.id == id) return value;
    }
    return null;
  }

  public function plan(start:Array<Float>, request:AxisPlanRequest):PlanningResult {
    final targets = request.targets;
    final options = request.options;
    if (targets == null || targets.length == 0) throw "Axis move needs at least one target";
    final movedAxes:Array<MotionAxis> = [];
    final logicalGoal:Array<Float> = [];
    final seen = Map<String, Bool>();
    for (target in targets) {
      if (target == null) throw "Axis move cannot contain a null target";
      final axisValue = axis(target.axis);
      if (axisValue == null) throw 'Unknown motion axis "${target.axis}"';
      if (seen.exists(target.axis)) throw 'Axis move targets "${target.axis}" more than once';
      if (target.position < axisValue.lowerLimit || target.position
        > axisValue.upperLimit) {
        throw 'Axis "${target.axis}" target ${target.position} is outside its limits';
      }
      movedAxes.push(axisValue);
      logicalGoal.push(target.position);
      seen.set(target.axis, true);
    }
    final chosenOptions = options ?? MotionOptions();
    return {
      trajectory: planLogical(start, movedAxes, logicalGoal, resolveLimits(targets, chosenOptions)),
      report: null,
      diagnostics: []
    };
  }

  public function planJog(start:Array<Float>,
      axisValue:MotionAxis,
      velocity:Float,
      durationSeconds:Float,
      acceleration:Float):PlanningResult {
    final startLogical = axisValue.logicalPosition(start);
    final requestedEnd = startLogical + velocity * durationSeconds;
    final endLogical = Math.max(axisValue.lowerLimit, Math.min(axisValue.upperLimit, requestedEnd));
    return {
      trajectory: planLogical(start, [axisValue], [endLogical], MotionLimits(Math.abs(velocity), acceleration)),
      report: null,
      diagnostics: []
    };
  }

  public function planContinuedJog(state:TrajectoryState,
      axisValue:MotionAxis,
      velocity:Float,
      durationSeconds:Float,
      acceleration:Float):PlanningResult {
    final target = state.positions.copy();
    final logical = axisValue.logicalPosition(target);
    final end = Math.max(axisValue.lowerLimit, Math.min(axisValue.upperLimit, logical + velocity * durationSeconds));
    axisValue.writeLogicalPosition(target, end);
    final currentLogicalVelocity = axisValue.logicalPosition([for (joint in 0
      ...state.velocities.length) state.positions[joint] + state.velocities[joint]]) - logical;
    return {
      trajectory: nativeLogicalPlan(state.positions,
        state.velocities,
        state.accelerations,
        target,
        MotionLimits(Math.max(Math.abs(velocity), Math.abs(currentLogicalVelocity)), acceleration)),
      report: null,
      diagnostics: []
    };
  }

  public function planRetarget(state:TrajectoryState,
      targets:Array<AxisTarget>, options:Null<MotionOptions>):PlanningResult {
    final target = state.positions.copy();
    final seen = Map<String, Bool>();
    for (requested in targets) {
      if (requested == null) throw "Axis move cannot contain a null target";
      final axisValue = axis(requested.axis);
      if (axisValue == null) throw 'Unknown motion axis "${requested.axis}"';
      if (seen.exists(requested.axis)) throw 'Axis move targets "${requested.axis}" more than once';
      if (requested.position < axisValue.lowerLimit || requested.position
        > axisValue.upperLimit) {
        throw 'Axis "${requested.axis}" target ${requested.position} is outside its limits';
      }
      axisValue.writeLogicalPosition(target, requested.position);
      seen.set(requested.axis, true);
    }
    final limits = resolveLimits(targets, options ?? MotionOptions());
    return {
      trajectory: nativeLogicalPlan(state.positions, state.velocities, state.accelerations, target, limits),
      report: null,
      diagnostics: []
    };
  }

  /**
   * Plans in logical axis units and maps the native polynomial onto joints. The
   * limits are the axes' authored units, and every joint of an axis follows
   * that axis's one profile, so the motors of a geared or dual-motor axis stay
   * in proportion throughout the move. Joints of other axes keep `start`.
   */
  function planLogical(start:Array<Float>,
      movedAxes:Array<MotionAxis>, logicalGoal:Array<Float>, limits:MotionLimits):Trajectory {
    final target = start.copy();
    for (index in 0...movedAxes.length) movedAxes[index].writeLogicalPosition(target, logicalGoal[index]);
    var stationary = true;
    for (joint in 0...start.length) {
      if (Math.abs(target[joint] - start[joint]) > 1e-12) stationary = false;
    }
    if (stationary) return Trajectory.fromPositionSamples([0.0, fixedTimestepSeconds], [start, start]);
    return nativeLogicalPlan(start, [for (_ in start) 0.0], [for (_ in start) 0.0], target, limits);
  }

  function nativeLogicalPlan(start:Array<Float>,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      target:Array<Float>,
      limits:MotionLimits):Trajectory {
    final logicalStart:Array<Float> = [];
    final logicalVelocity:Array<Float> = [];
    final logicalAcceleration:Array<Float> = [];
    final logicalTarget:Array<Float> = [];
    final maxVelocity:Array<Float> = [];
    final maxAcceleration:Array<Float> = [];
    final maxJerk:Array<Float> = [];
    final mapped = [for (_ in start) false];
    for (axisValue in axes) {
      for (joint in axisValue.jointIndices) {
        if (mapped[joint]) throw 'Joint $joint belongs to more than one logical axis';
        mapped[joint] = true;
      }
      final primary = axisValue.jointIndices[0];
      final scale = axisValue.jointScale(0);
      logicalStart.push(axisValue.logicalPosition(start));
      logicalVelocity.push(velocity[primary] / scale);
      logicalAcceleration.push(acceleration[primary] / scale);
      logicalTarget.push(axisValue.logicalPosition(target));
      final speed = limits.maxVelocity > 0.0 ? Math.min(axisValue.maxVelocity,
        limits.maxVelocity) : axisValue.maxVelocity;
      final accel = limits.maxAcceleration > 0.0 ? Math.min(axisValue.maxAcceleration,
        limits.maxAcceleration) : axisValue.maxAcceleration;
      final jerk = limits.maxJerk > 0.0 ? limits.maxJerk : accel / fixedTimestepSeconds;
      if (speed <= 0.0 || accel <= 0.0
        || jerk <= 0.0) {
        throw 'Axis "${axisValue.id}" needs positive velocity, acceleration and jerk limits';
      }
      maxVelocity.push(speed);
      maxAcceleration.push(accel);
      maxJerk.push(jerk);
    }
    for (joint in derived.followers) mapped[joint] = true;
    for (joint in 0...start.length) {
      if (!mapped[joint]
        && (Math.abs(target[joint] - start[joint]) > 1e-12 || Math.abs(velocity[joint]) > 1e-12
        || Math.abs(acceleration[joint]) > 1e-12)) {
        throw 'Moving joint $joint needs a logical axis mapping';
      }
    }
    final native = Trajectory.generateStateToState({
      position: logicalStart,
      velocity: logicalVelocity,
      acceleration: logicalAcceleration
    },
      logicalTarget,
      {velocity: maxVelocity, acceleration: maxAcceleration, jerk: maxJerk});
    final lowered = native.segments();
    final physical:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> = [];
    for (segment in lowered) {
      final coefficients:Array<Array<Float>> = [for (_ in start) []];
      for (power in 0...segment.coefficients[0].length) {
        final values = power == 0 ? start.copy() : [for (_ in start) 0.0];
        for (index in 0...axes.length) {
          if (power == 0) axes[index].writeLogicalPosition(values, segment.coefficients[index][power]);
          else axes[index].writeLogicalDelta(values, segment.coefficients[index][power]);
        }
        projectDerived(values, power == 0);
        for (joint in 0...start.length) coefficients[joint].push(values[joint]);
      }
      physical.push({
        timeFromStartNs: segment.timeFromStartNs,
        durationNs: segment.durationNs,
        coefficients: coefficients
      });
    }
    native.dispose();
    final result = Trajectory.fromSegments(physical);
    final caps = [for (_ in start) 0.0];
    for (index in 0...axes.length) {
      final mappedCaps = [for (_ in start) 0.0];
      axes[index].writeLogicalDelta(mappedCaps, maxAcceleration[index]);
      for (joint in 0...start.length) {
        if (axes[index].containsJoint(joint)) caps[joint] = Math.abs(mappedCaps[joint]);
      }
    }
    derived.addLimits(caps);
    result.controlAcceleration = caps;
    return result;
  }

  function resolveLimits(targets:Array<AxisTarget>, options:MotionOptions):MotionLimits {
    var maxVelocity = options.maxVelocity;
    var maxAcceleration = options.maxAcceleration;
    final maxJerk = options.maxJerk;
    for (target in targets) {
      final axisValue = axis(target.axis);
      if (axisValue == null) throw 'Unknown motion axis "${target.axis}"';
      final resolvedAxis = axisValue;
      final axisVelocity = resolvedAxis.maxVelocity;
      final axisAcceleration = resolvedAxis.maxAcceleration;
      if (axisVelocity > 0.0) maxVelocity = maxVelocity <= 0.0 ? axisVelocity : Math.min(maxVelocity, axisVelocity);
      if (axisAcceleration > 0.0) {
        maxAcceleration = maxAcceleration <= 0.0
          ? axisAcceleration : Math.min(maxAcceleration,
          axisAcceleration);
      }
    }
    return MotionLimits(maxVelocity, maxAcceleration, maxJerk);
  }
}
