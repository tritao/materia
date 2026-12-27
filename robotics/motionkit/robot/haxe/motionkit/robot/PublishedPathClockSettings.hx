package motionkit.robot;

import motionkit.trajectory.Trajectory;
import robotkit.execution.PathClockPolicy;
import std.Int64;

/** Deployment clock and publication reserve. Certification uses the actual
 * submitted coefficients and physical drive bounds in the native owner.
 */
class PublishedPathClockSettings {
  public final ownerPeriodNs:Int64;
  public final widthPeriods:Int;
  public final derivativeMargin:Float;
  public final guardNs:Int64;
  /** Source-time lookahead reserved for a normal-planner rest start. */
  public final restartHorizonSeconds:Float;

  public function new(ownerPeriodSeconds:Float,
      widthPeriods:Int,
      derivativeMargin:Float,
      restartHorizonSeconds:Float = 1.0) {
    if (!Math.isFinite(ownerPeriodSeconds) || ownerPeriodSeconds < 1e-9 || ownerPeriodSeconds
      > 1) {
      throw "Publication clock needs a deployment owner period between one ns and one second";
    }
    // Share the public policy's width and reserve validation.
    new PathClockPolicy(widthPeriods, Int64.ofInt(1), derivativeMargin);
    if (!Math.isFinite(restartHorizonSeconds) || restartHorizonSeconds <= 0 || !Math.isFinite(2 / restartHorizonSeconds)
      || !Math.isFinite(4 / (restartHorizonSeconds * restartHorizonSeconds)) || 4 / (restartHorizonSeconds
      * restartHorizonSeconds) <= 0) {
      throw "Published restart needs a finite positive source lookahead";
    }
    this.restartHorizonSeconds = restartHorizonSeconds;
    ownerPeriodNs = Trajectory.nanoseconds(ownerPeriodSeconds);
    this.widthPeriods = widthPeriods;
    this.derivativeMargin = derivativeMargin;
    // 1.5 box widths cover every previous rate history. One owner period
    // covers detection of the primary boundary before selecting its stop.
    // The validated period is <=1e9 ns and width <=8192, so this integer
    // product is <=12289e9, below 2^53 and exactly represented in binary64.
    guardNs = Int64.fromFloat(Int64.toFloat(ownerPeriodNs) * (Math.ceil(1.5 * widthPeriods) + 1));
  }

  public function minimumWindowSeconds():Float return Int64.toFloat(Int64.add(guardNs, ownerPeriodNs)) * 1e-9;

  /** Mirror the native FIR's binary64 derivative envelope, with an additional
   * arithmetic allowance for computing it here. Final publication admission
   * uses the native certificate against the actual executed coefficients.
   */
  public function derivativeBounds():{first:Float, second:Float} {
    var epsilon = 2.220446049250313e-16;
    var error = (24 * widthPeriods + 64) * epsilon, gamma = error / (1 - error);
    var seconds = Int64.toFloat(ownerPeriodNs) * 1e-9 * widthPeriods;
    return {
      first: (0.75 + 6 * gamma * widthPeriods) / seconds * (1 + 32 * epsilon),
      second: (2 + 24 * gamma * widthPeriods * widthPeriods) / (seconds * seconds) * (1 + 32 * epsilon)
    };
  }

  /** A triangular scalar acceleration ramp changes rate 0->1 in one
   * lookahead horizon and consumes half that horizon in source distance.
   * These are clock derivatives (1/s, 1/s²), not invented drive ratings.
   */
  public function restartBounds():{acceleration:Float, jerk:Float} return {
    acceleration: 2 / restartHorizonSeconds,
    jerk: 4 / (restartHorizonSeconds * restartHorizonSeconds)
  };

  /** Chain rule for the rest-start clock followed by the executor filter. */
  public function planningDerivativeBounds():{first:Float, second:Float} {
    var outer = derivativeBounds(), inner = restartBounds();
    return {
      first: outer.first + inner.acceleration,
      second: outer.second + inner.jerk + 3 * outer.first * inner.acceleration
    };
  }

  /** Largest common time scale for a rest-to-rest source generated with V/A/J.
   * Regenerate with V*r, A*r², J*r³. The three nonnegative chain-rule envelopes
   * are monotone in r; this is a bounded scalar root solve before publication,
   * never a request-time trajectory retry or a change to physical drive claims.
   */
  public function sourceDerivativeScale(v:Float,
      a:Float, j:Float, physicalV:Float, physicalA:Float, physicalJ:Float):Float {
    for (value in [v, a, j, physicalV, physicalA, physicalJ]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Published moving rows need explicit finite positive V/A/J";
      }
    }
    var d = planningDerivativeBounds(), keep = 1 - derivativeMargin - 512 * 2.220446049250313e-16;
    var V = physicalV * keep, A = physicalA * keep, J = physicalJ * keep;
    function fits(scale:Float):Bool {
      var velocity = scale * v, acceleration = (scale * a) * scale, jerk = ((scale * j) * scale) * scale;
      return velocity <= V
        && acceleration + velocity * d.first <= A && jerk + 3 * acceleration * d.first + velocity * d.second <= J;
    }
    if (fits(1)) return 1;
    // Each individual nonnegative term gives a necessary upper bound. Starting
    // there gives relative binary64 resolution even for a small feasible scale.
    var high = Math.min(1, Math.min(V / v, Math.min(A / v / d.first, J / v / d.second)));
    high = Math.min(high, Math.min(Math.sqrt(A / a), Math.sqrt(J / a / (3 * d.first))));
    high = Math.min(high, Math.pow(J / j, 1.0 / 3.0));
    if (!Math.isFinite(high) || high <= 0) throw "Published source derivative reserve is not representable";
    var low = 0.0;
    for (_ in 0...64) {
      var middle = low + (high - low) / 2;
      if (middle == low || middle == high) break;
      if (fits(middle)) low = middle;
      else high = middle;
    }
    low *= 1 - 512 * 2.220446049250313e-16;
    if (low <= 0 || !fits(low)) throw "Published source has no representable derivative reserve";
    return low;
  }

  public function policy(durationNs:Int64, endsAtRest:Bool, restartFromHeld:Bool = false):PathClockPolicy {
    var primary = endsAtRest ? durationNs : Int64.sub(durationNs, guardNs);
    if (Int64.compare(primary,
      Int64.ofInt(0)) <= 0) {
      throw "Published moving window is too short for its certified clock stop support";
    }
    return new PathClockPolicy(widthPeriods, primary, derivativeMargin, restartFromHeld);
  }
}
