package materia.machine.assembly;

import materia.machine.assembly.MachineAssemblyDescription.BeltPathRecord;
import materia.machine.assembly.MachineAssemblyDescription.CounterbalanceRecord;
import materia.machine.assembly.MachineAssemblyDescription.CylinderRecord;
import materia.machine.assembly.MachineAssemblyDescription.EncoderRecord;
import materia.machine.assembly.MachineAssemblyDescription.MotorRecord;
import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.assembly.MachineAssemblySnapshot.same;
import materia.machine.fluid.CylinderPhaseSpeeds;

/** Transmission, belt, motor, encoder, brake, and cylinder builder helpers for `MachineAssembly`. */
class MachineAssemblyDrives {
  /**
   * Couple joint `follower` to `leader` through the parts of `source`, which set the ratio: the
   * follower sits at zero where the leader is at `leaderZero`. Rebuilding the assembly from its
   * description works the ratio out again from the parts' values then. Returns the ratio.
   */
  public static function addTransmission(assembly:MachineAssembly,
      id:String,
      leader:String,
      follower:String,
      source:Transmission,
      sense:Sense,
      leaderZero:Float = 0):Float {
    final record:TransmissionRecord = {coupling: id, source: source, sense: sense, leaderZero: leaderZero};
    final relation = DriveSystem.resolve(assembly.derived(), record, leader, false, follower);
    final ratio = relation.ratio;
    assembly.addCoupling(id, leader, follower, ratio, {
      offset: -ratio * leaderZero,
      efficiency: relation.efficiency
    });
    DriveSystem.write(assembly.mechanical.couplings, assembly.mechanical.joints, record, relation);
    assembly.drives.transmissions.push(record);
    assembly.changed();
    return ratio;
  }

  static function replaceTransmission(assembly:MachineAssembly, updated:TransmissionRecord):Void {
    final list = assembly.drives.transmissions;
    for (i in 0...list.length) {
      if (list[i].coupling == updated.coupling) {
        list[i] = updated;
        return;
      }
    }
    throw 'No transmission "${updated.coupling}"';
  }

  /** Bind the physical rack-drive allowance owners; SI properties are derived on export/rebuild. */
  public static function setRackDriveParts(assembly:MachineAssembly,
      id:String,
      reducer:Null<String>,
      preload:Null<String>):Void {
    final entry = ownTransmission(assembly, id);
    switch entry.source {
      case RackAndPinion(_, _):
      case _:
        throw "Rack drive allowances need a rack transmission";
    }
    if (reducer != null) assembly.requireMember(reducer);
    if (preload != null) assembly.requireMember(preload);
    replaceTransmission(assembly, {
      coupling: entry.coupling,
      source: entry.source,
      sense: entry.sense,
      leaderZero: entry.leaderZero,
      stiffness: entry.stiffness,
      backlash: entry.backlash,
      drag: entry.drag,
      near: entry.near,
      far: entry.far,
      unsupported: entry.unsupported,
      dampingRatio: entry.dampingRatio,
      calibration: entry.calibration,
      rackReducer: reducer,
      rackPreload: preload
    });
    assembly.changed();
  }

  /** Change each stated allowance independently; rebuilding keeps the fields left alone. */
  public static function setTransmissionOverrides(assembly:MachineAssembly,
      id:String,
      stiffness:AllowanceEdit = Leave,
      backlash:AllowanceEdit = Leave,
      drag:AllowanceEdit = Leave,
      dampingRatio:AllowanceEdit = Leave):Void {
    final entry = ownTransmission(assembly, id);
    final copied = DriveSystem.copyTransmission(entry, same);
    final proposed:TransmissionRecord = {
      coupling: copied.coupling,
      source: copied.source,
      sense: copied.sense,
      leaderZero: copied.leaderZero,
      stiffness: editAllowance(entry.stiffness, stiffness),
      backlash: editAllowance(entry.backlash, backlash),
      drag: editAllowance(entry.drag, drag),
      near: copied.near,
      far: copied.far,
      unsupported: copied.unsupported,
      dampingRatio: editAllowance(entry.dampingRatio, dampingRatio),
      calibration: copied.calibration,
      rackReducer: copied.rackReducer,
      rackPreload: copied.rackPreload
    };
    final relation = DriveSystem.resolve(assembly.derived(), proposed, null, false);
    final updated:TransmissionRecord = {
      coupling: entry.coupling,
      source: entry.source,
      sense: entry.sense,
      leaderZero: entry.leaderZero,
      stiffness: proposed.stiffness,
      backlash: proposed.backlash,
      drag: proposed.drag,
      near: entry.near,
      far: entry.far,
      unsupported: entry.unsupported,
      dampingRatio: proposed.dampingRatio,
      calibration: entry.calibration,
      rackReducer: entry.rackReducer,
      rackPreload: entry.rackPreload
    };
    replaceTransmission(assembly, updated);
    DriveSystem.write(assembly.mechanical.couplings, assembly.mechanical.joints, updated, relation);
    assembly.changed();
  }

  /** Apply measured effective cord properties to every local motion relation of each selected physical belt.
   * Preflight against complete geometry before mutation; callers receive a new derived snapshot on next use. */
  public static function calibrateBelts(assembly:MachineAssembly,
      values:Map<String, materia.assembly.BeltCalibration>):Void {
    final proposals:Array<TransmissionRecord> = [];
    final flat = assembly.derived();
    flat.diagnostics.throwIfErrors();
    for (belt => calibration in values) {
      var found = false;
      for (entry in assembly.drives.transmissions) {
        switch entry.source {
          case TimingBelt(id, _) if (id == belt):
            final copied = DriveSystem.copyTransmission(entry, same);
            final proposed:TransmissionRecord = {
              coupling: copied.coupling,
              source: copied.source,
              sense: copied.sense,
              leaderZero: copied.leaderZero,
              stiffness: copied.stiffness,
              backlash: copied.backlash,
              drag: copied.drag,
              near: copied.near,
              far: copied.far,
              unsupported: copied.unsupported,
              dampingRatio: copied.dampingRatio,
              calibration: materia.assembly.BeltCalibration.BeltCalibrations.copy(calibration, same),
              rackReducer: copied.rackReducer,
              rackPreload: copied.rackPreload
            };
            DriveSystem.resolve(flat, proposed, null, true);
            proposals.push(proposed);
            found = true;
          case _:
        }
      }
      if (!found) throw 'No local carriage timing belt "$belt"';
    }
    if (proposals.length == 0) throw "Calibration needs at least one physical belt";
    for (proposed in proposals) {
      final entry = ownTransmission(assembly, proposed.coupling);
      replaceTransmission(assembly, {
        coupling: entry.coupling,
        source: entry.source,
        sense: entry.sense,
        leaderZero: entry.leaderZero,
        stiffness: entry.stiffness,
        backlash: entry.backlash,
        drag: entry.drag,
        near: entry.near,
        far: entry.far,
        unsupported: entry.unsupported,
        dampingRatio: entry.dampingRatio,
        calibration: proposed.calibration,
        rackReducer: entry.rackReducer,
        rackPreload: entry.rackPreload
      });
    }
    assembly.changed();
  }

  /** Clear a measured property deliberately before authoring a competing override. */
  public static function clearBeltCalibration(assembly:MachineAssembly, belt:String):Void {
    var found = false;
    final list = assembly.drives.transmissions;
    for (i in 0...list.length) {
      final entry = list[i];
      switch entry.source {
        case TimingBelt(id, _) if (id == belt):
          list[i] = {
            coupling: entry.coupling,
            source: entry.source,
            sense: entry.sense,
            leaderZero: entry.leaderZero,
            stiffness: entry.stiffness,
            backlash: entry.backlash,
            drag: entry.drag,
            near: entry.near,
            far: entry.far,
            unsupported: entry.unsupported,
            dampingRatio: entry.dampingRatio,
            calibration: null,
            rackReducer: entry.rackReducer,
            rackPreload: entry.rackPreload
          };
          found = true;
        case _:
      }
    }
    if (!found) throw 'No local carriage timing belt "$belt"';
    assembly.changed();
  }

  static function editAllowance(current:Null<Float>, edit:AllowanceEdit):Null<Float> return switch edit {
    case Leave:
      current;
    case Clear:
      null;
    case State(value):
      value;
  };

  /**
   * Says how the ends of lead screw transmission `id` are held (`near` is the end by its motor), over
   * `unsupported` mm (the whole screw by default). The screw's joint is then capped at 80% of its first
   * bending speed (`LeadScrew.criticalSpeed`); the cap flows through `RobotModel.coupledLimits` to
   * its axis. Call it once the screw's joint exists. Returns the cap in rad/s.
   */
  public static function supportScrew(assembly:MachineAssembly,
      id:String,
      near:materia.machine.motion.ScrewSupport,
      far:materia.machine.motion.ScrewSupport,
      ?unsupported:Float):Float {
    final entry = ownTransmission(assembly, id);
    if (!switch entry.source {
      case LeadScrew(_, _):
        true;
      default:
        false;
    }) {
      throw 'Transmission "$id" is not a lead screw';
    }
    final copied = DriveSystem.copyTransmission(entry, same);
    final proposed:TransmissionRecord = {
      coupling: copied.coupling,
      source: copied.source,
      sense: copied.sense,
      leaderZero: copied.leaderZero,
      stiffness: copied.stiffness,
      backlash: copied.backlash,
      drag: copied.drag,
      near: near,
      far: far,
      unsupported: unsupported,
      dampingRatio: copied.dampingRatio,
      calibration: copied.calibration,
      rackReducer: copied.rackReducer,
      rackPreload: copied.rackPreload
    };
    final relation = DriveSystem.resolve(assembly.derived(), proposed, null, false);
    final updated:TransmissionRecord = {
      coupling: entry.coupling,
      source: entry.source,
      sense: entry.sense,
      leaderZero: entry.leaderZero,
      stiffness: entry.stiffness,
      backlash: entry.backlash,
      drag: entry.drag,
      near: near,
      far: far,
      unsupported: unsupported,
      dampingRatio: entry.dampingRatio,
      calibration: entry.calibration,
      rackReducer: entry.rackReducer,
      rackPreload: entry.rackPreload
    };
    replaceTransmission(assembly, updated);
    DriveSystem.write(assembly.mechanical.couplings, assembly.mechanical.joints, updated, relation);
    assembly.changed();
    final cap = relation.followerSpeedCap;
    if (cap == null) throw 'Transmission "$id" has no supports';
    return cap;
  }

  static function ownTransmission(assembly:MachineAssembly, id:String):TransmissionRecord {
    final entry = assembly.drives.transmission(id);
    if (entry == null) throw 'No transmission "$id"';
    return entry;
  }

  /** The transmission behind coupling `id`, or null when its ratio is a plain number. */
  public static function transmissionFor(assembly:MachineAssembly, id:String):Null<TransmissionRecord> {
    for (entry in assembly.flat().transmissions) {
      if (entry.coupling == id) {
        return DriveSystem.copyTransmission(entry,
          same);
      }
    }
    return null;
  }

  /** State the belt's physical clamp and pulley centres, in path order. */
  public static function addBeltPath(assembly:MachineAssembly, path:BeltPathRecord):Void {
    assembly.requireMember(path.belt);
    final clamp = path.clamp;
    if (clamp != null) assembly.requireConnector(clamp.instanceId, clamp.connectorName);
    for (wrap in path.wraps) assembly.requireConnector(wrap.instanceId, wrap.connectorName);
    for (existing in assembly.flat().beltPaths) {
      if (existing.belt
        == path.belt) {
        throw 'Duplicate belt path "${path.belt}"';
      }
    }
    assembly.drives.beltPaths.push(DriveSystem.copyBeltPath(path, same));
    assembly.changed();
  }

  public static function addMotorRecord(assembly:MachineAssembly, record:MotorRecord):Void {
    for (joint in assembly.mechanical.joints) {
      if (joint.id == record.joint
        && joint.passive == true) {
        throw 'Passive assembly joint "${record.joint}" cannot have a motor';
      }
    }
    DriveSystem.checkMotor(assembly.flat(), record);
    assembly.drives.motors.push(DriveSystem.copyMotor(record, same));
    assembly.changed();
  }

  /** Resolve one motor binding from the current parts and power connections. */
  public static function actuatorFor(assembly:MachineAssembly,
      id:String):materia.assembly.AssemblyDefinition.AssemblyActuator {
    final flat = assembly.flat();
    for (record in flat.motors) {
      if (record.actuator == id) return DriveSystem.resolveMotor(flat, record, true);
    }
    throw 'Missing assembly actuator "$id"';
  }

  public static function addEncoderRecord(assembly:MachineAssembly, record:EncoderRecord):Void {
    DriveSystem.checkEncoder(assembly.flat(), record);
    if (record.actuator != null) {
      final encoders = assembly.drives.encoders;
      for (i in 0...encoders.length) {
        final previous = encoders[i];
        if (previous.actuator == record.actuator) {
          encoders[i] = {
            encoder: previous.encoder,
            joint: previous.joint,
            part: previous.part,
            actuator: null
          };
        }
      }
    }
    assembly.drives.encoders.push(DriveSystem.copyEncoder(record, same));
    assembly.changed();
  }

  /** Bind the installed brake to a direct servo's motor joint. Ratings are rebuilt from the part. */
  public static function bindMotorBrake(assembly:MachineAssembly,
      actuator:String,
      part:String,
      releaseChannel:String,
      releasedSensor:String,
      releaseTimeoutMs:Int,
      feedbackMaxAgeMs:Int):Void {
    final spec = assembly.requireMember(part).motorBrakeSpec();
    if (spec == null) throw 'Brake "$part" has no typed physical specification';
    if (releaseChannel == null || releaseChannel == ""
      || releasedSensor == null || releasedSensor == "" || releaseTimeoutMs <= spec.releaseDelaySeconds() * 1000
      || feedbackMaxAgeMs <= 0) {
      throw "Brake needs distinct output/contact names and valid timing policy";
    }
    for (record in assembly.drives.motors) {
      final existing = record.brake;
      if (existing != null
        && (existing.part == part || existing.releaseChannel == releaseChannel || existing.releasedSensor
        == releasedSensor)) {
        throw "Brake part, release output or contact already belongs to a motor";
      }
    }
    for (i in 0...assembly.drives.motors.length) {
      final record = assembly.drives.motors[i];
      if (record.actuator == actuator) {
        if (record.brake != null) throw 'Motor "$actuator" already has a brake';
        assembly.drives.motors[i] = {
          actuator: record.actuator,
          joint: record.joint,
          motor: record.motor,
          driver: record.driver,
          margin: record.margin,
          gearbox: record.gearbox,
          processVelocity: record.processVelocity,
          brake: {
            part: part,
            releaseChannel: releaseChannel,
            releasedSensor: releasedSensor,
            releaseTimeoutMs: releaseTimeoutMs,
            feedbackMaxAgeMs: feedbackMaxAgeMs
          },
          servoBandwidthHz: record.servoBandwidthHz,
          servoDampingRatio: record.servoDampingRatio
        };
        assembly.changed();
        return;
      }
    }
    throw 'Brake "$part" names unknown motor "$actuator"';
  }

  /** Bind a cylinder to an existing prismatic guide joint; pressure and direction are rebuilt from parts. */
  public static function addCylinder(assembly:MachineAssembly,
      id:String,
      joint:String,
      cylinderMember:String,
      valveMember:String,
      ?phases:CylinderPhaseSpeeds):Void {
    assembly.requireOperationId(id);
    final record:CylinderRecord = {
      actuator: id,
      joint: joint,
      cylinder: cylinderMember,
      valve: valveMember,
      phases: phases == null ? null : {
        approach: phases.approach,
        working: phases.working,
        returning: phases.returning,
        changePoint: phases.changePoint
      }
    };
    for (edge in assembly.mechanical.joints) {
      if (edge.id == joint
        && edge.passive == true) {
        throw 'Passive assembly joint "$joint" cannot have a cylinder';
      }
    }
    DriveSystem.checkCylinder(assembly.flat(), record, phases);
    assembly.drives.cylinders.push(DriveSystem.copyCylinder(record, same));
    assembly.changed();
  }

  /**
    Carry part of joint `joint`'s load with counterbalance cylinder `cylinderMember`: a constant force along the joint,
    the part's area times the air pressure its service wiring brings, that no controller commands.
   **/
  public static function addCounterbalance(assembly:MachineAssembly,
      id:String,
      joint:String,
      cylinderMember:String):Void {
    assembly.requireOperationId(id);
    final record:CounterbalanceRecord = {id: id, joint: joint, cylinder: cylinderMember};
    DriveSystem.checkCounterbalance(assembly.flat(), record);
    assembly.drives.counterbalances.push(DriveSystem.copyCounterbalance(record, same));
    assembly.changed();
  }

  public static function addCylinderRecord(assembly:MachineAssembly, record:CylinderRecord):Void {
    final cylinder = assembly.requireMember(record.cylinder).cylinderSpec();
    if (cylinder == null) throw "Cylinder binding lost its typed cylinder part";
    final saved = record.phases;
    final phases = saved == null ? null : CylinderPhaseSpeeds(cylinder.strokeMm(),
      saved.approach,
      saved.working,
      saved.returning,
      saved.changePoint);
    addCylinder(assembly, record.actuator, record.joint, record.cylinder, record.valve, phases);
  }
}
