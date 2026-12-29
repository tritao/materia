package materia.motion.robot;

/** Conservative planning bounds for the box average and endpoint taper used by `Trajectory.advanceJoint`.
 * The executed quintic approximation must still pass continuous trajectory validation.
 */
class PressureAdvanceLimits {
  public static function planning(velocity:Float, acceleration:Float, jerk:Float, lead:Float, window:Float):{
    velocity:Float,
    acceleration:Float,
    jerk:Float
  } {
    if (!Math.isFinite(velocity) || velocity <= 0
      || !Math.isFinite(acceleration) || acceleration <= 0 || !Math.isFinite(jerk) || jerk <= 0 || !Math.isFinite(lead)
      || lead < 0 || !Math.isFinite(window) || window <= 0) {
      throw "Invalid pressure-advance drive limits or timing";
    }
    if (lead == 0) return {velocity: velocity, acceleration: acceleration, jerk: jerk};
    // Match the native transform's nanosecond-rounded half window, including its one-nanosecond minimum.
    final w = 2 * Math.max(1, Math.floor(window * 0.5e9 + 0.5)) * 1e-9;
    // For s(x)=10x^3-15x^4+6x^5: max |s'|=15/8 and max |s''|=10/sqrt(3).
    // The taper is a product of two such ramps, including when their windows overlap.
    final first = 15.0 / (4.0 * w);
    final second = (20.0 / Math.sqrt(3.0) + 225.0 / 32.0) / (w * w);
    // The product's third derivative is bounded by 2*max|s'''|+6*max|s'|*max|s''|,
    // with max |s'''|=60/w^3 for one quintic ramp.
    final third = (120.0 + 112.5 / Math.sqrt(3.0)) / (w * w * w);
    // The box average m has |m|<=V, |m'|<=min(A,2V/w), |m''|<=2A/w.
    // Thus (q+K*m*taper)' and '' obey the following bounds even at acceleration jumps.
    final rate = Math.min(acceleration, 2 * velocity / w);
    final advancedVelocity = velocity + lead * (rate + velocity * first);
    final advancedAcceleration = acceleration + lead * (2 * acceleration / w + 2 * rate * first + velocity * second);
    // m'''=(q'''(t+w/2)-q'''(t-w/2))/w, hence |m'''|<=2J/w.
    // (q+K*m*taper)'''=q'''+K*(m'''*taper+3*m''*taper'+3*m'*taper''+m*taper''').
    final advancedJerk = jerk
      + lead * (2 * jerk / w + 6 * acceleration / w * first + 3 * rate * second + velocity * third);
    final scale = Math.min(Math.min(velocity / advancedVelocity, acceleration / advancedAcceleration),
      jerk / advancedJerk);
    if (!Math.isFinite(scale) || scale <= 0) throw "Pressure-advance planning bounds overflow";
    // Every term is positively homogeneous in V/A/J. Reserve against the
    // stated drive ceiling, rather than inventing a jerk from its acceleration.
    return {velocity: velocity * scale, acceleration: acceleration * scale, jerk: jerk * scale};
  }
}
