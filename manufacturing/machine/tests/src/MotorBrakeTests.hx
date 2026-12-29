import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.cad.modeling.AssemblyModel;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.ShaftBrakePart;
import materia.machine.robotics.RobotFlange;

/** Brake recipes and bindings survive saved and nested mechanical assemblies. */
class MotorBrakeTests {
  static function fixture():MachineAssembly {
    final assembly = MachineAssembly();
    assembly.addComponent("base", RobotFlange(50));
    assembly.addComponent("servo", ServoMotor.model("GENERIC-SERVO-750W"));
    assembly.addComponent("driver",
      MotorDriver("GENERIC-AC-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(20)));
    assembly.addComponent("supply",
      PowerSupply(materia.machine.control.power.DcVoltage(310), materia.machine.control.power.DcCurrent(20), 1, 120, 60,
      30, 4000));
    assembly.addComponent("brake", ShaftBrakePart(19, "shell"));
    // The shell is bought as part of the brake whose purchase line is its hub.
    assembly.addComponent("brakeHub", ShaftBrakePart(19, "hub"));
    assembly.connectPorts("power", "supply", "power1", "driver", "power");
    assembly.addMateOnAxis("turn", "continuous", "base", "face", "servo", "shaftAxis", {axis: AssemblyVector(0, 1, 0)});
    assembly.addMotor("motor", "turn", "servo", "driver");
    assembly.bindMotorBrake("motor", "brake", "brake.release", "brake.released", 250, 30);
    return assembly;
  }

  static function checkBinding(assembly:MachineAssembly, prefix:String):Void {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("brake-test");
    var found = false;
    var contact = false;
    if (definition.actuators != null) {
      for (actuator in definition.actuators) {
        final brake = actuator.brake;
        if (actuator.id == prefix + "motor" && brake != null && brake.id == prefix + "brake"
          && brake.releaseChannel == prefix + "brake.release" && brake.releasedSensor == prefix + "brake.released"
          && brake.holdingEffort == 4 && brake.releaseDelay == 0.05 && brake.applicationDelay == 0.03
          && brake.releaseTimeoutMs == 250 && brake.feedbackMaxAgeMs == 30) {
          found = true;
        }
      }
    }
    if (definition.sensors != null) {
      for (sensor in definition.sensors) {
        if (sensor.id == prefix + "brake.released"
          && sensor.kind == "brake_released" && sensor.joint == prefix + "turn") {
          contact = true;
        }
      }
    }
    if (!found || !contact) throw "Saved brake lost its physical rating, controller policy, scoped names or contact";
  }

  public static function run():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final assembly = fixture();
    checkBinding(assembly, "");
    MachineAssemblyDescriptionTests.roundTrip(assembly, "braked servo");
    final outer = MachineAssembly();
    outer.include("mill", assembly);
    final rebuilt = MachineAssembly.decode(outer.encode());
    checkBinding(rebuilt, "mill/");
    checkBinding(rebuilt.subassemblies()[0].assembly, "");
    final document = Document();
    final root = MachineAssemblyDocuments.defineAssembly(document, outer);
    final reopened = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    checkBinding(MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id)), "mill/");
    reopened.close();
    document.close();
    final pair = MachineAssembly();
    pair.include("first", assembly);
    pair.include("second", assembly);
    checkBinding(pair, "first/");
    checkBinding(pair, "second/");
    for (role in ["hub", "disc", "front", "shell", "back"]) {
      final pieces = ShaftBrakePart.sectorCount(19, role);
      for (sector in 0...pieces) {
        final part = ShaftBrakePart(19, role, sector);
        final recipe = part.componentType();
        if (recipe == null) throw "Brake part has no rebuild recipe";
        final restored = recipe.create(part.values());
        final originalSolid = part.geometry();
        final restoredSolid = restored.geometry();
        final volume = originalSolid.volume();
        if (!(volume > 0) || Math.abs(restoredSolid.volume() - volume)
          > 1e-7) {
          throw "Brake sector or rotor solid changed after recipe rebuild";
        }
        originalSolid.close();
        restoredSolid.close();
      }
    }
    println("Motor brake recipe, saved binding and nested scope checks passed");
  }
}
