package eoat;

import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.component.Same;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorSet;
import std.wire.JsonWire;

private class ExampleAirSource extends MachineComponent {
  public function new() {
    super("EXAMPLE-AIR-SOURCE", "Test cell air source", "steel", true);
    addPort({name: "air", kind: Pneumatic, role: Supply, iface: PushIn(6), required: false});
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(10, 10, 10);
}

/** Smoke checks for both generic changer configurations. */
class EndEffectorExampleChecks {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function sortedLines(lines:Array<BomItem>):Array<BomItem> {
    final result = lines.copy();
    result.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return result;
  }

  public static function run():Void {
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final set = EndEffectorExample.build();
    final rebuiltSet = EndEffectorSet.decode(set.encode());
    check(JsonWire.encode(set.describe()) == JsonWire.encode(rebuiltSet.describe()),
      "EOAT changer description changed after save and rebuild");
    final short = set.configuration("short");
    final long = set.configuration("long");
    check(short.components().length == 7 && long.components().length == 7,
      "EOAT configuration should include only one tool");
    check(short.billOfMaterials().quantity("VACUUM-GENERATOR") == 1
      && long.billOfMaterials().quantity("VACUUM-GENERATOR") == 1,
      "EOAT BOM should include one generator");
    check(short.billOfMaterials().quantity("ISO9409-STYLE-50-4-M6") == 0, "Robot flange must not be in the EOAT BOM");
    check(short.massPropertiesAtMount().mass > 0
      && long.massPropertiesAtMount().mass > short.massPropertiesAtMount().mass,
      "Longer EOAT should have greater mass");
    final shortContact = short.mountTFrame("contact");
    final longContact = long.mountTFrame("contact");
    final dx = longContact.raw().x - shortContact.raw().x;
    final dy = longContact.raw().y - shortContact.raw().y;
    final dz = longContact.raw().z - shortContact.raw().z;
    check(Math.abs(Math.sqrt(dx * dx + dy * dy + dz * dz) - 50) < 1e-6, "Tool contact should move with bar length");
    for (configuration in [short, long]) {
      final rebuilt = EndEffector.decode(configuration.encode());
      check(JsonWire.encode(configuration.describe()) == JsonWire.encode(rebuilt.describe()),
        "EOAT configuration description changed after save and rebuild");
      // A saved description lists members by sorted id, so a rebuild adds them in that order
      // rather than the order the original was assembled in.
      check(Same.bom(sortedLines(configuration.billOfMaterials().lines()),
        sortedLines(rebuilt.billOfMaterials().lines())),
        "EOAT configuration BOM changed after save and rebuild");
      check(Same.frame(configuration.mountTFrame("contact").raw(), rebuilt.mountTFrame("contact").raw()),
        "EOAT contact frame changed after save and rebuild");
      final source = configuration.upstream("tool/cup", "vacuum");
      check(source.port.instanceId == "robot/master" && source.port.portName == "airIn1" && source.external,
        "Cup vacuum should trace to robot-side air");
      final signal = configuration.upstream("tool/changer", "signalIn");
      check(signal.port.instanceId == "robot/master" && signal.port.portName == "signalIn" && signal.external,
        "Tool signal should trace to robot-side signal");
    }
    final cell = MachineAssembly();
    cell.includeAsGroup("Tool", "tool", short);
    cell.withGroup("Air supply", () -> cell.addComponent("airSource", ExampleAirSource()));
    cell.connectPorts("feed", "airSource", "air", "tool/robot/master", "airIn1");
    cell.exposePort("robotSignal", "tool/robot/master", "signalIn");
    cell.exposePort("lock", "tool/robot/master", "lock");
    final problems = cell.validate();
    check(problems.length == 0, "Cell with an air source validates: " + '${problems.slice(0, 3)}');
    final supplied = cell.upstream("tool/tool/cup", "vacuum");
    check(!supplied.external && supplied.port.instanceId == "airSource" && supplied.port.portName == "air",
      "Cell vacuum trace reaches its air source");

    final unfed = MachineAssembly();
    unfed.include("tool", short);
    unfed.exposePort("robotSignal", "tool/robot/master", "signalIn");
    unfed.exposePort("lock", "tool/robot/master", "lock");
    var failure = "";
    try unfed.validate() catch (error:Exception) failure = '$error';
    check(failure.contains("tool/tool/cup/vacuum")
      && failure.contains("tool/robot/master/airIn1") && failure.contains("is not supplied"),
      "Unfed cell reports the complete cup service chain");
  }

  public static function main():Void {
    run();
    trace("EOAT example passed");
  }
}
