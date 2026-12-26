import cadkit.modeling.AssemblyModel;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MachineAssemblyDescription;
import machinekit.assembly.MachineAssemblyDescription.SavedValue;
import machinekit.motion.Gearbox;
import machinekit.motion.MotorDriver;
import machinekit.motion.ServoMotor;
import machinekit.robotics.ArmJoint;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Motor bindings retain a source member, never a saved copy of its reduction. */
class GearboxTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
    var model = new AssemblyModel("mm");
    machine.addTo(model, "");
    return model.definition("gearbox");
  }
  static function fixture(gearbox:String, outputStiffness:Float = 0):MachineAssembly {
    var machine = new MachineAssembly();
    machine.addComponent("base", new RobotFlange(50));
    machine.addComponent("motor", new ArmJoint(80, 80, null, ServoMotor.model("GENERIC-SERVO-50W")));
    machine.addComponent("driver", new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(5)));
    machine.addComponent("servo-supply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(310),
      new machinekit.power.DcCurrent(5),
      1,
      120,
      60,
      30,
      1000));
    machine.connectPorts("servo-power", "servo-supply", "power1", "driver", "power");
    machine.addComponent("gearbox", new Gearbox(10, 0.9, 60, 40, 8, true, 0.000005, true, outputStiffness));
    machine.addMateOnAxis("turn", "continuous", "base", "face", "motor", "stator", new AssemblyVector(0, 0, 1));
    machine.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    machine.addMate("gearbox-mount", "fixed", "base", "face", "gearbox", "input");
    machine.addMotor("drive", "turn", "motor", "driver", 0.5, gearbox);
    return machine;
  }
  public static function run():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    var standard = new Gearbox(10, 0.9, 60, 40, 8, true);
    var compact = new Gearbox(10, 0.9, 30, 20, 8, true);
    check(Math.abs(standard.inputInertia - 0.000005) < 1e-12
      && Math.abs(compact.inputInertia - 0.000000625) < 1e-12 && compact.massKg < standard.massKg,
      "Assumed gearbox inertia and mass follow its authored size");
    var unknown = definition(fixture("gearbox"));
    check(unknown.actuators != null && unknown.actuators[0].gearStiffness == null,
      "An unidentified reducer does not acquire a catalogue stiffness proxy");
    var machine = fixture("gearbox", 45000);
    var before = definition(machine);
    var beforeActuators = before.actuators, beforeEncoders = before.encoders;
    if (beforeActuators == null || beforeEncoders == null)
      throw "A geared servo compiles its actuator and intrinsic sensor";
    check(beforeActuators[0].gearRatio == 10 && beforeActuators[0].gearEfficiency == 0.9,
      "The actuator derives reduction and efficiency from its member");
    var beforeAssumed = beforeActuators[0].assumed;
    check(beforeAssumed != null && beforeAssumed.indexOf("gearbox efficiency") >= 0,
      "Assumed gearbox ratings reach the actuator");
    var stiffness = beforeActuators[0].gearStiffness;
    check(stiffness == 45000, "Authored reducer compliance reaches the compiled actuator");
    var baseEdited:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(machine.describe())).unwrap();
    var editedMachine = baseEdited.machine;
    var edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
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
    var changed = MachineAssembly.fromDescription(edited), after = definition(changed);
    var afterActuators = after.actuators, afterEncoders = after.encoders;
    if (afterActuators == null || afterEncoders == null) throw "A rebuilt geared servo retains its sensor";
    check(afterActuators[0].gearRatio == 20 && afterActuators[0].gearEfficiency == 0.8,
      "Editing the source part recompiles both gearbox ratings");
    check(afterEncoders[0].counts == beforeEncoders[0].counts * 2,
      "Motor-side feedback counts follow the edited reduction");
    var afterAssumed = afterActuators[0].assumed;
    check(afterAssumed != null && afterAssumed.indexOf("gearbox efficiency") < 0,
      "Stated gearbox ratings remove the corresponding assumption");
    var included = new MachineAssembly();
    included.include("unit", changed);
    var nested = MachineAssembly.decode(included.encode()), compiled = definition(nested);
    var compiledActuators = compiled.actuators;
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
