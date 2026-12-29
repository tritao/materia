import materia.gear.GearSpec;
import materia.gear.Involute;

class GearKitTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function rejects(make:() -> GearSpec):Void {
    var rejected = false;
    try make() catch (_:Exception) rejected = true;
    check(rejected, "invalid nominal gear dimensions must be rejected");
  }

  public static function main():Void {
    final alpha = 20 * Math.PI / 180;
    final demo = GearSpec(1, 40, 10, Involute(alpha));
    final reference = GearSpec(0.3, 200, 8, Involute(alpha));
    final comparison = GearSpec(0.5, 100, 15, Involute(alpha));
    check(Math.abs(demo.pitchDiameter() - 40) < 1e-12, "demo pitch diameter");
    check(Math.abs(reference.pitchDiameter() - 60) < 1e-12, "reference pitch diameter");
    check(Math.abs(comparison.pitchDiameter() - 50) < 1e-12, "comparison pitch diameter");
    for (bad in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> GearSpec(bad, 200, 8, Involute(alpha)));
      rejects(() -> GearSpec(0.3, 200, bad, Involute(alpha)));
      rejects(() -> GearSpec(0.3, 200, 8, Involute(bad)));
    }
    rejects(() -> GearSpec(0.3, 2, 8, Involute(alpha)));
    rejects(() -> GearSpec(0.3, 200, 8, Involute(Math.PI / 2)));
    rejects(() -> GearSpec(1e308, 200, 8, Involute(alpha)));
    GeometryTests.run();
    MetrologyTests.run();
    ToothDesignInputTests.run();
    InvoluteVariantTests.run();
    FormInterfaceTests.run();
    DoubleArcTests.run();
    KinematicsTests.run();
    EnvelopeTests.run();
    MeshingTests.run();
    CircularSplineTests.run();
    FixedMeshTests.run();
    println('GearKitTests: $assertions assertions passed');
  }
}
