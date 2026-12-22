import machinekit.assembly.MachineAssembly;
import machinekit.component.*;
import machinekit.motion.*;
import machinekit.transmission.*;

/** SR2 baseline and focused shared-builder regression gate. */
class SheetRouterAxesTests {
  static var assertions = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.isFinite(a) && Math.abs(a - b) < 1e-8,
    label + ': ' + a + ' vs ' + b);
  static function baseline():Void {
    var machines:Array<{name:String, machine:MachineAssembly}> = [
      {name: 'desktop-router', machine: new CncRouter()},
      {name: 'gantry-picker', machine: new GantryPicker()},
      {name: 'gantry-welder', machine: new GantryWelder()},
      {name: 'overhead-arm', machine: new OverheadArm()},
      {name: 'corexy', machine: new CoreXyPlotter()}
    ];
    var expected = [
      "5894e59e32620fe3a4744c338f60292ad23ae179a1072ad7d4f5d85e734289b7",
      "af44dd79288619688a6ea429856fb059d29f5f6f23b2f97d9642521e7f0c50da",
      "452a7812f8abf8f1be4a983db95db1bfa2ec78e403878ae68787e6a37389eb16",
      "f6aa3c3cac5d814ca3fe80ce20f4a54d7c60f1731fbbfa36cb1612d1fe27bce7",
      "5cce8783988160cb47adefbcb1d40af965da06a760869d03edeca1651b7d4cad"
    ];
    var index = 0;
    for (entry in machines) {
      var digest = materia.project.CanonicalJson.digest({
        definition: cadkit.parametric.DocumentCodec
          .parseJson(materia.assembly.AssemblyDefinitionCodec.encode(entry.machine.definition())),
        members: [for (member in entry.machine.components()) {
          id: member.id, designation: member.component.designation, key: member.component.geometryKey(Preview)
        }]
      });
      println('SR2 baseline ' + entry.name + ' ' + digest);
      check(digest == expected[index++], entry.name + ' baseline geometry and definition changed');
    }
  }
  public static function main():Void {
    if (std.process.Environment.arguments().indexOf("--legacy") >= 0) {
      GantryChecks.run();
      CncRouterPreview.CncRouterChecks.run();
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
