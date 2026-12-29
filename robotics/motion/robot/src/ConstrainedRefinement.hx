package materia.motion.robot;

import MotionKitNative;
import TrajectoryCore;
import materia.motion.kinematics.PathDriveLimits;

/** Per-coordinate position and rate bounds for constrained redundancy refinement. */
typedef RefinementLimits = {
  lower:Array<Float>,
  upper:Array<Float>,
  velocity:Array<Float>,
  acceleration:Array<Float>
}

/** Native banded QP over redundancy values and path derivatives. The caller
 * states the whole problem as linear bounds and squared linear costs at the
 * knots; exact IK then checks the resulting geometry. Drive limits apply only
 * to a timed path, and an infinite limit leaves that coordinate's rates free. */
class ConstrainedRefinement {
  /** Integral curvature energy weight; it only selects the smoothest of
   * otherwise equal fits. */
  static inline final CURVATURE_WEIGHT = 0.01;
  public static function fit(distances:Array<Float>,
      coordinateLimits:RefinementLimits,
      drives:Null<PathDriveLimits>,
      bounds:Array<mk_refinement_bound>,
      costs:Array<mk_refinement_cost>):Array<RedundancyCurve> {
    if (coordinateLimits == null) throw "Constrained refinement requires coordinate limits";
    final lower = coordinateLimits.lower;
    final upper = coordinateLimits.upper;
    final velocity = coordinateLimits.velocity;
    final acceleration = coordinateLimits.acceleration;
    final n = distances.length;
    final d = lower.length;
    if (n < 2 || d < 1 || upper.length != d || velocity.length != d || acceleration.length != d || bounds == null
      || costs == null) {
      throw "Constrained refinement requires aligned redundant coordinates";
    }
    if (drives != null && (drives.feed.length != n || drives.feedGradient.length != n))
      throw "Refinement feeds must align with sample knots";
    final limits = new mk_refinement_limits();
    limits.set_struct_size(mk_refinement_limits.byteSize());
    limits.set_coordinate_count(d);
    limits.set_curvature_weight(CURVATURE_WEIGHT);
    for (j in 0...d) {
      if (Math.isFinite(velocity[j]) != Math.isFinite(acceleration[j]))
        throw "Refinement rate limits must both be finite or both infinite";
      if (Math.isFinite(velocity[j]) && drives == null)
        throw "Finite refinement rate limits need the path's feeds";
      limits.set_max_velocity(j, velocity[j]);
      limits.set_max_acceleration(j, acceleration[j] * 0.8);
    }
    final samples:Array<mk_refinement_sample> = [];
    for (i in 0...n) {
      final sample = new mk_refinement_sample();
      sample.set_struct_size(mk_refinement_sample.byteSize());
      sample.set_s(distances[i]);
      sample.set_feed(drives == null ? 1 : drives.feed[i]);
      sample.set_feed_gradient(drives == null ? 0 : drives.feedGradient[i]);
      for (j in 0...d) {
        sample.set_lower(j, lower[j]);
        sample.set_upper(j, upper[j]);
      }
      samples.push(sample);
    }
    final solved = MotionKitNative.mk_refine_redundancy(limits, samples, bounds, costs);
    if (solved.status != TrajectoryCoreConstants.MK_OK) {
      if (drives != null) {
        for (j in 0...d) {
          var from:Null<Float> = null;
          var to:Null<Float> = null;
          for (bound in bounds) {
            if (bound.get_derivative() == 0 && bound.get_lower() == bound.get_upper()) {
              var unit = true;
              for (c in 0...d) {
                if (bound.get_coefficients(c) != (c == j ? 1 : 0)) unit = false;
              }
              if (unit && bound.get_sample() == 0) from = bound.get_lower();
              if (unit && bound.get_sample() == n - 1) to = bound.get_lower();
            }
          }
          if (from != null && to != null) {
            final travel = Math.abs(to - from);
            var seconds = 0.0;
            for (i in 0...n - 1) seconds += (distances[i + 1] - distances[i]) / drives.feed[i];
            if (travel > velocity[j] * seconds * (1 + 1e-8))
              throw 'Refinement coordinate $j cannot sustain the planned feed; sustainable feed scale at most ${velocity[j]*seconds/travel}';
          }
        }
      }
      if (solved.status == TrajectoryCoreConstants.MK_ERROR_LIMIT)
        throw "Refinement QP did not converge within its deterministic iteration budget";
      throw 'Refinement could not satisfy its constraints at the requested feed (native status ${solved.status}); change the path or feed';
    }
    return [for (j in 0...d) CubicRedundancyCurve(distances,
      [for (i in 0...n) solved.out_solutions[i].get_value(j)],
      [for (i in 0...n) solved.out_solutions[i].get_first(j)],
      lower[j],
      upper[j])];
  }
  public static function bound(sample:Int,
      coefficients:Array<Float>, lower:Float, upper:Float, derivative:Int = 0):mk_refinement_bound {
    final result = new mk_refinement_bound();
    result.set_struct_size(mk_refinement_bound.byteSize());
    result.set_sample(sample);
    result.set_derivative(derivative);
    result.set_lower(lower);
    result.set_upper(upper);
    for (i in 0...coefficients.length) result.set_coefficients(i, coefficients[i]);
    return result;
  }
  /** weight * (coefficients . x^(derivative) - target)^2, integrated over the knot's share of the path.
   * `side` (MotionKitNativeConstants.MK_COST_*) penalizes only one side's departures. */
  public static function cost(sample:Int,
      coefficients:Array<Float>,
      target:Float,
      weight:Float,
      derivative:Int = 0,
      side:Int = MotionKitNativeConstants.MK_COST_BOTH_SIDES):mk_refinement_cost {
    final result = new mk_refinement_cost();
    result.set_struct_size(mk_refinement_cost.byteSize());
    result.set_sample(sample);
    result.set_derivative(derivative);
    result.set_side(side);
    result.set_target(target);
    result.set_weight(weight);
    for (i in 0...coefficients.length) result.set_coefficients(i, coefficients[i]);
    return result;
  }
}
