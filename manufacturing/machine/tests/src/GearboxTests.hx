import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.machine.assembly.MachineAssemblyDescription.SavedValue;
import materia.machine.motion.Gearbox;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.ServoMotor;
import materia.machine.robotics.ArmJoint;
import materia.machine.robotics.RobotFlange;
import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Motor bindings retain a source member, never a saved copy of its reduction. */
class GearboxTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    return model.definition("gearbox");
  }
  static function fixture(gearbox:String, outputStiffness:Float = 0):MachineAssembly {
    final machine = MachineAssembly();
    machine.addComponent("base", RobotFlange(50));
    machine.addComponent("motor", ArmJoint(80, 80, null, ServoMotor.model("GENERIC-SERVO-50W")));
    machine.addComponent("driver",
      MotorDriver("GENERIC-AC-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(5)));
    machine.addComponent("servo-supply",
      materia.machine.motion.PowerSupply(materia.machine.control.power.DcVoltage(310),
      materia.machine.control.power.DcCurrent(5),
      1,
      120,
      60,
      30,
      1000));
    machine.connectPorts("servo-power", "servo-supply", "power1", "driver", "power");
    machine.addComponent("gearbox", Gearbox(10, 0.9, 60, 40, 8, true, {outputStiffness: outputStiffness}));
    machine.addMateOnAxis("turn", "continuous", "base", "face", "motor", "stator", {axis: AssemblyVector(0, 0, 1)});
    machine.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    machine.addMate("gearbox-mount", "fixed", "base", "face", "gearbox", "input");
    machine.addMotor("drive", "turn", "motor", "driver", 0.5, {gearbox: gearbox});
    return machine;
  }
  public static function run():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final standard = Gearbox(10, 0.9, 60, 40, 8, true);
    final compact = Gearbox(10, 0.9, 30, 20, 8, true);
    check(Math.abs(standard.inputInertia - 0.000005) < 1e-12
      && Math.abs(compact.inputInertia - 0.000000625) < 1e-12 && compact.massKg < standard.massKg,
      "Assumed gearbox inertia and mass follow its authored size");
    final unknown = definition(fixture("gearbox"));
    check(unknown.actuators != null && unknown.actuators[0].gearStiffness == null,
      "An unidentified reducer does not acquire a catalogue stiffness proxy");
    final machine = fixture("gearbox", 45000);
    final before = definition(machine);
    final beforeActuators = before.actuators;
    final beforeEncoders = before.encoders;
    if (beforeActuators == null || beforeEncoders == null)
      throw "A geared servo compiles its actuator and intrinsic sensor";
    check(beforeActuators[0].gearRatio == 10 && beforeActuators[0].gearEfficiency == 0.9,
      "The actuator derives reduction and efficiency from its member");
    final beforeAssumed = beforeActuators[0].assumed;
    check(beforeAssumed != null && beforeAssumed.contains("gearbox efficiency"),
      "Assumed gearbox ratings reach the actuator");
    final stiffness = beforeActuators[0].gearStiffness;
    check(stiffness == 45000, "Authored reducer compliance reaches the compiled actuator");
    final baseEdited:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(machine.describe())).unwrap();
    final editedMachine = baseEdited.machine;
    final edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
      mechanical: baseEdited.mechanical,
      subassemblies: baseEdited.subassemblies,
      machine: {members: [for (member in editedMachine.members) member.occurrence
      != "gearbox" ? member : {occurrence: member.occurrence, source: switch member.source {
        case Typed(id, values):
          Typed(id, [for (entry in values) switch entry.name {
            case "ratio":
              {name: entry.name, value: SavedValue.Number(20)};
            case "efficiency":
              {name: entry.name, value: SavedValue.Number(0.8)};
            case "basis":
              {name: entry.name, value: SavedValue.Token("stated")};
            case _:
              entry;
          }]);
        case other:
          other;
      }
    }],
      memberConnectors: editedMachine.memberConnectors,
      connectorExposures: editedMachine.connectorExposures,
      portConnections: editedMachine.portConnections,
      portExposures: editedMachine.portExposures,
      transmissions: editedMachine.transmissions,
      beltPaths: editedMachine.beltPaths,
      motors: editedMachine.motors,
      encoders: editedMachine.encoders,
      bomExtras: editedMachine.bomExtras,
      cylinders: editedMachine.cylinders,
      sensors: editedMachine.sensors,
      switches: editedMachine.switches,
      designRequirements: editedMachine.designRequirements,
      counterbalances: editedMachine.counterbalances,
      switchSources: editedMachine.switchSources}};
    final changed = MachineAssembly.fromDescription(edited);
    final after = definition(changed);
    final afterActuators = after.actuators;
    final afterEncoders = after.encoders;
    if (afterActuators == null || afterEncoders == null) throw "A rebuilt geared servo retains its sensor";
    check(afterActuators[0].gearRatio == 20 && afterActuators[0].gearEfficiency == 0.8,
      "Editing the source part recompiles both gearbox ratings");
    check(afterEncoders[0].counts == beforeEncoders[0].counts * 2,
      "Motor-side feedback counts follow the edited reduction");
    final afterAssumed = afterActuators[0].assumed;
    check(afterAssumed != null && !afterAssumed.contains("gearbox efficiency"),
      "Stated gearbox ratings remove the corresponding assumption");
    final included = MachineAssembly();
    included.include("unit", changed);
    final nested = MachineAssembly.decode(included.encode());
    final compiled = definition(nested);
    final compiledActuators = compiled.actuators;
    check(compiledActuators != null && compiledActuators[0].gearRatio == 20
      && compiledActuators[0].gearStiffness == afterActuators[0].gearStiffness,
      "Included and reconstructed bindings resolve prefixed gearbox members");
    var rejected = false;
    try {
      fixture("driver");
    } catch (_:Exception) rejected = true;
    check(rejected, "A driver cannot stand in for a gearbox member");
  }
}
