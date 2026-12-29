import materia.motion.robot.PressureAdvanceLimits;

/** Exercises the derivative bounds against an independently evaluated smooth rest-to-rest feed. */
class PressureAdvanceLimitsTests {
  public static function main():Void {
    var checks = 0;
    for (window in [0.002, 0.04, 0.2]) {
      for (lead in [0.0, 0.001, 0.04, 1.0]) {
        for (ratio in [
          0.1,
          0.5,
          1.0,
          1.5,
          2.0,
          10.0
        ]) {
          final duration = window * ratio;
          final driveV = 2.0;
          final driveA = 70.0;
          final driveJ = 5000.0; // Explicit synthetic drive ceiling.
          final bounds = PressureAdvanceLimits.planning(driveV, driveA, driveJ, lead, window);
          final peak = Math.min(Math.min(bounds.velocity, bounds.acceleration * duration / Math.PI),
            bounds.jerk * duration * duration / (2 * Math.PI * Math.PI));
          function state(t:Float):{p:Float, v:Float, a:Float, j:Float} {
            if (t <= 0) return {p: 0, v: 0, a: 0, j: 0};
            if (t >= duration) return {p: peak * duration / 2, v: 0, a: 0, j: 0};
            final phase = 2 * Math.PI * t / duration;
            return {
              p: peak * (t / 2 - duration * Math.sin(phase) / (4 * Math.PI)),
              v: peak * (1 - Math.cos(phase)) / 2,
              a: peak * Math.PI * Math.sin(phase) / duration,
              j: 2 * peak * Math.PI * Math.PI * Math.cos(phase) / (duration * duration)
            };
          }
          function ramp(x:Float):{v:Float, d:Float, dd:Float, ddd:Float} {
            if (x >= 1) return {v: 1, d: 0, dd: 0, ddd: 0};
            return {
              v: x * x * x * (10 + x * (-15 + 6 * x)),
              d: 30 * x * x * (1 - x) * (1 - x) / window,
              dd: 60 * x * (1 - x) * (1 - 2 * x) / (window * window),
              ddd: 60 * (1 - 6 * x + 6 * x * x) / (window * window * window)
            };
          }
          for (i in 0...1001) {
            final t = duration * i / 1000;
            final q = state(t);
            final left = state(t - window / 2);
            final right = state(t + window / 2);
            final u = ramp(t / window);
            final v = ramp((duration - t) / window);
            final taper = u.v * v.v;
            final first = u.d * v.v - u.v * v.d;
            final second = u.dd * v.v - 2 * u.d * v.d + u.v * v.dd;
            final third = u.ddd * v.v - 3 * u.dd * v.d + 3 * u.d * v.dd - u.v * v.ddd;
            final mean = (right.p - left.p) / window;
            final rate = (right.v - left.v) / window;
            final slope = (right.a - left.a) / window;
            final speed = q.v + lead * (rate * taper + mean * first);
            final acceleration = q.a + lead * (slope * taper + 2 * rate * first + mean * second);
            final jerk = q.j
              + lead * ((right.j - left.j) / window * taper + 3 * slope * first + 3 * rate * second + mean * third);
            if (Math.abs(speed) > driveV + 1e-10 || Math.abs(acceleration) > driveA + 1e-10 || Math.abs(jerk)
              > driveJ + 1e-8) {
              throw 'Advance exceeds drive at lead=$lead, window=$window, duration=$duration, t=$t';
            }
            checks += 3;
          }
        }
      }
    }
    final off = PressureAdvanceLimits.planning(2, 70, 5000, 0, 0.04);
    if (off.velocity != 2 || off.acceleration != 70 || off.jerk != 5000) throw "Disabled advance reserves capacity";
    final rounded = PressureAdvanceLimits.planning(2, 70, 5000, 0.04, 1.5e-9);
    final tick = PressureAdvanceLimits.planning(2, 70, 5000, 0.04, 2e-9);
    if (rounded.velocity != tick.velocity || rounded.acceleration != tick.acceleration
      || rounded.jerk != tick.jerk) {
      throw "Planning and native half-window rounding disagree";
    }
    final base = PressureAdvanceLimits.planning(2, 70, 5000, 0.04, 0.04);
    final scaled = PressureAdvanceLimits.planning(20, 700, 50000, 0.04, 0.04);
    if (Math.abs(scaled.velocity / base.velocity - 10) > 1e-12 || Math.abs(scaled.acceleration / base.acceleration - 10)
      > 1e-12 || Math.abs(scaled.jerk / base.jerk - 10) > 1e-12) {
      throw "Drive unit scaling changes the reserve";
    }
    for (bad in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      var refused = false;
      try PressureAdvanceLimits.planning(2, 70, 5000, 0.04, bad) catch (_:Exception) refused = true;
      if (!refused) throw 'Invalid window accepted: $bad';
      refused = false;
      try PressureAdvanceLimits.planning(bad, 70, 5000, 0.04, 0.04) catch (_:Exception) refused = true;
      if (!refused) throw 'Invalid drive velocity accepted: $bad';
      refused = false;
      try PressureAdvanceLimits.planning(2, bad, 5000, 0.04, 0.04) catch (_:Exception) refused = true;
      if (!refused) throw 'Invalid drive acceleration accepted: $bad';
      refused = false;
      try PressureAdvanceLimits.planning(2, 70, bad, 0.04, 0.04) catch (_:Exception) refused = true;
      if (!refused) throw 'Invalid drive jerk accepted: $bad';
    }
    for (bad in [-1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      var refused = false;
      try PressureAdvanceLimits.planning(2, 70, 5000, bad, 0.04) catch (_:Exception) refused = true;
      if (!refused) throw 'Invalid lead accepted: $bad';
    }
    println('Pressure advance bounds passed ($checks derivative checks)');
  }
}
