import materia.cad.modeling.AssemblyModel;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MachineAssemblyDescription;
import materia.machine.assembly.MachineAssemblyDescription.MemberSource;
import materia.machine.assembly.MachineAssemblyDescription.SavedValue;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.robotics.RobotFlange;
import materia.assembly.AssemblyDefinition.AssemblyVector;

/** Voltage follows the current service graph, including late wiring and included assemblies. */
class PowerSupplyTests {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void {
    check(Math.abs(actual - expected) <= 1e-9 * Math.max(1, Math.abs(expected)),
      '$message: $actual, expected $expected');
  }
  static function fixture(stated:Null<Float>):MachineAssembly {
    final machine = MachineAssembly();
    machine.addComponent("base", RobotFlange(50));
    machine.addComponent("motor", NemaStepper.frame(23));
    machine.addComponent("driver",
      MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(2.8),
      16,
      stated == null ? null : materia.machine.control.power.DcVoltage(stated)));
    machine.addMateOnAxis("turn", "continuous", "base", "face", "motor", "mountFace", {axis: AssemblyVector(0, 0, 1)});
    machine.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    machine.addMotor("drive", "turn", "motor", "driver");
    return machine;
  }
  static function supply(machine:MachineAssembly, voltage:Float):Void {
    machine.addComponent("supply",
      PowerSupply(materia.machine.control.power.DcVoltage(voltage), materia.machine.control.power.DcCurrent(10)));
    machine.addMate("supply-mount", "fixed", "base", "face", "supply", "mount");
    machine.connectPorts("driver-power", "supply", "power1", "driver", "power");
  }
  static function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
    final model = AssemblyModel("mm");
    machine.addTo(model, "");
    return model.definition("power");
  }
  static function rate(machine:MachineAssembly):Float {
    final actuators = definition(machine).actuators;
    if (actuators == null || actuators.length != 1) throw "A powered fixture needs one actuator";
    return actuators[0].maxRate;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, message);
  }
  public static function run():Void {
    materia.machine.robotics.RoboticsComponents.registerDefault();
    final nominal = NemaStepper.frame(23).usableSpeed(24);
    final fallback = fixture(24);
    near(rate(fallback), nominal, "An unmodelled supply uses the driver's stated voltage");
    supply(fallback, 48);
    near(rate(fallback), 2 * nominal, "Late wiring replaces the fallback on the next compilation");
    final powered = fixture(null);
    rejects(() -> {
      rate(powered);
    }, "A driver without a fallback must have a powered service graph");
    supply(powered, 24);
    near(rate(powered), nominal, "A wired supply gives the nominal motor curve");
    final source = powered.upstream("driver", "power");
    check(!source.external && source.port.instanceId == "supply", "Power traces to the modelled supply member");
    final rebuilt = MachineAssembly.decode(powered.encode());
    near(rate(rebuilt), nominal, "A saved powered machine resolves its service graph again");
    final baseEdited:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(powered.describe())).unwrap();
    final editedMachine = baseEdited.machine;
    final edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
      mechanical: baseEdited.mechanical,
      subassemblies: baseEdited.subassemblies,
      machine: {members: [for (member in editedMachine.members) member.occurrence
      != "supply" ? member : {occurrence: member.occurrence, source: switch member.source {
        case Typed(id, values):
          Typed(id,
            [for (entry in values) entry.name != "voltage" ? entry : {name: "voltage", value: SavedValue.Number(48)}]);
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
    near(rate(MachineAssembly.fromDescription(edited)),
      2 * nominal,
      "Editing the supply rebuilds the torque-speed curve");
    final included = MachineAssembly();
    included.include("unit", powered);
    near(rate(included), nominal, "Included power connections retain their member prefixes");
    near(rate(MachineAssembly.decode(included.encode())), nominal, "Nested reconstruction keeps its supplied voltage");
    final outside = fixture(24);
    outside.exposePort("power", "driver", "power");
    near(rate(outside), nominal, "An exposed boundary still needs the driver's stated voltage");
    final excessive = fixture(null);
    supply(excessive, 60);
    rejects(() -> {
      rate(excessive);
    }, "A supply outside the driver voltage range must be rejected");
    final unknown = fixture(24);
    unknown.addComponent("upstream-driver",
      MotorDriver("GENERIC-DM542",
      materia.machine.control.power.PhaseRmsCurrent(2.8),
      16,
      materia.machine.control.power.DcVoltage(24)));
    unknown.addMate("upstream-mount", "fixed", "base", "face", "upstream-driver", "mount");
    unknown.connectPorts("unknown-voltage", "upstream-driver", "motor", "driver", "power");
    rejects(() -> {
      rate(unknown);
    }, "A modelled source without an output voltage cannot silently use the fallback");
    final servo = MachineAssembly();
    servo.addComponent("base", RobotFlange(50));
    servo.addComponent("motor",
      materia.machine.robotics.ArmJoint(80, 80, null, materia.machine.motion.ServoMotor.model("GENERIC-SERVO-50W")));
    servo.addComponent("driver", MotorDriver("GENERIC-AC-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(5)));
    servo.addComponent("servo-supply",
      PowerSupply(materia.machine.control.power.DcVoltage(310),
      materia.machine.control.power.DcCurrent(5),
      1,
      120,
      60,
      30,
      1000));
    servo.connectPorts("servo-power", "servo-supply", "power1", "driver", "power");
    servo.addMateOnAxis("turn", "continuous", "base", "face", "motor", "stator", {axis: AssemblyVector(0, 0, 1)});
    servo.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    servo.addMotor("drive", "turn", "motor", "driver");
    servo.addComponent("first", materia.machine.motion.ShaftEncoder(4096));
    servo.addComponent("second", materia.machine.motion.ShaftEncoder(8192));
    servo.addMate("first-mount", "fixed", "base", "face", "first", "mount");
    servo.addMate("second-mount", "fixed", "base", "face", "second", "mount");
    servo.addEncoder("z-feedback", "turn", "first", "drive");
    servo.addEncoder("a-feedback", "turn", "second", "drive");
    final restored = definition(MachineAssembly.decode(servo.encode()));
    check(restored.encoders != null
      && restored.encoders.length == 2 && restored.actuators != null && restored.actuators[0].encoder == "a-feedback",
      "Feedback rewiring survives canonical sensor sorting without losing either explicit sensor");
  }
}
