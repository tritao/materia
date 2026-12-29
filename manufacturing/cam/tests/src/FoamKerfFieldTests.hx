import materia.cam.foam.FoamKerfField;
import materia.spatial.Vec3;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.foam.KerfMeasurement;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;

class FoamKerfFieldTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-12, '$message: $actual versus $expected');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  public static function run():Int {
    checks = 0;
    final material = HotWireMaterial.eps();
    final field = FoamKerfField(material, 20, 0.0001);
    // Corresponding frustum edges are 100 and 50 mm long. At the midpoint
    // their points align along the wire; 20 seconds gives a 2:1 speed ratio.
    final frustum = Ruled(Line(p(-0.05, 0, 0), p(0.05, 0, 0)), Line(p(-0.025, 0, 1), p(0.025, 0, 1)));
    final sample = field.at(frustum, 0.05, 0.005, 1);
    near(sample.normalSpeedA, 0.005, "fast face planned speed");
    near(sample.normalSpeedB, 0.0025, "slow face planned speed");
    near(sample.kerfA, 0.00035, "fast face uses shared material law");
    near(sample.kerfB, 0.00055, "slow face has larger kerf");
    near(sample.kerfB - material.k0, 2 * (sample.kerfA - material.k0), "frustum energy term follows inverse speed");
    near(sample.centerA.y, -sample.kerfA / 2, "CCW compensation uses half kerf outward");
    near(sample.centerB.y, -sample.kerfB / 2, "each face uses its own offset");
    near(sample.centerA.z, 0, "root station unchanged");
    near(sample.centerB.z, 1, "tip station unchanged");
    near(field.at(frustum, 0.05, 0.005, -1).centerA.y, sample.kerfA / 2, "clockwise winding reverses outward normal");
    // A 45-degree wire translates parallel to X. v_perp=v/sqrt(2),
    // followed by the separate 1/cos(tilt) station-plane correction.
    final slant = Ruled(Line(p(0, 0, 0), p(0.1, 0, 0)), Line(p(1, 0, 1), p(1.1, 0, 1)));
    final tilted = field.at(slant, 0.05, 0.005, 1);
    final normal = 0.005 / Math.sqrt(2);
    near(tilted.tilt, Math.PI / 4, "wire tilt from actual station points");
    near(tilted.normalSpeedA, normal, "along-wire velocity does not cut");
    near(tilted.kerfA, (material.k0 + material.k1 * 20 / normal) * Math.sqrt(2),
      "projection and tilt are both applied");
    near(tilted.kerfA, tilted.kerfB, "equal face velocities give equal widths");
    final nearParallel = Ruled(Line(p(0, 0, 0), p(1, 0, 0)), Line(p(1e10, 0, 1), p(1e10 + 1, 0, 1)));
    final tiny = RuledGeometry.normalSpeeds(nearParallel, 0.5, 0.005);
    check(Math.abs(tiny.a - 5e-13) < 1e-25 && Math.abs(tiny.b - 5e-13) < 1e-25,
      "near-parallel motion retains its small physical cutting component");
    final dwell = field.at(slant, 0.05, 0, 1);
    near(dwell.kerfA, material.maxKerf, "zero path speed saturates quasi-steady law");
    final physical = FoamKerfField(material, 0.01, 0.0004).at(frustum, 0.05, 1, 1);
    near(physical.kerfA, 0.0004, "thermal law cannot undercut physical diameter");
    // Fit through the public calibration API, then consume the measured
    // profile in CAM at an independent third operating point.
    final fit = HotWireMaterial.calibrate("measured EPS", KerfMeasurement(0.005, 20, 0.00035),
      KerfMeasurement(0.0025, 20, 0.00055), material.minKerf, material.maxKerf);
    final calibrated = FoamKerfField(fit, 15, 0.0001);
    final third = calibrated.at(frustum, 0.05, 0.004, 1);
    near(third.kerfA, material.kerf(15, 0.004), "calibrated material reaches CAM without conversion");
    check(!calibrated.material.assumed && field.material.assumed, "calibration provenance retained");
    final arc = Ruled(Arc(p(0, 0, 0), 0.1, 0, Math.PI / 2), Arc(p(0, 0, 1), 0.05, 0, Math.PI / 2));
    final curved = field.at(arc, 0, 0.005, 1);
    near(curved.centerA.x, 0.1 + curved.kerfA / 2, "circular profile offsets along radial normal");
    near(curved.normalSpeedA, 0.005, "circular velocity perpendicular to wire tilt");
    near(curved.normalSpeedB, 0.0025, "arc length ratio controls local slow-face speed");
    refuses(() -> {
      FoamKerfField(material, 0, 0.0001);
    }, "positive effective");
    refuses(() -> {
      FoamKerfField(material, 20, 0.004);
    }, "covered wire");
    refuses(() -> {
      field.at(frustum, 0.05, -1, 1);
    }, "nonnegative");
    refuses(() -> {
      field.at(frustum, 0.05, 0.005, 0);
    }, "winding");
    final pivot = Ruled(Line(p(0, 0, 0), p(0.1, 0, 0)), Line(p(0, 0, 1), p(0, 0, 1)));
    refuses(() -> {
      field.at(pivot, 0.05, 0.005, 1);
    }, "pivot compensation");
    println('Foam kerf field tests passed ($checks assertions)');
    return checks;
  }
}
