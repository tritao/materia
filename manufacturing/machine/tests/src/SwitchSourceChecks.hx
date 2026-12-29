import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.control.PressBrakeController;
import materia.machine.pressbrake.GaugeFinger;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;

/** A passive measured coordinate belongs to its actual field-input wire. */
class SwitchSourceChecks {
  static var checks:Int = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function rejected(action:() -> Void, detail:String):Void {
    var failure:Null<String> = null;
    try action() catch (error:Exception) failure = '$error';
    check(failure != null && failure.contains(detail), 'Expected $detail, got $failure');
  }

  static function finger():MachineAssembly {
    final result = MachineAssembly();
    result.addComponent("base", GaugeFinger());
    result.addComponent("finger", GaugeFinger());
    result.addMateOnAxis("hinge", "revolute", "base", "mount", "finger", "mount", {
      axis: AssemblyVector(1, 0, 0),
      value: 0,
      limits: {
        lower: -0.1,
        upper: 0,
        velocity: null,
        effort: null
      }
    });
    result.setPassive("hinge");
    result.addSwitch("contact", "hinge", {lower: -0.01, upper: 0, velocity: null, effort: null}, 0.001);
    result.bindSwitchSource("contact", "finger", "contact");
    return result;
  }

  static function cell(wire:Bool):MachineAssembly {
    final result = MachineAssembly();
    result.include("module", finger());
    result.addComponent("controller", PressBrakeController(0, 1, 0, 0), AssemblyFrames.translation(1000, 0, 0));
    if (wire) result.connectPorts("contact-input", "module/finger", "contact", "controller", "input1");
    return result;
  }

  static function owner(scene:SceneArtifactData):Void {
    final controllers = scene.controllers;
    if (controllers == null || controllers.length != 1
      || controllers[0].kind != materia.project.CabinetKind.PressBrake) {
      throw "A passive switch needs its declared press cabinet";
    }
    check(controllers[0].joints.length == 1 && controllers[0].joints[0] == "module/hinge"
      && controllers[0].sensors.length == 1 && controllers[0].sensors[0] == "module/contact",
      "The physical source wire owns the observed passive hinge and measured switch");
    check(controllers[0].channels.length == 0, "Passive ownership must not manufacture an actuator output");
  }

  static function installedPress(withR:Bool):Void {
    final assembly = MachineAssembly();
    assembly.include("press", PressBrake(withR));
    final drives = withR ? ["depth", "gaugeX", "gaugeR"] : ["depth", "gaugeX"];
    assembly.addComponent("controller", PressBrakeController(drives.length, 2, 0, 2),
      AssemblyFrames.translation(1500, 0, 0));
    for (i in 0...drives.length) {
      assembly.connectPorts('axis${i + 1}', "controller", 'axis${i + 1}',
        'press/${drives[i]}-driver', "bus");
    }
    for (i in 0...2) {
      assembly.connectPorts('valve${i + 1}', "controller", 'valve${i + 1}', "press/ramValve",
        i == 0 ? "coilA" : "coilB");
    }
    for (i in 0...2) {
      assembly.connectPorts('finger${i + 1}', i == 0 ? "press/fingerLeft" : "press/fingerRight",
        "contact", "controller", 'input${i + 1}');
    }
    final model = materia.cad.modeling.AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("wired-press");
    final wiring = materia.machine.assembly.ControllerWiring.of(assembly, definition);
    check(wiring != null && wiring.controllers.length == 1, "Installed press has one wired motion owner");
    if (wiring == null) throw "Installed press lost its cabinet wiring";
    final cabinet = wiring.controllers[0];
    for (joint in definition.joints) {
      if ('${joint.role}' == "tree" && '${joint.type}' != "fixed")
        check(cabinet.joints.contains(joint.id), 'Installed press joint ${joint.id} belongs to its cabinet');
    }
    for (sensor in ["press/fingerLeft-contact", "press/fingerRight-contact"])
      check(cabinet.sensors.contains(sensor), 'Installed press measures $sensor independently');
    check(cabinet.channels.length == 2 && cabinet.channels.contains("press/ramValve/coilA")
      && cabinet.channels.contains("press/ramValve/coilB"),
      "The shared ram valve has two outputs, with no actuator for either finger");
  }

  public static function run():Void {
    checks = 0;
    final assembly = cell(true);
    final saved = assembly.describe();
    final nestedSources = saved.subassemblies.length == 1 ? saved.subassemblies[0].machine.switchSources : null;
    check(saved.schemaVersion == MachineAssembly.SCHEMA_VERSION && nestedSources != null && nestedSources.length == 1,
      "Current machine descriptions retain the nested physical switch source");
    owner(AssemblyPreview.scene(assembly, "switch-source"));
    final registry = materia.machine.pressbrake.PressBrakeComponents.registry();
    materia.machine.control.ControlComponents.register(registry);
    final rebuilt = MachineAssembly.decode(assembly.encode(), registry);
    check(rebuilt.encode() == assembly.encode(), "The current source/wire format round trips exactly");
    owner(SceneArtifact.decode(SceneArtifact.encode(AssemblyPreview.scene(rebuilt, "switch-source"))));
    rejected(() -> {
      AssemblyPreview.scene(cell(false), "unwired-switch");
    }, "no controller input wire");
    final duplicate = finger();
    rejected(() -> duplicate.bindSwitchSource("contact", "finger", "contact"), "multiple physical sources");
    rejected(() -> duplicate.bindSwitchSource("unknown", "finger", "contact"), "declared joint switch");
    final ambiguous = cell(true);
    ambiguous.addComponent("other", PressBrakeController(0, 1, 0, 0), AssemblyFrames.translation(1200, 0, 0));
    ambiguous.connectPorts("other-contact-input", "module/finger", "contact", "other", "input1");
    rejected(() -> {
      AssemblyPreview.scene(ambiguous, "ambiguous-switch");
    }, "uses a port more than once");
    installedPress(false);
    installedPress(true);
    trace('Switch source checks passed ($checks assertions)');
  }

  public static function main():Void run();
}
