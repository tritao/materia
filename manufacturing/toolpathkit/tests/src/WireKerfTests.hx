import toolpathkit.foam.HotWireMaterial;
import toolpathkit.foam.WireKerf;

class WireKerfTests {
  static var checks = 0;

  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String):Void
    check(Math.abs(actual - expected) < 1e-12, '$message: $actual versus $expected');

  static function refuses(action:Void->Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.indexOf(fragment) >= 0, 'Expected "$fragment", got "$message"');
  }

  public static function run():Int {
    checks = 0;
    var material = HotWireMaterial.eps();
    var positions = [0.0, 0, 0, 0, 1, 0];
    var velocities = [0.005, 0, 0, 0.0025, 0, 0];
    var motion = new WireKerf(positions, velocities, [0, 1, 0]);
    var a = motion.at(0, material, 20, 0.0001);
    var b = motion.at(1, material, 20, 0.0001);
    var mid = motion.at(0.5, material, 20, 0.0001);
    near(a.kerf, 0.00035, "fast endpoint kerf");
    near(b.kerf, 0.00055, "slow endpoint kerf");
    near(mid.normalSpeed, 0.00375, "interior velocity interpolates before evaluating the nonlinear law");
    near(mid.kerf, 0.00015 + 1e-6 / 0.00375, "interior kerf uses local speed");
    near(mid.position[1], 0.5, "material point lies at its guide fraction");
    check(a.powered && b.powered, "positive effective cutting power is explicit");
    positions[0] = 99;
    velocities[0] = 99;
    near(motion.at(0, material, 20, 0.0001).position[0], 0, "motion owns its position snapshot");
    near(motion.at(0, material, 20, 0.0001).normalSpeed, 0.005, "motion owns its velocity snapshot");
    var slant = new WireKerf([0, 0, 0, 1, 1, 0], [0.005, 0, 0, 0.005, 0, 0], [0, 7, 0]);
    var tilted = slant.at(0.2, material, 20, 0.0001);
    near(tilted.normalSpeed, 0.005 / Math.sqrt(2), "normal velocity excludes sliding");
    near(tilted.tilt, Math.PI / 4, "station normal normalization preserves tilt");
    near(tilted.kerf, material.kerf(20, 0.005 / Math.sqrt(2), Math.PI / 4), "shared material tilt correction");
    var reversed = new WireKerf([1, 1, 0, 0, 0, 0], [0.005, 0, 0, 0.005, 0, 0], [0, -1, 0]).at(0.8,
      material,
      20,
      0.0001);
    near(reversed.kerf, tilted.kerf, "guide order and normal sign leave kerf invariant");
    near(reversed.position[0], tilted.position[0], "reversed guide fraction identifies the same point");
    var rotated = new WireKerf([0, 0, 0, 0, 1, 1], [0.005, 0, 0, 0.005, 0, 0], [0, 1, 0]).at(0.2,
      material,
      20,
      0.0001);
    near(rotated.normalSpeed, 0.005, "velocity normal to a tilted wire keeps its full magnitude");
    near(rotated.kerf, material.kerf(20, 0.005, Math.PI / 4), "tilt is independent of the cutting direction");
    var stopped = new WireKerf([0, 0, 0, 0, 1, 0], [0, 0, 0, 0, 0, 0], [0, 1, 0]);
    near(stopped.at(0.5, material, 20, 0.0001).kerf,
      material.maxKerf,
      "powered stationary query saturates quasi-steady law");
    var cold = stopped.at(0.5, material, 0, 0.0004);
    check(!cold.powered && cold.kerf == 0.0004, "no effective heat retains physical width without claiming a cut");
    var parallel = new WireKerf([0, 0, 0, 1e10, 1, 0], [0.005, 0, 0, 0.005, 0, 0], [0, 1, 0]).at(0.5,
      material,
      20,
      0.0001);
    check(Math.abs(parallel.normalSpeed - 5e-13) < 1e-25, "near-parallel projection avoids cancellation");
    var pivot = new WireKerf([0, 0, 0, 0, 1, 0], [0.005, 0, 0, -0.005, 0, 0], [0, 1, 0]);
    var full = pivot.range(0, 1, material, 20, 0.0001);
    var half = pivot.range(0, 0.25, material, 20, 0.0001);
    near(full.minNormalSpeed, 0, "opposite endpoint motion has a stationary interior point");
    near(full.maxNormalSpeed, 0.005, "axial speed maximum occurs at an endpoint");
    near(full.minKerf, 0.00035, "fastest axial point bounds minimum kerf");
    near(full.maxKerf, 0.003, "interior kerf saturation is retained by the range query");
    near(half.minNormalSpeed, 0.0025, "partial interval excludes the pivot");
    near(half.maxKerf, 0.00055, "partial interval has its own kerf bound");
    var skew = new WireKerf([0, 0, 0, 0, 1, 0], [0.003, 0, 0.004, -0.003, 0, 0.004], [0, 1, 0]).range(0,
      1,
      material,
      20,
      0.0001);
    near(skew.minNormalSpeed, 0.004, "interior minimum may be nonzero");
    near(skew.maxNormalSpeed, 0.005, "skew endpoint magnitude");
    near(skew.maxKerf, 0.0004, "nonzero interior minimum bounds wider kerf");
    refuses(() -> {
      pivot.range(0.9, 0.1, material, 20, 0.0001);
    }, "ordered");
    refuses(() -> {
      new WireKerf([0, 0, 0], [0, 0, 0], [0, 1, 0]);
    }, "two XYZ");
    refuses(() -> {
      new WireKerf([0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0], [0, 1, 0]);
    }, "distinct guides");
    refuses(() -> {
      new WireKerf([0, 0, 0, 0, 1, 0], [0, 0, 0, 0, 0, 0], [0, 0, 0]);
    }, "nonzero");
    refuses(() -> {
      new WireKerf([0, 0, 0, 0, 1, 0], [0, 0, 0, 0, 0, 0], [1, 0, 0]);
    }, "tilt");
    refuses(() -> {
      new WireKerf([0, 0, 0, 0, 1, 0], [Math.NaN, 0, 0, 0, 0, 0], [0, 1, 0]);
    }, "finite");
    refuses(() -> {
      motion.at(-0.1, material, 20, 0.0001);
    }, "guide-span fraction");
    refuses(() -> {
      motion.at(0.5, material, -1, 0.0001);
    }, "nonnegative");
    refuses(() -> {
      motion.at(0.5, material, 20, 0.004);
    }, "covered diameter");
    println('Wire kerf kinematics tests passed ($checks assertions)');
    return checks;
  }
}
