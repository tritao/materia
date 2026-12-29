import materia.machine.assembly.MachineAssembly;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import materia.machine.robotics.ArmGripperTool;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorPlate;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.robotics.RobotFlange;
import materia.machine.robotics.ToolChangerMaster;
import materia.machine.robotics.ToolChangerTool;
import materia.machine.screwdriving.ArmScrewdrivingTool;
import materia.machine.screwdriving.ScrewdriverBit;
import materia.machine.standard.SocketHeadCapScrew;

/** Extra face services are explicit reference interfaces, pending supplier
 * hardware. They must not be inferred from the generic four-pin signal port.
 */
private class CabinetChangerMaster extends ToolChangerMaster {
  public function new() {
    super(2);
    for (service in CabinetToolSet.services()) {
      addPort({name: service.name + "In", kind: service.kind, role: Consumer, iface: service.iface, required: false});
      addPort({name: service.name + "Out", kind: service.kind, role: Supply, iface: service.iface, required: false});
      addBridge(service.name + "In", service.name + "Out");
    }
  }
}
private class CabinetChangerHalf extends ToolChangerTool {
  public function new() {
    super(2);
    for (service in CabinetToolSet.services()) {
      addPort({name: service.name + "In", kind: service.kind, role: Consumer, iface: service.iface, required: false});
      addPort({name: service.name + "Out", kind: service.kind, role: Supply, iface: service.iface, required: false});
      addBridge(service.name + "In", service.name + "Out");
    }
  }
}

/** Reference interchangeable cabinet tools. Generic changer geometry and
 * interfaces are planning inputs; supplier lock/payload qualification is open.
 */
class CabinetToolSet implements ArmTool {
  public private(set) var set:Null<EndEffectorSet>;
  var fitted:Null<EndEffector>;
  final available:Array<String>;
  public function new(public final selected:String, ?available:Array<String>) {
    if (selected != "gripper" && selected != "driver" && selected != "master" && selected != "terminals"
      && selected != "lifter") {
      throw "Unknown cabinet changer tool";
    }
    this.available = if (available == null)
      (if (selected == "lifter") cabinetTools() else if (selected == "terminals") backplateTools() else [
        "gripper",
        "driver"
      ]) else available.copy();
  }
  public function build(flange:RobotFlange):EndEffector {
    final design = reference(flange, available);
    set = design;
    final built = selected == "master" ? design : design.configuration(selected);
    fitted = built;
    return built;
  }
  public function expose(arm:MachineAssembly):Void {
    final configuration = fitted;
    if (configuration == null || configuration.primaryFrame == null) throw "Cabinet changer tool has not been built";
    final contact = configuration.workingFrameReference(configuration.primaryFrame);
    arm.exposeConnector("toolContact", "tool/" + contact.instanceId, contact.connectorName);
    for (name in configuration.portNames()) {
      final port = configuration.port(name);
      arm.exposePort(name, "tool/" + port.instanceId, port.portName);
    }
  }
  public static function reference(flange:RobotFlange, ?available:Array<String>):EndEffectorSet {
    final result = EndEffectorSet();
    result.addComponent("plate", EndEffectorPlate(flange));
    result.addComponent("master", CabinetChangerMaster());
    result.mount("plate", "robot");
    result.addMate("master-mount", "fixed", "plate", "tool", "master", "robot");
    result.workingFrame("coupling", "master", "tool", true);
    result.exposePort("lock", "master", "lock");
    for (i in 1...3) {
      result.exposePort('air$i', "master", 'airIn$i');
      result.exposePort('coupledAir$i', "master", 'airOut$i');
    }
    result.exposePort("signal", "master", "signalIn");
    result.exposePort("coupledSignal", "master", "signalOut");
    final mapping = [
      {robot: "coupledAir1", tool: "air1"},
      {robot: "coupledAir2", tool: "air2"},
      {robot: "coupledSignal", tool: "signal"}
    ];
    for (service in services()) {
      result.exposePort(service.name, "master", service.name + "In");
      result.exposePort("coupled/" + service.name, "master", service.name + "Out");
      mapping.push({robot: "coupled/" + service.name, tool: service.name});
    }
    result.changer("coupling", "master", "tool", mapping);
    for (id in available ?? ["gripper", "driver"]) result.addTool(id, tool(flange, id));
    return result;
  }
  public static function backplateTools():Array<String> return ["gripper", "terminals", "driver"];
  public static function cabinetTools():Array<String> return ["gripper", "terminals", "driver", "lifter"];
  public static function gripperTool(id:String):ArmGripperTool return switch id {
    case "gripper": ArmGripperTool(32, 70, 40, 16);
    case "terminals": ArmGripperTool(25, 20, 40, 8);
    case _: throw "Selected tool is not a cabinet gripper";
  }
  /** Independent tool half and payload, suitable for the parked-tool scene. */
  public static function tool(flange:RobotFlange, id:String):EndEffector {
    final payload:EndEffector = switch id {
      case "gripper": gripperTool(id).build(flange);
      case "terminals": gripperTool(id).build(flange);
      case "driver": ArmScrewdrivingTool(ScrewdriverBit.forSocketScrew(SocketHeadCapScrew.metric("M3", 12), 45, 4,
        0.03)).build(flange);
      case "lifter": CabinetLifterTool().build(flange);
      case _: throw "Unknown cabinet changer payload";
    };
    final result = EndEffector();
    result.addComponent("half", CabinetChangerHalf());
    result.include("payload", payload);
    final mount = payload.mountReference();
    result.mount("half", "master");
    result.addMate("payload-mount", "fixed", "half", "payload", "payload/" + mount.instanceId, mount.connectorName);
    for (i in 1...3) result.exposePort('air$i', "half", 'airIn$i');
    result.exposePort("signal", "half", "signalIn");
    for (service in services()) result.exposePort(service.name, "half", service.name + "In");
    for (name in payload.portNames()) {
      final port = payload.port(name);
      final channel = selectedService(id == "terminals" ? "gripper" : id, name);
      result.connectPorts("service/" + name, "half", channel, "payload/" + port.instanceId, port.portName);
    }
    for (name in payload.workingFrameNames()) {
      final frame = payload.workingFrameReference(name);
      result.workingFrame(name == "tcp" ? "contact" : name, "payload/" + frame.instanceId, frame.connectorName,
        payload.primaryFrame == name);
    }
    return result;
  }
  static function selectedService(tool:String, port:String):String return switch [tool, port] {
    case ["gripper", "compressedAir"]: "airOut1";
    case ["gripper", "open"]: "openOut";
    case ["gripper", "close"]: "closeOut";
    case ["driver", "power"]: "powerOut";
    case ["driver", "control"]: "driverControlOut";
    case ["driver", "vacuum"]: "vacuumOut";
    case ["lifter", "vacuum"]: "vacuumOut";
    case ["lifter", "vacuumEnable"]: "vacuumEnableOut";
    case _: throw 'Unknown cabinet tool service $tool/$port';
  };
  public static function services():Array<{name:String, kind:PortKind, iface:PortInterface}> return [
    {name: "power", kind: ElectricalPower, iface: materia.machine.screwdriving.ScrewdrivingInterfaces.tool()},
    {name: "driverControl", kind: Signal, iface: materia.machine.screwdriving.ScrewdrivingInterfaces.tool()},
    {name: "vacuum", kind: Vacuum, iface: materia.machine.screwdriving.ScrewdrivingInterfaces.vacuum()},
    {name: "open", kind: Signal, iface: Plug("24V-input", 2)},
    {name: "close", kind: Signal, iface: Plug("24V-input", 2)},
    {name: "vacuumEnable", kind: Signal, iface: Plug("digital-valve", 2)}
  ];
}
