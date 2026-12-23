import toolpathkit.foam.HotWireMaterial;
import toolpathkit.foam.KerfMeasurement;

class HotWireMaterialTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-12, '$message: $actual versus $expected');

  static function refuses(action:Void->Void, message:String):Void {
    var caught = false;
    try action() catch (_:Exception) caught = true;
    check(caught, message);
  }

  public static function run():Int {
    checks = 0;
    var material = HotWireMaterial.eps();
    // Analytic frustum: 100 mm and 50 mm face travel in 20 s.
    var fast = material.kerf(20, 0.1 / 20);
    var slow = material.kerf(20, 0.05 / 20);
    near(fast, 0.00035, "fast face kerf in metres");
    near(slow, 0.00055, "slow face kerf in metres");
    near(slow - material.k0, 2 * (fast - material.k0), "energy contribution scales inversely with face speed");
    near(material.kerf(20, 0.005, Math.PI / 3), 2 * fast, "tilt correction");
    near(material.kerf(20, 0.005, -Math.PI / 3), 2 * fast, "tilt sign symmetry");
    near(material.kerf(0, 0), 0, "unpowered wire has no thermal kerf");
    near(material.kerf(20, 0), material.maxKerf, "powered dwell is bounded");
    near(material.kerf(20, 1e-300), material.maxKerf, "near-zero speed is bounded");
    near(material.kerf(1e300, 1e-300), material.maxKerf, "large energy ratio saturates");
    var floor = new HotWireMaterial("floor", 0, 1e-8, 0.0001, 0.003);
    near(floor.kerf(1, 1), floor.minKerf, "positive heat has minimum kerf");
    var a = new KerfMeasurement(0.005, 20, fast);
    var b = new KerfMeasurement(0.0025, 20, material.kerf(20, 0.0025, 0.3), 0.3);
    var fit = HotWireMaterial.calibrate("measured", a, b, material.minKerf, material.maxKerf);
    near(fit.k0, material.k0, "two-point intercept");
    near(fit.k1, material.k1, "two-point slope");
    near(fit.kerf(15, 0.004, 0.2), material.kerf(15, 0.004, 0.2), "independent third point round trip");
    check(!fit.assumed && material.assumed && HotWireMaterial.xps().assumed, "calibration provenance");
    var reverse = HotWireMaterial.calibrate("reverse", b, a, material.minKerf, material.maxKerf);
    near(reverse.k0, fit.k0, "measurement order is irrelevant");
    refuses(() -> {
      material.kerf(-1, 1);
    }, "negative power refused");
    refuses(() -> {
      material.kerf(1, Math.NaN);
    }, "NaN speed refused");
    refuses(() -> {
      material.kerf(1, 1, Math.PI / 2);
    }, "singular tilt refused");
    refuses(() -> {
      material.kerf(Math.POSITIVE_INFINITY, 1);
    }, "infinite power refused");
    refuses(() -> {
      new KerfMeasurement(0, 20, fast);
    }, "stationary calibration refused");
    refuses(() -> {
      HotWireMaterial.calibrate("same", a, a, 0.0001, 0.003);
    }, "identical energy cannot calibrate");
    refuses(() -> {
      HotWireMaterial.calibrate("clamped", a, new KerfMeasurement(0.001, 20, 0.003), 0.0001, 0.003);
    }, "clamped observations refused");
    refuses(() -> {
      HotWireMaterial.calibrate("negative slope", a, new KerfMeasurement(0.0025, 20, fast / 2), 0.0001, 0.003);
    }, "nonphysical fit refused");
    refuses(() -> {
      new HotWireMaterial("bad", 0, 1, 1, 0.5);
    }, "reversed bounds refused");
    println('Hot wire material tests passed ($checks assertions)');
    return checks;
  }
}
