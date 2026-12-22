package machinekit.assembly;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssemblyDescription.BeltPathRecord;
import machinekit.assembly.MachineAssemblyDescription.CounterbalanceRecord;
import machinekit.assembly.MachineAssemblyDescription.CylinderRecord;
import machinekit.assembly.MachineAssemblyDescription.EncoderRecord;
import machinekit.assembly.MachineAssemblyDescription.MotorRecord;
import machinekit.assembly.MachineAssemblyDescription.SwitchSourceRecord;
import machinekit.assembly.MachineAssemblyDescription.TransmissionRecord;
import machinekit.transmission.TransmissionResolver;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblySensor;
import materia.assembly.AssemblyFrames;

/** Switch geometry, sensor compilation, and drive record copy helpers for `DriveSystem`. */
@:allow(machinekit.assembly.DriveSystem)
@:allow(machinekit.assembly.DriveTransmission)
@:allow(machinekit.assembly.DriveMotors)
class DriveFeedback {
  static function followsSwitchJoint(flat:FlatAssembly, member:String, child:String):Bool {
    for (_ in 0...flat.definition.joints.length + 1) {
      if (member == child) return true;
      var parent:Null<String> = null;
      for (edge in flat.definition.joints) if (edge.role == AssemblyJointRole.Tree
        && edge.child == member) parent = edge.parent;
      if (parent == null) return false;
      member = parent;
    }
    throw "Switch geometry contains a cyclic member chain";
  }

  public static function resolveSwitch(flat:FlatAssembly,
      contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      state:AssemblyState):Void {
    var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
    for (candidate in flat.definition.joints) if (candidate.id == contact.joint) edge = candidate;
    if (edge == null
      || edge.type != materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic || !followsSwitchJoint(flat,
      contact.trigger,
      edge.child) || followsSwitchJoint(flat,
      contact.part,
      edge.child)) throw 'Switch "${contact.id}" needs a fixed switch and a trigger carried by its prismatic joint';
    if (contact.id == null || contact.id.length == 0 || (contact.role != "home" && contact.role != "limit")
      || (contact.side != -1 && contact.side != 1)) throw "Switch needs a valid ID, role and side";
    if (contact.driveJoint != null) {
      var driveFound = false;
      for (drive in flat.definition.joints) if (drive.id == contact.driveJoint
        && drive.type != materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed) driveFound = true;
      if (!driveFound) throw 'Switch "${contact.id}" has no movable drive joint "${contact.driveJoint}"';
    }
    var member = flat.member(contact.part);
    if (!(member is machinekit.motion.SwitchPart)) throw 'Part "${contact.part}" is not a switch';
    var source:machinekit.motion.SwitchPart = cast member;
    contact.connector = source.tripConnector();
    contact.hysteresis = source.switchHysteresis();
    contact.repeatability = source.switchRepeatability();
    if (!Math.isFinite(contact.hysteresis) || contact.hysteresis < 0 || !Math.isFinite(contact.repeatability)
      || contact.repeatability < 0) throw "Switch hysteresis and repeatability must be finite and non-negative";
    var base = state.worldConnector(edge.parent, edge.parentConnector);
    var axis = AssemblyFrames.transformVector(base, edge.axis.x, edge.axis.y, edge.axis.z);
    var norm = axis.x * axis.x + axis.y * axis.y + axis.z * axis.z;
    if (!(norm > 0) || !Math.isFinite(norm)) throw "Switch joint has no finite direction";
    var switchPoint = state.worldConnector(contact.part, contact.connector);
    var triggerPoint = state.worldConnector(contact.trigger, contact.triggerConnector);
    contact.trip = state.joint(contact.joint) + ((switchPoint.x - triggerPoint.x) * axis.x
      + (switchPoint.y - triggerPoint.y) * axis.y + (switchPoint.z - triggerPoint.z) * axis.z) / Math.sqrt(norm);
    var movement = contact.trip - state.joint(contact.joint), length = Math.sqrt(norm);
    var dx = switchPoint.x - triggerPoint.x - axis.x * movement / length;
    var dy = switchPoint.y - triggerPoint.y - axis.y * movement / length;
    var dz = switchPoint.z - triggerPoint.z - axis.z * movement / length;
    if (dx * dx + dy * dy + dz * dz > 1e-10) throw 'Switch "${contact.id}" trigger path misses its trip connector';
    // The stated uncertainty band must leave room on both sides before an end stop.
    var limits = edge.limits, room = limits.overtravel == null ? 0.0 : limits.overtravel;
    var bound = contact.side < 0 ? limits.lower : limits.upper;
    if (bound == null || !(room > 0) || !Math.isFinite(contact.trip) || contact.side * (contact.trip - bound)
      <= contact.repeatability || contact.side * (contact.trip - bound) + contact.repeatability
      >= room) throw 'Switch "${contact.id}" trip must lie strictly between the soft limit and its end stop';
  }

  public static function copySwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      map:String->String):materia.assembly.AssemblyDefinition.AssemblySwitch return materia.assembly
    .AssemblyDefinitionFlattener.copySwitch(contact,
    map);


  public static function checkSensor(flat:FlatAssembly, record:AssemblySensor):Void {
    for (sensor in flat.sensors) if (sensor.id == record.id) throw 'Duplicate assembly sensor "${record.id}"';
    for (encoder in flat.encoders) if (encoder.encoder == record.id) throw 'Duplicate assembly sensor "${record.id}"';
  }

  /** Bind a measured switch to an actual field terminal, never to a guessed member name. */
  public static function checkSwitchSource(flat:FlatAssembly, record:SwitchSourceRecord):Void {
    if (record == null || record.sensor == null || record.sensor.length == 0 || record.instanceId == null
      || record.portName == null) throw "Joint-switch source needs a sensor and a physical output terminal";
    var sensors = [for (sensor in flat.sensors) if (sensor.id == record.sensor) sensor];
    if (sensors.length != 1 || sensors[0].kind != "joint_switch")
      throw 'Source "${record.instanceId}/${record.portName}" does not supply a declared joint switch "${record.sensor}"';
    var port = flat.member(record.instanceId).port(record.portName);
    if (port.kind != machinekit.component.PortKind.Signal || port.role != machinekit.component.PortRole.Supply)
      throw 'Joint switch "${record.sensor}" needs a signal output at "${record.instanceId}/${record.portName}"';
    for (existing in flat.switchSources) {
      if (existing.sensor == record.sensor) throw 'Joint switch "${record.sensor}" has multiple physical sources';
      if (existing.instanceId == record.instanceId && existing.portName == record.portName)
        throw 'Physical output "${record.instanceId}/${record.portName}" supplies multiple joint-switch meanings';
    }
  }

  public static function copySwitchSource(record:SwitchSourceRecord, map:String->String):SwitchSourceRecord
    return {sensor: map(record.sensor), instanceId: map(record.instanceId), portName: record.portName};

  static function compileSensors(flat:FlatAssembly):Array<AssemblySensor> {
    var result:Array<AssemblySensor> = [];
    for (record in flat.sensors) {
      if (record.kind == "joint_switch" || record.kind == "at_speed") {
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (joint in flat.definition.joints) if (joint.id == record.joint) edge = joint;
        if (edge == null || edge.role != AssemblyJointRole.Tree
          || (edge.type != AssemblyJointType.Prismatic && edge.type != AssemblyJointType.Revolute
          && edge.type != AssemblyJointType.Continuous)) throw 'Native sensor "${record.id}" needs a moving tree joint';
        if (record.kind == "joint_switch") {
          var lower = record.windowLower, upper = record.windowUpper, hysteresis = record.hysteresis;
          if (lower == null || upper == null || !Math.isFinite(lower)
            || !Math.isFinite(upper) || lower > upper || hysteresis == null || !Math.isFinite(hysteresis)
            || hysteresis < 0) throw 'Joint switch "${record.id}" has an invalid window or hysteresis';
          // Switch heads can sense a member while it compresses a real end stop.
          // `overtravel` is the mechanical room beyond the commanded joint limits.
          var overtravel = edge.limits.overtravel == null ? 0.0 : edge.limits.overtravel;
          if ((edge.limits.lower != null
            && lower < edge.limits.lower - overtravel) || (edge.limits.upper != null && upper > edge.limits.upper
            + overtravel)) throw 'Joint switch "${record.id}" lies outside mechanical travel including end-stop room';
          result.push({
            id: record.id,
            role: record.role,
            kind: record.kind,
            joint: record.joint,
            windowLower: lower,
            windowUpper: upper,
            hysteresis: hysteresis
          });
        } else {
          var threshold = record.windowLower;
          if (threshold == null || !(threshold > 0 && threshold < 1) || record.hysteresis == null
            || !(record.hysteresis >= 0 && record.hysteresis < 1) || !Math.isFinite(threshold
            + record.hysteresis)) throw 'At-speed sensor "${record.id}" needs fractional tolerance and hysteresis';
          result.push({
            id: record.id,
            role: record.role,
            kind: record.kind,
            joint: record.joint,
            windowLower: threshold,
            hysteresis: record.hysteresis
          });
        }
      } else if (record.kind == "pressure_switch") {
        var supply = record.occurrence, setpoint = record.windowLower, hysteresis = record.hysteresis;
        if (supply == null || flat.member(supply).pressureSource() == null)
          throw 'Pressure switch "${record.id}" needs a fluid supply';
        if (setpoint == null || hysteresis == null || !Math.isFinite(setpoint + hysteresis)
          || !(setpoint > 0) || !(hysteresis >= 0 && hysteresis < setpoint))
          throw 'Pressure switch "${record.id}" needs a positive setpoint and a hysteresis below it';
        result.push({
          id: record.id,
          role: record.role,
          kind: record.kind,
          occurrence: supply,
          windowLower: setpoint,
          hysteresis: hysteresis
        });
      } else {
        var range = record.range, occurrence = record.occurrence, connector = record.connector;
        var boxes = record.zoneBoxes;
        if (occurrence == null || connector == null) throw 'Volume sensor "${record.id}" needs a connector';
        if (record.kind == "robot_zone") {
          if (!materia.assembly.AssemblyDefinitionCodec
            .validZoneBoxes(boxes))
            throw 'Robot zone "${record.id}" needs boxes of a centre and three positive half extents';
        } else if (range == null || !(range > 0)
          || !Math.isFinite(range)) throw 'Presence sensor "${record.id}" needs a connector and positive range';
        var found = false;
        for (entry in flat.requireDefinition(occurrence).connectors) if (entry.name == connector) found = true;
        if (!found) throw 'Unknown connector "$occurrence/$connector"';
        if (record.kind == "robot_zone") result.push({
          id: record.id,
          role: record.role,
          kind: record.kind,
          occurrence: occurrence,
          connector: connector,
          zoneBoxes: (cast boxes: Array<Float>).copy()
        });
        else result.push({
          id: record.id,
          role: record.role,
          kind: record.kind,
          occurrence: occurrence,
          connector: connector,
          range: range
        });
      }
    }
    return result;
  }

  public static function copyCounterbalance(record:CounterbalanceRecord, map:String->String):CounterbalanceRecord
    return {id: map(record.id), joint: map(record.joint), cylinder: map(record.cylinder)};


  public static function copyCylinder(record:CylinderRecord, map:String->String):CylinderRecord {
    var copy:CylinderRecord = {
      actuator: map(record.actuator),
      joint: map(record.joint),
      cylinder: map(record.cylinder),
      valve: map(record.valve)
    };
    if (record.phases != null) copy.phases = {
      approach: record.phases.approach,
      working: record.phases.working,
      returning: record.phases.returning,
      changePoint: record.phases.changePoint
    };
    return copy;
  }

  public static function copySensor(sensor:AssemblySensor, map:String->String):AssemblySensor {
    var copy:AssemblySensor = {id: map(sensor.id), kind: sensor.kind};
    if (sensor.joint != null) copy.joint = map(sensor.joint);
    if (sensor.occurrence != null) copy.occurrence = map(sensor.occurrence);
    if (sensor.connector != null) copy.connector = sensor.connector;
    if (sensor.windowLower != null) copy.windowLower = sensor.windowLower;
    if (sensor.windowUpper != null) copy.windowUpper = sensor.windowUpper;
    if (sensor.hysteresis != null) copy.hysteresis = sensor.hysteresis;
    if (sensor.range != null) copy.range = sensor.range;
    if (sensor.zoneBoxes != null) copy.zoneBoxes = sensor.zoneBoxes.copy();
    if (sensor.role != null) copy.role = sensor.role;
    return copy;
  }

  public static function copyTransmission(transmission:TransmissionRecord, map:String->String):TransmissionRecord {
    var copy:TransmissionRecord = {
      coupling: map(transmission.coupling),
      source: TransmissionResolver.mapSource(transmission.source, map),
      sense: transmission.sense,
      leaderZero: transmission.leaderZero
    };
    copy.stiffness = transmission.stiffness;
    if (transmission.rackReducer != null) copy.rackReducer = map(transmission.rackReducer);
    if (transmission.rackPreload != null) copy.rackPreload = map(transmission.rackPreload);
    copy.dampingRatio = transmission.dampingRatio;
    if (transmission.calibration != null) copy.calibration =
      materia.assembly.BeltCalibration.BeltCalibrations.copy(transmission.calibration,
      map);
    copy.backlash = transmission.backlash;
    copy.drag = transmission.drag;
    copy.near = transmission.near;
    copy.far = transmission.far;
    copy.unsupported = transmission.unsupported;
    return copy;
  }

  public static function copyMotor(motor:MotorRecord, map:String->String):MotorRecord {
    var copy:MotorRecord = {
      actuator: map(motor.actuator),
      joint: map(motor.joint),
      motor: map(motor.motor),
      driver: map(motor.driver),
      margin: motor.margin,
      gearbox: motor.gearbox == null ? null : map(motor.gearbox)
    };
    if (motor.servoBandwidthHz != null) copy.servoBandwidthHz = motor.servoBandwidthHz;
    if (motor.servoDampingRatio != null) copy.servoDampingRatio = motor.servoDampingRatio;
    var process = motor.processVelocity;
    if (process != null) copy.processVelocity = {
      speedChannel: map(process.speedChannel),
      directionChannel: map(process.directionChannel),
      radiansPerSpeedUnit: process.radiansPerSpeedUnit
    };
    if (motor.brake != null) {
      var brake = motor.brake;
      copy.brake = {
        part: map(brake.part),
        releaseChannel: map(brake.releaseChannel),
        releasedSensor: map(brake.releasedSensor),
        releaseTimeoutMs: brake.releaseTimeoutMs,
        feedbackMaxAgeMs: brake.feedbackMaxAgeMs
      };
    }
    return copy;
  }

  public static function copyEncoder(encoder:EncoderRecord, map:String->String):EncoderRecord return {
    encoder: map(encoder.encoder),
    joint: map(encoder.joint),
    part: map(encoder.part),
    actuator: encoder.actuator == null ? null : map(encoder.actuator)
  };

  public static function copyBeltPath(path:BeltPathRecord, map:String->String):BeltPathRecord {
    var clamp = path.clamp;
    return {
      belt: map(path.belt),
      clamp: clamp == null ? null : {
        instanceId: map(clamp.instanceId),
        connectorName: clamp.connectorName
      },
      wraps: [for (wrap in path.wraps) {
        instanceId: map(wrap.instanceId), connectorName: wrap.connectorName
      }]
    };
  }
}
