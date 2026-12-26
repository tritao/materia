import cadkit.modeling.AssemblyModel;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MachineAssemblyDescription;
import machinekit.assembly.MachineAssemblyDescription.MemberSource;
import machinekit.assembly.MachineAssemblyDescription.SavedValue;
import machinekit.motion.MotorDriver;
import machinekit.motion.NemaStepper;
import machinekit.motion.PowerSupply;
import machinekit.robotics.RobotFlange;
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
    var machine = new MachineAssembly();
    machine.addComponent("base", new RobotFlange(50));
    machine.addComponent("motor", NemaStepper.frame(23));
    machine.addComponent("driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      stated == null ? null : new machinekit.power.DcVoltage(stated)));
    machine.addMateOnAxis("turn", "continuous", "base", "face", "motor", "mountFace", new AssemblyVector(0, 0, 1));
    machine.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    machine.addMotor("drive", "turn", "motor", "driver");
    return machine;
  }
  static function supply(machine:MachineAssembly, voltage:Float):Void {
    machine.addComponent("supply",
      new PowerSupply(new machinekit.power.DcVoltage(voltage), new machinekit.power.DcCurrent(10)));
    machine.addMate("supply-mount", "fixed", "base", "face", "supply", "mount");
    machine.connectPorts("driver-power", "supply", "power1", "driver", "power");
  }
  static function definition(machine:MachineAssembly):materia.assembly.AssemblyDefinition {
    var model = new AssemblyModel("mm");
    machine.addTo(model, "");
    return model.definition("power");
  }
  static function rate(machine:MachineAssembly):Float {
    var actuators = definition(machine).actuators;
    if (actuators == null || actuators.length != 1) throw "A powered fixture needs one actuator";
    return actuators[0].maxRate;
  }
  static function rejects(action:Void->Void, message:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, message);
  }
  public static function run():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    var nominal = NemaStepper.frame(23).usableSpeed(24);
    var fallback = fixture(24);
    near(rate(fallback), nominal, "An unmodelled supply uses the driver's stated voltage");
    supply(fallback, 48);
    near(rate(fallback), 2 * nominal, "Late wiring replaces the fallback on the next compilation");
    var powered = fixture(null);
    rejects(() -> {
      rate(powered);
    }, "A driver without a fallback must have a powered service graph");
    supply(powered, 24);
    near(rate(powered), nominal, "A wired supply gives the nominal motor curve");
    var source = powered.upstream("driver", "power");
    check(!source.external && source.port.instanceId == "supply", "Power traces to the modelled supply member");
    var rebuilt = MachineAssembly.decode(powered.encode());
    near(rate(rebuilt), nominal, "A saved powered machine resolves its service graph again");
    var baseEdited:MachineAssemblyDescription =
      std.wire.JsonWire.decode<MachineAssemblyDescription>(std.wire.JsonWire.encode(powered.describe())).unwrap();
    var editedMachine = baseEdited.machine;
    var edited:MachineAssemblyDescription = {schemaVersion: baseEdited.schemaVersion,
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
    var included = new MachineAssembly();
    included.include("unit", powered);
    near(rate(included), nominal, "Included power connections retain their member prefixes");
    near(rate(MachineAssembly.decode(included.encode())), nominal, "Nested reconstruction keeps its supplied voltage");
    var outside = fixture(24);
    outside.exposePort("power", "driver", "power");
    near(rate(outside), nominal, "An exposed boundary still needs the driver's stated voltage");
    var excessive = fixture(null);
    supply(excessive, 60);
    rejects(() -> {
      rate(excessive);
    }, "A supply outside the driver voltage range must be rejected");
    var unknown = fixture(24);
    unknown.addComponent("upstream-driver",
      new MotorDriver("GENERIC-DM542",
      new machinekit.power.PhaseRmsCurrent(2.8),
      16,
      new machinekit.power.DcVoltage(24)));
    unknown.addMate("upstream-mount", "fixed", "base", "face", "upstream-driver", "mount");
    unknown.connectPorts("unknown-voltage", "upstream-driver", "motor", "driver", "power");
    rejects(() -> {
      rate(unknown);
    }, "A modelled source without an output voltage cannot silently use the fallback");
    var servo = new MachineAssembly();
    servo.addComponent("base", new RobotFlange(50));
    servo.addComponent("motor",
      new machinekit.robotics.ArmJoint(80, 80, null, machinekit.motion.ServoMotor.model("GENERIC-SERVO-50W")));
    servo.addComponent("driver", new MotorDriver("GENERIC-AC-SERVO-AMP", new machinekit.power.PhaseRmsCurrent(5)));
    servo.addComponent("servo-supply",
      new machinekit.motion.PowerSupply(new machinekit.power.DcVoltage(310),
      new machinekit.power.DcCurrent(5),
      1,
      120,
      60,
      30,
      1000));
    servo.connectPorts("servo-power", "servo-supply", "power1", "driver", "power");
    servo.addMateOnAxis("turn", "continuous", "base", "face", "motor", "stator", new AssemblyVector(0, 0, 1));
    servo.addMate("driver-mount", "fixed", "base", "face", "driver", "mount");
    servo.addMotor("drive", "turn", "motor", "driver");
    servo.addComponent("first", new machinekit.motion.ShaftEncoder(4096));
    servo.addComponent("second", new machinekit.motion.ShaftEncoder(8192));
    servo.addMate("first-mount", "fixed", "base", "face", "first", "mount");
    servo.addMate("second-mount", "fixed", "base", "face", "second", "mount");
    servo.addEncoder("z-feedback", "turn", "first", "drive");
    servo.addEncoder("a-feedback", "turn", "second", "drive");
    var restored = definition(MachineAssembly.decode(servo.encode()));
    check(restored.encoders != null
      && restored.encoders.length == 2 && restored.actuators != null && restored.actuators[0].encoder == "a-feedback",
      "Feedback rewiring survives canonical sensor sorting without losing either explicit sensor");
  }
}
