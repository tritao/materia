package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly.MachineAssemblyConnector;
import materia.machine.assembly.MachineAssembly.RobotZoneBox;
import materia.machine.assembly.MachineAssembly.TripSwitchOptions;
import materia.machine.assembly.MachineAssemblySnapshot.same;

/** Switch, home prerequisite, and sensor registration helpers for `MachineAssembly`. */
class MachineAssemblySensors {
  /** A physical switch whose trip travel follows its fixed housing and moving trigger. */
  public static function addTripSwitch(assembly:MachineAssembly,
      id:String,
      joint:String,
      part:String,
      trigger:{instanceId:String, connectorName:String},
      side:Int,
      ?options:TripSwitchOptions):Void {
    if (trigger == null) throw "Switch registration requires a trigger connector";
    final role = options?.role ?? "home";
    final seed = options?.seed ?? 1;
    final driveJoint = options?.driveJoint;
    final limitOnceReferenced = options?.limitOnceReferenced ?? false;
    final member = assembly.requireMember(part);
    final source = member as? materia.machine.motion.SwitchPart ?? throw 'Part "$part" is not a switch';
    assembly.requireConnector(trigger.instanceId, trigger.connectorName);
    assembly.requireMember(part).connector(source.tripConnector());
    var contact:materia.assembly.AssemblyDefinition.AssemblySwitch = {
      id: id,
      joint: joint,
      part: part,
      connector: source.tripConnector(),
      trigger: trigger.instanceId,
      triggerConnector: trigger.connectorName,
      role: role,
      side: side,
      trip: 0,
      hysteresis: source.switchHysteresis(),
      repeatability: source.switchRepeatability(),
      seed: seed,
      driveJoint: driveJoint,
      limitOnceReferenced: limitOnceReferenced ? true : null
    };
    if (limitOnceReferenced && role != "home")
      throw 'Switch "$id" can be a limit once referenced only as a home';
    if (assembly.drives.switches
      != null) {
      for (previous in assembly.drives.switches) {
        if (previous.id == id)
          throw 'Duplicate assembly switch "$id"';
      }
    }
    contact = DriveSystem.resolveSwitch(assembly.flat(), contact, AssemblyState(assembly.flat().definition));
    assembly.drives.switches.push(contact);
    assembly.changed();
  }

  /** Declare clearance prerequisites after all physical home switches have been registered. */
  public static function homeAfter(assembly:MachineAssembly, joint:String, prerequisites:Array<String>):Void {
    if (prerequisites == null) throw "Home prerequisites cannot be null";
    final homes = [for (contact in assembly.drives.switches) if (contact.role == "home") contact];
    var found = false;
    final seen = Map<String, Bool>();
    for (id in prerequisites) {
      if (id == joint || seen.exists(id) || [for (contact in homes) if (contact.joint
        == id) contact].length == 0) {
        throw "Home prerequisites must name distinct other switched coordinates";
      }
      seen.set(id, true);
    }
    for (i in 0...assembly.drives.switches.length) {
      final contact = assembly.drives.switches[i];
      if (contact.role == "home" && contact.joint == joint) {
        assembly.drives.switches[i] = {
          id: contact.id,
          joint: contact.joint,
          part: contact.part,
          connector: contact.connector,
          trigger: contact.trigger,
          triggerConnector: contact.triggerConnector,
          role: contact.role,
          side: contact.side,
          trip: contact.trip,
          hysteresis: contact.hysteresis,
          repeatability: contact.repeatability,
          seed: contact.seed,
          driveJoint: contact.driveJoint,
          homeAfter: prerequisites.copy(),
          limitOnceReferenced: contact.limitOnceReferenced
        };
        found = true;
      }
    }
    if (!found) throw 'Home coordinate "$joint" has no physical switches';
    assembly.changed();
  }

  /** A reed or limit switch with an inclusive coordinate window and release hysteresis. */
  public static function addSwitch(assembly:MachineAssembly,
      id:String,
      joint:String,
      window:AssemblyJointLimits,
      hysteresis:Float = 0):Void {
    if (window == null
      || window.lower == null || window.upper == null) {
      throw 'Switch "$id" needs a closed coordinate window';
    }
    addSensorRecord(assembly, {
      id: id,
      kind: "joint_switch",
      joint: joint,
      windowLower: window.lower,
      windowUpper: window.upper,
      hysteresis: hysteresis
    });
  }

  /** The physical output terminal of a joint switch, including a switch on a passive hinge. */
  public static function bindSwitchSource(assembly:MachineAssembly,
      sensor:String,
      instanceId:String,
      portName:String):Void {
    final record:materia.machine.assembly.MachineAssemblyDescription.SwitchSourceRecord = {
      sensor: sensor,
      instanceId: instanceId,
      portName: portName
    };
    DriveSystem.checkSwitchSource(assembly.flat(), record);
    assembly.drives.switchSources.push(record);
    assembly.changed();
  }

  /** Digital speed agreement with the current commanded joint speed, using relative error. */
  public static function addAtSpeed(assembly:MachineAssembly,
      id:String,
      joint:String,
      tolerance:Float = 0.02,
      hysteresis:Float = 0.01):Void {
    if (!(tolerance > 0 && tolerance < 1) || !(hysteresis >= 0 && hysteresis < 1) || !Math.isFinite(tolerance
      + hysteresis)) {
      throw 'At-speed sensor "$id" needs fractional tolerance and hysteresis';
    }
    addSensorRecord(assembly, {id: id, kind: "at_speed", joint: joint, windowLower: tolerance, hysteresis: hysteresis});
  }

  /** A volume presence sensor facing out from an assembly connector. */
  public static function addPresence(assembly:MachineAssembly, id:String, connector:String, range:Float):Void {
    final target = presenceConnector(assembly, connector);
    addSensorRecord(assembly, {
      id: id,
      kind: "presence",
      occurrence: target.instanceId,
      connector: target.connectorName,
      range: range
    });
  }

  /**
   * An air or oil pressure switch on `supply`: on at or above `setpointPa`, off again below `setpointPa - hysteresisPa`.
   * Its field head is a `pressure` DigitalSensor with the same id, wired to the controller that reads it.
   */
  public static function addPressureSwitch(assembly:MachineAssembly,
      id:String,
      supply:String,
      setpointPa:Float,
      hysteresisPa:Float):Void {
    addSensorRecord(assembly, {
      id: id,
      kind: "pressure_switch",
      occurrence: supply,
      windowLower: setpointPa,
      hysteresis: hysteresisPa
    });
  }

  /**
   * A safety zone: reports any robot link or carried part inside any of `boxes`, like an area
   * scanner's field. The boxes are axis-aligned in the frame of an assembly connector, in millimetres.
   */
  public static function addRobotZone(assembly:MachineAssembly,
      id:String,
      connector:String,
      boxes:Array<RobotZoneBox>):Void {
    final target = presenceConnector(assembly, connector);
    final flat:Array<Float> = [];
    for (box in boxes) {
      for (value in [box.x, box.y, box.z, box.halfX, box.halfY, box.halfZ]) flat.push(value);
    }
    addSensorRecord(assembly, {
      id: id,
      kind: "robot_zone",
      occurrence: target.instanceId,
      connector: target.connectorName,
      zoneBoxes: flat
    });
  }

  public static function presenceConnector(assembly:MachineAssembly, name:String):MachineAssemblyConnector {
    if (name == null) throw "Presence sensor needs an exposed or member connector";
    if (assembly.connectorNames().contains(name)) return assembly.connector(name);
    final split = name.splitOnceLast("/");
    if (split == null || split.before == "" || split.after == "")
      throw 'Presence sensor connector "$name" must name occurrence/connector';
    assembly.requireConnector(split.before, split.after);
    return {instanceId: split.before, connectorName: split.after};
  }

  /** Names the part sensor `id` plays in a controller's interlock, such as a robot interface's door switch. */
  public static function setSensorRole(assembly:MachineAssembly, id:String, role:String):Void {
    if (role == null || role.trim() == "") throw 'Sensor "$id" needs a non-empty role';
    for (i in 0...assembly.drives.sensors.length) {
      final sensor = assembly.drives.sensors[i];
      if (sensor.id == id) {
        assembly.drives.sensors[i] = {
          id: sensor.id,
          kind: sensor.kind,
          joint: sensor.joint,
          occurrence: sensor.occurrence,
          connector: sensor.connector,
          windowLower: sensor.windowLower,
          windowUpper: sensor.windowUpper,
          hysteresis: sensor.hysteresis,
          range: sensor.range,
          zoneBoxes: sensor.zoneBoxes,
          role: role
        };
        assembly.changed();
        return;
      }
    }
    throw 'No sensor "$id" to give a role';
  }

  public static function addSensorRecord(assembly:MachineAssembly,
      record:materia.assembly.AssemblyDefinition.AssemblySensor):Void {
    assembly.requireOperationId(record.id);
    DriveSystem.checkSensor(assembly.flat(), record);
    assembly.drives.sensors.push(DriveSystem.copySensor(record, same));
    assembly.changed();
  }
}
