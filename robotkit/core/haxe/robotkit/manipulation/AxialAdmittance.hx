package robotkit.manipulation;

/**
 * One-dimensional seating admittance in SI units. Positive displacement presses
 * into the fixture; measuredForceN is the opposing projected contact force.
 * Virtual mass and damping define M*x'' + B*x' = targetForceN-measuredForceN.
 * Each sample holds that force constant, with bounded acceleration, speed and
 * absolute travel. Clipping travel clears outward velocity (no windup).
 *
 * This is a control law, not a robot command source. Its owner must require
 * fresh force/pose feedback, enforce independent load limits and deadlines,
 * and validate the resulting robot motion before issuing a target.
 */
class AxialAdmittance {
  public final targetForceN:Float;
  public final lowerM:Float;
  public final upperM:Float;
  public final maxStepSeconds:Float;
  final massKg:Float;
  final dampingNsPerM:Float;
  final rate:Float;
  public final maxSpeedMps:Float;
  public final maxAccelerationMps2:Float;
  public var displacementM(default, null):Float = 0.0;
  public var velocityMps(default, null):Float = 0.0;

  public function new(massKg:Float, dampingNsPerM:Float, targetForceN:Float,
      maxSpeedMps:Float, maxAccelerationMps2:Float, lowerM:Float, upperM:Float, maxStepSeconds:Float) {
    for (value in [massKg, dampingNsPerM, maxSpeedMps, maxAccelerationMps2, maxStepSeconds])
      if (!Math.isFinite(value) || value <= 0) throw "Axial admittance needs finite positive dynamics and rate limits";
    if (!Math.isFinite(targetForceN) || targetForceN < 0 || !Math.isFinite(lowerM) || !Math.isFinite(upperM) ||
        lowerM > 0 || upperM < 0 || lowerM >= upperM)
      throw "Axial admittance needs a nonnegative target force and finite travel containing zero";
    rate = dampingNsPerM/massKg;
    if (!Math.isFinite(rate) || rate <= 0) throw "Axial admittance dynamics exceed the numeric range";
    this.massKg = massKg; this.dampingNsPerM = dampingNsPerM; this.targetForceN = targetForceN;
    this.maxSpeedMps = maxSpeedMps; this.maxAccelerationMps2 = maxAccelerationMps2;
    this.lowerM = lowerM; this.upperM = upperM; this.maxStepSeconds = maxStepSeconds;
  }

  // Stable forms near zero avoid subtracting nearly equal floating-point values.
  function response(seconds:Float):Float {
    var t = rate*seconds;
    return t < 1e-5 ? seconds*(1-t/2+t*t/6-t*t*t/24) : (1-Math.exp(-t))/rate;
  }
  function integratedResponse(seconds:Float):Float {
    var t = rate*seconds;
    return t < 1e-4 ? seconds*seconds*(0.5-t/6+t*t/24-t*t*t/120) : (seconds-response(seconds))/rate;
  }
  static function clamp(value:Float, lower:Float, upper:Float):Float return Math.max(lower, Math.min(upper, value));

  /** Independent zero-state controller with the same immutable tuning. */
  public function fresh():AxialAdmittance return new AxialAdmittance(massKg, dampingNsPerM, targetForceN,
    maxSpeedMps, maxAccelerationMps2, lowerM, upperM, maxStepSeconds);

  /** Invalid samples fail atomically; callers must stop motion rather than reusing the last result. */
  public function advance(measuredForceN:Float, seconds:Float):Void {
    if (!Math.isFinite(measuredForceN) || !Math.isFinite(seconds) || seconds <= 0 || seconds > maxStepSeconds)
      throw "Axial admittance needs finite force feedback and a positive bounded sample interval";
    var effort = targetForceN-measuredForceN-dampingNsPerM*velocityMps;
    if (!Math.isFinite(effort)) throw "Axial admittance force arithmetic exceeds the numeric range";
    var acceleration = clamp(effort/massKg, -maxAccelerationMps2, maxAccelerationMps2);
    var velocity = velocityMps+acceleration*response(seconds);
    var displacement = velocityMps*seconds+acceleration*integratedResponse(seconds);
    if (Math.abs(velocity) > maxSpeedMps) {
      var bound = velocity > 0 ? maxSpeedMps : -maxSpeedMps;
      var fraction = clamp((bound-velocityMps)*rate/acceleration, 0, 1);
      var log = fraction < 1e-5 ? -fraction*(1+fraction/2+fraction*fraction/3) : Math.log(1-fraction);
      var hit = clamp(-log/rate, 0, seconds);
      displacement = velocityMps*hit+acceleration*integratedResponse(hit)+bound*(seconds-hit);
      velocity = bound;
    }
    var next = displacementM+displacement;
    if (!Math.isFinite(next) || !Math.isFinite(velocity)) throw "Axial admittance state exceeds the numeric range";
    next = clamp(next, lowerM, upperM);
    if ((next == lowerM && velocity < 0) || (next == upperM && velocity > 0)) velocity = 0;
    displacementM = next; velocityMps = velocity;
  }
}
