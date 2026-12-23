package toolpathkit.foam;

/** Shared CAM/simulation kerf law, independent of either consumer.
    SI units throughout: k0 in m, k1 in m³/J, power per length in W/m,
    normal speed in m/s. Width is the full kerf, not a cutter radius.
    Bounds apply after tilt correction; stationary powered wire saturates
    at maxKerf. This quasi-steady model does not model dwell duration. */
class HotWireMaterial {
  public final name:String;
  public final k0:Float;
  public final k1:Float;
  public final minKerf:Float;
  public final maxKerf:Float;
  public final assumed:Bool;

  public function new(name:String, k0:Float, k1:Float, minKerf:Float, maxKerf:Float, assumed:Bool = true) {
    if (name.length == 0) throw "A hot-wire material needs a name";
    for (value in [k0, k1, minKerf, maxKerf]) {
      if (!Math.isFinite(value) || value < 0) throw "Invalid kerf coefficients or bounds";
    }
    if (k1 <= 0 || minKerf <= 0 || maxKerf <= minKerf) {
      throw "Kerf needs a positive energy slope and increasing positive bounds";
    }
    this.name = name;
    this.k0 = k0;
    this.k1 = k1;
    this.minKerf = minKerf;
    this.maxKerf = maxKerf;
    this.assumed = assumed;
  }

  public static function checkTilt(tilt:Float):Void {
    if (!Math.isFinite(tilt) || Math.abs(tilt) >= Math.PI / 2) {
      throw "Wire tilt must be finite and strictly between -pi/2 and pi/2";
    }
  }

  public function kerf(powerPerLength:Float, normalSpeed:Float, tilt:Float = 0):Float {
    for (value in [powerPerLength, normalSpeed]) {
      if (!Math.isFinite(value) || value < 0) throw "Kerf power and normal speed must be finite and nonnegative";
    }
    checkTilt(tilt);
    if (powerPerLength == 0) return 0;
    if (normalSpeed == 0) return maxKerf;
    var width = (k0 + k1 * powerPerLength / normalSpeed) / Math.cos(tilt);
    return Math.max(minKerf, Math.min(maxKerf, width));
  }

  /** Fit two unsaturated measurements. Bounds are supplied explicitly: a
      clamped observation cannot identify the underlying coefficients. */
  public static function calibrate(name:String, a:KerfMeasurement, b:KerfMeasurement, minKerf:Float,
      maxKerf:Float):HotWireMaterial {
    for (point in [a, b]) {
      if (point.width <= minKerf || point.width >= maxKerf) {
        throw "Kerf calibration measurements must be strictly inside the bounds";
      }
    }
    var xa = a.powerPerLength / a.normalSpeed;
    var xb = b.powerPerLength / b.normalSpeed;
    if (!Math.isFinite(xa) || !Math.isFinite(xb) || Math.abs(xb - xa) <= 1e-9 * Math.max(xa, xb)) {
      throw "Kerf calibration needs distinct energy per area";
    }
    var ya = a.width * Math.cos(a.tilt);
    var yb = b.width * Math.cos(b.tilt);
    var slope = (yb - ya) / (xb - xa);
    var intercept = ya - slope * xa;
    // Permit floating-point cancellation at a physically zero intercept.
    if (intercept < 0 && intercept >= -1e-12 * Math.max(ya, yb)) intercept = 0;
    return new HotWireMaterial(name, intercept, slope, minKerf, maxKerf, false);
  }

  /** Synthetic starting profiles, not measurements or accuracy guarantees. */
  public static function eps():HotWireMaterial
    return new HotWireMaterial("EPS (assumed)", 0.00015, 5e-8, 0.0001, 0.003);

  public static function xps():HotWireMaterial
    return new HotWireMaterial("XPS (assumed)", 0.0002, 6e-8, 0.0001, 0.003);
}
