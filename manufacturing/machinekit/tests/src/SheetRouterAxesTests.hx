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
  /**
   * What `component` draws, the same in every process. A part that neither records nor has a recipe is keyed by the count of
   * components built before it, which depends on the groups that ran first, so its solid's content stands for it.
   */
  static function geometryIdentity(component:MachineComponent):String {
    var key = component.geometryKey(Preview);
    if (!key.startsWith("instance|")) return key;
    var part = component.geometry(Preview);
    defer part.close();
    return "solid|" + std.crypto.Sha256.digest(part.shape.toBytes()).toHex() + "|" + component.materialId;
  }
  static function baseline():Void {
    var machines:Array<{name:String, machine:MachineAssembly}> = [
      {name: 'desktop-router', machine: new machinekit.testing.CncRouterFixture()},
      {name: 'gantry-picker', machine: new machinekit.testing.GantryPickerFixture()},
      {name: 'gantry-welder', machine: new GantryWelderChecks.GantryWelderFixture()},
      {name: 'overhead-arm', machine: new OverheadArmChecks.OverheadArmFixture()},
      {name: 'corexy', machine: new machinekit.testing.CoreXyPlotterFixture()}
    ];
    var expected = [
      "82e8008761a4bf985e320626521eafc9df207b24bd5e193092de4a2b19e9b7c8",
      "b9854c105938c6f7ca4f151db30751a6de72de78b644bcb701ddc9a484a4dd5c",
      "97d5ac3ddae1134cddbab076953e7b33afcdb68054fdacc6f4ebd26a9f787508",
      "4171d380ed6f94b349ce53781da0d64b53bdad5424af0cb0cf6237a5f07b3017",
      "792d54e9ef55cbcea614966abbd8126170a94207c8cffad8c2258c414772150a"
    ];
    var index = 0;
    for (entry in machines) {
      var digest = materia.project.CanonicalJson.digest({
        definition: cadkit.parametric.DocumentCodec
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
