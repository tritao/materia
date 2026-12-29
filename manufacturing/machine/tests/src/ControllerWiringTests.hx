import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.assembly.ControllerWiring;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.RobotController;
import materia.machine.screwdriving.ScrewPresenter;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.testing.RobotArmFixture.ArmBlock;

class ControllerWiringTests {
  public static function run():Void {
    final assembly = MachineAssembly();
    assembly.include("supply", ScrewPresenter(SocketHeadCapScrew.metric("M6", 30), true));
    assembly.addComponent("cabinet", RobotController(1, 1, 1, 0));
    assembly.connectPorts("gate-command", "cabinet", "output1", "supply/escapement", "control");
    assembly.connectPorts("present-input", "supply/part-present", "signal", "cabinet", "input1");
    assembly.addComponent("passive", ArmBlock(10, 10, 10, "steel", "Passive slide"));
    assembly.addMateOnAxis("spring",
      "prismatic",
      "supply/escapement",
      "mount",
      "passive",
      "base",
      {axis: AssemblyVector(0, 1, 0), value: 0, limits: {lower: 0, upper: 10, velocity: 10, effort: 10}});
    function definition():materia.assembly.AssemblyDefinition {
      final model = materia.cad.modeling.AssemblyModel("mm");
      assembly.addTo(model, "");
      return model.definition("process-wiring");
    }
    final wiring = ControllerWiring.of(assembly, definition());
    if (wiring == null || wiring.controllers.length != 1) throw "Process equipment needs its explicitly wired cabinet";
    final control = wiring.controllers[0];
    if (!control.joints.contains("supply/escapement-slide")
      || !control.joints.contains("spring") || !control.sensors.contains("supply/part-present")) {
      throw "The discrete gate, passive carried joint and wired presence head must share the process runtime";
    }
    assembly.addComponent("unwired", ArmBlock(10, 10, 10, "steel", "Unwired root"));
    assembly.addComponent("unwiredSlide", ArmBlock(10, 10, 10, "steel", "Unwired slide"));
    assembly.addMateOnAxis("unowned",
      "prismatic",
      "unwired",
      "top",
      "unwiredSlide",
      "base",
      {axis: AssemblyVector(0, 1, 0), value: 0, limits: {lower: 0, upper: 10, velocity: 10, effort: 10}});
    var refused = false;
    try {
      ControllerWiring.of(assembly, definition());
    } catch (error:Exception) refused = '$error'.contains('Joint "unowned" has no controller');
    if (!refused) throw "An unrelated unwired process joint cannot silently borrow a cabinet";
    trace("Process equipment controller wiring passed");
  }
}
