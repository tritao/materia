import robotkit.manipulation.AxialAdmittance;

class AxialAdmittanceTests {
  static function check(ok:Bool, message:String):Void {if (!ok) throw message;}
  static function close(actual:Float, expected:Float, tolerance:Float, message:String):Void
    check(Math.isFinite(actual) && Math.abs(actual-expected) <= tolerance, message);
  static function rejects(action:Void->Void, message:String):Void {
    var failed = false; try action() catch (_:Dynamic) failed = true;
    check(failed, message);
  }
  static function controller():AxialAdmittance return new AxialAdmittance(0.5, 100, 2, 0.002, 0.02, -0.001, 0.001, 0.01);
  public static function run():Void {
    // Unsaturated constant-force solution, and independence from sample subdivision.
    var single = new AxialAdmittance(0.5, 100, 2, 0.02, 10, -1, 1, 0.01);
    var split = new AxialAdmittance(0.5, 100, 2, 0.02, 10, -1, 1, 0.01);
    single.advance(1, 0.01);
    for (_ in 0...10) split.advance(1, 0.001);
    close(single.velocityMps, 0.01*(1-Math.exp(-2)), 1e-12, "Constant-force velocity must match the damped-mass solution");
    close(single.displacementM, 0.0001-0.00005*(1-Math.exp(-2)), 1e-12, "Constant-force displacement must match the damped-mass solution");
    close(single.displacementM, split.displacementM, 1e-12, "Unsaturated displacement must not depend on sample subdivision");
    close(single.velocityMps, split.velocityMps, 1e-12, "Unsaturated velocity must not depend on sample subdivision");
    // A stiff elastic fixture, with an additional opposing disturbance introduced halfway.
    // This is a synthetic control-law test, separate from MuJoCo or hardware validation.
    for (seconds in [0.01, 0.005, 0.001]) {
      var regulated = controller();
      var count = Std.int(3/seconds);
      for (_ in 0...count) regulated.advance(5000*regulated.displacementM, seconds);
      close(5000*regulated.displacementM, 2, 1e-6, "Contact load must converge to the requested preload across sample rates");
      for (_ in 0...count) regulated.advance(5000*regulated.displacementM+1, seconds);
      close(5000*regulated.displacementM+1, 2, 1e-6, "A sustained force disturbance must change displacement rather than the requested load");
    }
    // Sustained missing support reaches the authored bound, without velocity windup.
    var bounded = controller();
    for (_ in 0...1000) {
      var previous = bounded.velocityMps;
      bounded.advance(0, 0.01);
      check(Math.abs(bounded.velocityMps) <= 0.002 && bounded.displacementM <= 0.001 && bounded.displacementM >= -0.001,
        "A missing support must never extend the travel or speed bounds");
      if (bounded.displacementM < bounded.upperM)
        check(Math.abs(bounded.velocityMps-previous) <= 0.02*0.01+1e-12, "Free search must respect the acceleration bound");
    }
    close(bounded.displacementM, 0.001, 0, "Missing support must exhaust the travel bound");
    close(bounded.velocityMps, 0, 0, "Travel saturation must clear outward velocity");
    bounded.advance(4, 0.01);
    check(bounded.displacementM < 0.001 && bounded.velocityMps < 0, "A saturated controller must immediately respond to excess opposing load");
    var position = bounded.displacementM, velocity = bounded.velocityMps;
    for (interval in [0.0, -0.01, 0.010001, Math.NaN, Math.POSITIVE_INFINITY])
      rejects(() -> bounded.advance(0, interval), "Invalid or late sample intervals must fail");
    rejects(() -> bounded.advance(Math.NaN, 0.01), "Invalid force feedback must fail");
    close(bounded.displacementM, position, 0, "Rejected feedback must not alter position");
    close(bounded.velocityMps, velocity, 0, "Rejected feedback must not alter velocity");
    rejects(() -> new AxialAdmittance(0, 100, 2, 0.002, 0.02, -0.001, 0.001, 0.01), "Virtual mass must be positive");
    rejects(() -> new AxialAdmittance(0.5, 0, 2, 0.002, 0.02, -0.001, 0.001, 0.01), "Damping must be positive");
    rejects(() -> new AxialAdmittance(0.5, 100, 2, 0.002, 0.02, 0.001, 0.002, 0.01), "Travel must contain the initial state");
    Sys.println("Axial admittance: analytic response, sample-rate convergence, disturbance rejection, travel/rate limits and invalid samples passed.");
  }
}
