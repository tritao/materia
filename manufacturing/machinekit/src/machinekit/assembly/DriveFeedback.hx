package machinekit.assembly;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssemblyDescription.BeltPathRecord;
import machinekit.assembly.MachineAssemblyDescription.CounterbalanceRecord;
import machinekit.assembly.MachineAssemblyDescription.CylinderRecord;
import machinekit.assembly.MachineAssemblyDescription.EncoderRecord;
import machinekit.assembly.MachineAssemblyDescription.MotorRecord;
import machinekit.assembly.MachineAssemblyDescription.SwitchSourceRecord;
import machinekit.assembly.MachineAssemblyDescription.TransmissionRecord;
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
      for (edge in flat.definition.joints) {
        if (edge.role == AssemblyJointRole.Tree
          && edge.child == member) {
          parent = edge.parent;
        }
      }
      if (parent == null) return false;
      member = parent;
    }
    throw "Switch geometry contains a cyclic member chain";
  }

  public static function resolveSwitch(flat:FlatAssembly,
      contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      state:AssemblyState):materia.assembly.AssemblyDefinition.AssemblySwitch {
    var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
    for (candidate in flat.definition.joints) {
      if (candidate.id == contact.joint) edge = candidate;
    }
    if (edge == null
      || edge.type != materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic || !followsSwitchJoint(flat,
      contact.trigger,
      edge.child) || followsSwitchJoint(flat,
      contact.part,
      edge.child)) {
      throw 'Switch "${contact.id}" needs a fixed switch and a trigger carried by its prismatic joint';
    }
    if (contact.id == null || contact.id == "" || (contact.role != "home" && contact.role != "limit")
      || (contact.side != -1 && contact.side != 1)) {
      throw "Switch needs a valid ID, role and side";
    }
    if (contact.driveJoint != null) {
      var driveFound = false;
      for (drive in flat.definition.joints) {
        if (drive.id == contact.driveJoint
          && drive.type != materia.assembly.AssemblyDefinition.AssemblyJointType.Fixed) {
          driveFound = true;
        }
      }
      if (!driveFound) throw 'Switch "${contact.id}" has no movable drive joint "${contact.driveJoint}"';
    }
    final member = flat.member(contact.part);
    final source = member as? machinekit.motion.SwitchPart ?? throw 'Part "${contact.part}" is not a switch';
    final connector = source.tripConnector();
    final hysteresis = source.switchHysteresis();
    final repeatability = source.switchRepeatability();
    if (!Math.isFinite(hysteresis) || hysteresis < 0 || !Math.isFinite(repeatability)
      || repeatability < 0) {
      throw "Switch hysteresis and repeatability must be finite and non-negative";
    }
    final base = state.worldConnector(edge.parent, edge.parentConnector);
    final axis = AssemblyFrames.transformVector(base, edge.axis.x, edge.axis.y, edge.axis.z);
    final norm = axis.x * axis.x + axis.y * axis.y + axis.z * axis.z;
    if (!(norm > 0) || !Math.isFinite(norm)) throw "Switch joint has no finite direction";
    final switchPoint = state.worldConnector(contact.part, connector);
    final triggerPoint = state.worldConnector(contact.trigger, contact.triggerConnector);
    final trip = state.joint(contact.joint) + ((switchPoint.x - triggerPoint.x) * axis.x
      + (switchPoint.y - triggerPoint.y) * axis.y + (switchPoint.z - triggerPoint.z) * axis.z) / Math.sqrt(norm);
    final movement = trip - state.joint(contact.joint);
    final length = Math.sqrt(norm);
    final dx = switchPoint.x - triggerPoint.x - axis.x * movement / length;
    final dy = switchPoint.y - triggerPoint.y - axis.y * movement / length;
    final dz = switchPoint.z - triggerPoint.z - axis.z * movement / length;
    if (dx * dx + dy * dy + dz * dz > 1e-10) throw 'Switch "${contact.id}" trigger path misses its trip connector';
    // The stated uncertainty band must leave room on both sides before an end stop.
    final limits = edge.limits;
    final room = limits.overtravel ?? 0.0;
    final bound = contact.side < 0 ? limits.lower : limits.upper;
    if (bound == null || !(room > 0) || !Math.isFinite(trip) || contact.side * (trip - bound)
      <= repeatability || contact.side * (trip - bound) + repeatability
      >= room) {
      throw 'Switch "${contact.id}" trip must lie strictly between the soft limit and its end stop';
    }
    return {
      id: contact.id,
      joint: contact.joint,
      part: contact.part,
      connector: connector,
      trigger: contact.trigger,
      triggerConnector: contact.triggerConnector,
      role: contact.role,
      side: contact.side,
      trip: trip,
      hysteresis: hysteresis,
      repeatability: repeatability,
      seed: contact.seed,
      driveJoint: contact.driveJoint,
      homeAfter: contact.homeAfter,
      limitOnceReferenced: contact.limitOnceReferenced
    };
  }

  public static function copySwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      map:(String) -> String):materia.assembly.AssemblyDefinition.AssemblySwitch return materia.assembly.AssemblyDefinitionFlattener
    .copySwitch(contact,
    map);

  public static function checkSensor(flat:FlatAssembly, record:AssemblySensor):Void {
    for (sensor in flat.sensors) {
      if (sensor.id == record.id) throw 'Duplicate assembly sensor "${record.id}"';
    }
    for (encoder in flat.encoders) {
      if (encoder.encoder == record.id) throw 'Duplicate assembly sensor "${record.id}"';
    }
  }

  /** Bind a measured switch to an actual field terminal, never to a guessed member name. */
  public static function checkSwitchSource(flat:FlatAssembly, record:SwitchSourceRecord):Void {
    if (record == null || record.sensor == null || record.sensor == "" || record.instanceId == null
      || record.portName == null) {
      throw "Joint-switch source needs a sensor and a physical output terminal";
    }
    final sensors = [for (sensor in flat.sensors) if (sensor.id == record.sensor) sensor];
    if (sensors.length != 1 || sensors[0].kind != "joint_switch")
      throw 'Source "${record.instanceId}/${record.portName}" does not supply a declared joint switch "${record.sensor}"';
    final port = flat.member(record.instanceId).port(record.portName);
    if (port.kind != machinekit.component.PortKind.Signal || port.role != machinekit.component.PortRole.Supply)
      throw 'Joint switch "${record.sensor}" needs a signal output at "${record.instanceId}/${record.portName}"';
    for (existing in flat.switchSources) {
      if (existing.sensor == record.sensor) throw 'Joint switch "${record.sensor}" has multiple physical sources';
      if (existing.instanceId == record.instanceId && existing.portName == record.portName)
        throw 'Physical output "${record.instanceId}/${record.portName}" supplies multiple joint-switch meanings';
    }
  }

  public static function copySwitchSource(record:SwitchSourceRecord, map:(String) -> String):SwitchSourceRecord
    return {sensor: map(record.sensor), instanceId: map(record.instanceId), portName: record.portName};

  static function compileSensors(flat:FlatAssembly):Array<AssemblySensor> {
    final result:Array<AssemblySensor> = [];
    for (record in flat.sensors) {
      if (record.kind == "joint_switch" || record.kind == "at_speed") {
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (joint in flat.definition.joints) {
          if (joint.id == record.joint) edge = joint;
        }
        if (edge == null || edge.role != AssemblyJointRole.Tree
          || (edge.type != AssemblyJointType.Prismatic && edge.type != AssemblyJointType.Revolute
          && edge.type != AssemblyJointType.Continuous)) {
          throw 'Native sensor "${record.id}" needs a moving tree joint';
        }
        if (record.kind == "joint_switch") {
          final lower = record.windowLower;
          final upper = record.windowUpper;
          final hysteresis = record.hysteresis;
          if (lower == null || upper == null || !Math.isFinite(lower)
            || !Math.isFinite(upper) || lower > upper || hysteresis == null || !Math.isFinite(hysteresis)
            || hysteresis < 0) {
            throw 'Joint switch "${record.id}" has an invalid window or hysteresis';
          }
          // Switch heads can sense a member while it compresses a real end stop.
          // `overtravel` is the mechanical room beyond the commanded joint limits.
          final overtravel = edge.limits.overtravel ?? 0.0;
          if ((edge.limits.lower != null
            && lower < edge.limits.lower - overtravel) || (edge.limits.upper != null && upper > edge.limits.upper
            + overtravel)) {
            throw 'Joint switch "${record.id}" lies outside mechanical travel including end-stop room';
          }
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
          final threshold = record.windowLower;
          if (threshold == null || !(threshold > 0 && threshold < 1) || record.hysteresis == null
            || !(record.hysteresis >= 0 && record.hysteresis < 1) || !Math.isFinite(threshold
            + record.hysteresis)) {
            throw 'At-speed sensor "${record.id}" needs fractional tolerance and hysteresis';
          }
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
        final supply = record.occurrence;
        final setpoint = record.windowLower;
        final hysteresis = record.hysteresis;
        if (supply == null || flat.member(supply).pressureSource() == null)
          throw 'Pressure switch "${record.id}" needs a fluid supply';
        if (setpoint == null || hysteresis == null || !Math.isFinite(setpoint + hysteresis)
          || !(setpoint > 0) || !(hysteresis >= 0 && hysteresis < setpoint)) {
          throw 'Pressure switch "${record.id}" needs a positive setpoint and a hysteresis below it';
        }
        result.push({
          id: record.id,
          role: record.role,
          kind: record.kind,
          occurrence: supply,
          windowLower: setpoint,
          hysteresis: hysteresis
        });
      } else {
        final range = record.range;
        final occurrence = record.occurrence;
        final connector = record.connector;
        final boxes = record.zoneBoxes;
        if (occurrence == null || connector == null) throw 'Volume sensor "${record.id}" needs a connector';
        if (record.kind == "robot_zone") {
          if (!materia.assembly.AssemblyDefinitionCodec
            .validZoneBoxes(boxes)) {
            throw 'Robot zone "${record.id}" needs boxes of a centre and three positive half extents';
          }
        } else if (range == null || !(range > 0)
          || !Math.isFinite(range)) {
          throw 'Presence sensor "${record.id}" needs a connector and positive range';
        }
        var found = false;
        for (entry in flat.requireDefinition(occurrence).connectors) {
          if (entry.name == connector) found = true;
        }
        if (!found) throw 'Unknown connector "$occurrence/$connector"';
        if (record.kind == "robot_zone") {
          result.push({
            id: record.id,
            role: record.role,
            kind: record.kind,
            occurrence: occurrence,
            connector: connector,
            zoneBoxes: boxes?.copy()
          });
        }
        else {
          result.push({
            id: record.id,
            role: record.role,
            kind: record.kind,
            occurrence: occurrence,
            connector: connector,
            range: range
          });
        }
      }
    }
    return result;
  }

  public static function copyCounterbalance(record:CounterbalanceRecord, map:(String) -> String):CounterbalanceRecord
    return {id: map(record.id), joint: map(record.joint), cylinder: map(record.cylinder)};

  public static function copyCylinder(record:CylinderRecord, map:(String) -> String):CylinderRecord return {
    actuator: map(record.actuator),
    joint: map(record.joint),
    cylinder: map(record.cylinder),
    valve: map(record.valve),
    phases: record.phases == null ? null : {
      approach: record.phases.approach,
      working: record.phases.working,
      returning: record.phases.returning,
      changePoint: record.phases.changePoint
    }
  };

  public static function copySensor(sensor:AssemblySensor, map:(String) -> String):AssemblySensor return {
    id: map(sensor.id),
    kind: sensor.kind,
    joint: sensor.joint == null ? null : map(sensor.joint),
    occurrence: sensor.occurrence == null ? null : map(sensor.occurrence),
    connector: sensor.connector,
    windowLower: sensor.windowLower,
    windowUpper: sensor.windowUpper,
    hysteresis: sensor.hysteresis,
    range: sensor.range,
    zoneBoxes: sensor.zoneBoxes?.copy(),
    role: sensor.role
  };

  public static function copyTransmission(transmission:TransmissionRecord,
      map:(String) -> String):TransmissionRecord return {
        coupling: map(transmission.coupling),
        source: TransmissionResolver.mapSource(transmission.source, map),
        sense: transmission.sense,
        leaderZero: transmission.leaderZero,
        stiffness: transmission.stiffness,
        rackReducer: transmission.rackReducer == null ? null : map(transmission.rackReducer),
        rackPreload: transmission.rackPreload == null ? null : map(transmission.rackPreload),
        dampingRatio: transmission.dampingRatio,
        calibration: transmission.calibration == null ? null
          : materia.assembly.BeltCalibration.BeltCalibrations.copy(transmission.calibration, map),
        backlash: transmission.backlash,
        drag: transmission.drag,
        near: transmission.near,
        far: transmission.far,
        unsupported: transmission.unsupported
      };

  public static function copyMotor(motor:MotorRecord, map:(String) -> String):MotorRecord {
    final process = motor.processVelocity;
    final brake = motor.brake;
    return {
      actuator: map(motor.actuator),
      joint: map(motor.joint),
      motor: map(motor.motor),
      driver: map(motor.driver),
      margin: motor.margin,
      gearbox: motor.gearbox == null ? null : map(motor.gearbox),
      servoBandwidthHz: motor.servoBandwidthHz,
      servoDampingRatio: motor.servoDampingRatio,
      processVelocity: process == null ? null : {
        speedChannel: map(process.speedChannel),
        directionChannel: map(process.directionChannel),
        radiansPerSpeedUnit: process.radiansPerSpeedUnit
      },
      brake: brake == null ? null : {
        part: map(brake.part),
        releaseChannel: map(brake.releaseChannel),
        releasedSensor: map(brake.releasedSensor),
        releaseTimeoutMs: brake.releaseTimeoutMs,
        feedbackMaxAgeMs: brake.feedbackMaxAgeMs
      }
    };
  }

  public static function copyEncoder(encoder:EncoderRecord, map:(String) -> String):EncoderRecord return {
    encoder: map(encoder.encoder),
    joint: map(encoder.joint),
    part: map(encoder.part),
    actuator: encoder.actuator == null ? null : map(encoder.actuator)
  };

  public static function copyBeltPath(path:BeltPathRecord, map:(String) -> String):BeltPathRecord {
    final clamp = path.clamp;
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
