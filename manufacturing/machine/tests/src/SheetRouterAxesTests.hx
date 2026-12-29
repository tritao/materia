import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;

/** SR2 baseline and focused shared-builder regression gate. */
class SheetRouterAxesTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-8,
    label + ': ' + a + ' vs ' + b);
  /**
   * What `component` draws, the same in every process. A part that neither records nor has a recipe is keyed by the count of
   * components built before it, which depends on the groups that ran first, so its solid's content stands for it.
   */
  static function geometryIdentity(component:MachineComponent):String {
    final key = component.geometryKey(Preview);
    if (!key.startsWith("instance|")) return key;
    final part = component.geometry(Preview);
    defer part.close();
    return "solid|" + std.crypto.Sha256.digest(part.shape.toBytes()).toHex() + "|" + component.materialId;
  }
  static function baseline():Void {
    final machines:Array<{name:String, machine:MachineAssembly}> = [
      {name: 'desktop-router', machine: materia.machine.testing.CncRouterFixture()},
      {name: 'gantry-picker', machine: materia.machine.testing.GantryPickerFixture()},
      {name: 'gantry-welder', machine: GantryWelderChecks.GantryWelderFixture()},
      {name: 'overhead-arm', machine: OverheadArmChecks.OverheadArmFixture()},
      {name: 'corexy', machine: materia.machine.testing.CoreXyPlotterFixture()}
    ];
    // Recorded-geometry baselines (updated after migrating immediate-geometry components onto DocumentBuilder).
    final expected = [
      "58e1f50b4273fbaf426a8f289628578b2f356fd67cf3427d10200cf2cd05e889",
      "baaad74349b966eb2f8256b5724b72c81e973d5539bed138d897a2f06c986fdd",
      "1fd51cbfd08af3aea4bc70a19f2a1778549a3b464b019c47d4aef807365fc7d0",
      "87500f6285320fa73465c97c1535695effb5875f6983abb7e0d5ab2c98e34b8b",
      "67e01ec924697ef3e626028465eb4abbd5b7b80683eaef0efd4a54c17e2d20ea"
    ];
    var index = 0;
    for (entry in machines) {
      final digest = materia.project.CanonicalJson.digest({
        definition: materia.cad.parametric.DocumentCodec
          .parseJson(materia.assembly.AssemblyDefinitionCodec.encode(entry.machine.definition())),
        members: [for (member in entry.machine.components()) {
          id: member.id, designation: member.component.designation, key: geometryIdentity(member.component)
        }]
      });
      println('SR2 baseline ' + entry.name + ' ' + digest);
      check(digest == expected[index++], entry.name + ' baseline geometry and definition changed');
    }
  }
  public static function main():Void {
    if (std.process.Environment.arguments().contains("--legacy")) {
      GantryChecks.run();
      CncRouterChecks.run();
      println("SR2 existing gantry and router checks passed");
      return;
    }
    baseline();
    newAxes();
    println('Sheet router SR2 axes: ' + assertions + ' assertions passed');
  }
  static function newAxes():Void {
    assertions += SheetRouterNewAxesChecks.run();
  }
}
