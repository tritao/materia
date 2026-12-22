package machinekit.assembly;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.MachineAssemblyDescription.TransmissionRecord;
import machinekit.transmission.BeltPoseContext;
import machinekit.transmission.TransmissionDesignError;
import machinekit.transmission.TransmissionRelation;
import machinekit.transmission.TransmissionResolver;
import machinekit.transmission.ValueBasis;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinition.QuantityAssumption;

/** Transmission resolution, belt elasticity, and coupling writeback for `DriveSystem`. */
@:allow(machinekit.assembly.DriveSystem)
class DriveTransmission {
  /**
	 * Write every transmission's coupling from its parts into `flat.definition`, and the elastic
	 * networks of shared belts. Findings go to `flat.diagnostics`; an unresolved transmission keeps
	 * its stated coupling.
	 */
  public static function derive(flat:FlatAssembly):Void {
    if (flat.derived) return;
    flat.derived = true;
    var mechanical = flat.definition;
    var context:Null<BeltPoseContext> = flat.beltPaths.length == 0 ? null : new BeltPoseContext(mechanical);
    for (transmission in flat.transmissions) apply(flat, transmission, context);
    mechanical.elasticNetworks = null;
    for (path in flat.beltPaths) {
      var reduction = false;
      for (record in flat.transmissions) switch record.source {
        case BeltReduction(belt, _, _) if (belt == path.belt):
          reduction = true;
        case _:
      }
      if (!reduction) continue;
      try {
        // Only the motors that turn one of this belt's pulleys load it.
        var beltContext:BeltPoseContext = cast context;
        var beltActuators:Array<AssemblyActuator> = [];
        for (record in flat.motors) {
          var drives = false;
          for (wrap in path.wraps) if (machinekit.transmission.BeltElasticity.rotaryJoint(beltContext.definition,
            wrap.instanceId) == record.joint) drives = true;
          if (drives) {
            var driver = DriveMotors.motorDriver(flat, record);
            if (DriveMotors.driverVoltage(flat, record.driver, driver, false) != null)
              beltActuators.push(DriveMotors.resolveMotor(flat,
                record,
                false));
          }
        }
        var belt:machinekit.transmission.TimingBelt = cast flat.member(path.belt);
        var network = machinekit.transmission.BeltElasticity.build(belt,
          path,
          flat.transmissions,
          mechanical,
          flat.member,
          beltActuators,
          context);
        if (mechanical.elasticNetworks == null) mechanical.elasticNetworks = [];
        mechanical.elasticNetworks.push(network);
      } catch (error:TransmissionDesignError) {
        flat.diagnostics.error("transmission.parts", path.belt, error.message);
      } catch (error:Exception) {
        flat.diagnostics.error("transmission.parts", path.belt, '$error');
      }
    }
    if (flat.switches.length > 0) {
      var switches = [];
      mechanical.switches = switches;
      var state = new AssemblyState(mechanical);
      for (record in flat.switches) {
        var contact = DriveFeedback.copySwitch(record, id -> id);
        try {
          DriveFeedback.resolveSwitch(flat, contact, state);
          switches.push(contact);
        } catch (error:Exception) flat.diagnostics.error("assembly.switch-geometry", contact.id, '$error');
      }
    }
  }

  /** Resolve `transmission` and write its coupling; false when the coupling does not exist. */
  public static function apply(flat:FlatAssembly, transmission:TransmissionRecord, ?context:BeltPoseContext):Bool {
    var coupling = findCoupling(flat.definition, transmission.coupling);
    if (coupling == null) return false;
    // Missing members are malformed data, even when another member has the wrong kind.
    TransmissionResolver.mapSource(transmission.source, id -> {
      flat.member(id);
      return id;
    });
    try {
      var relation = resolve(flat, transmission, null, true, null, context);
      write(flat.definition.couplings, flat.definition.joints, transmission, relation);
    } catch (error:TransmissionDesignError) {
      flat.diagnostics.error("transmission.parts",
        transmission.coupling,
        'Transmission "${transmission.coupling}" is unresolved: ${error.message}');
    }
    return true;
  }

  public static function resolve(flat:FlatAssembly,
      record:TransmissionRecord,
      ?leader:String,
      strict:Bool = true,
      ?follower:String,
      ?context:BeltPoseContext):TransmissionRelation {
    var mechanical = flat.definition;
    var relation = TransmissionResolver.resolve(record, flat.member);
    switch record.source {
      case RackAndPinion(pinionId, rackId):
        if (record.rackReducer != null || record.rackPreload != null) {
          if (rackId == null || !(flat.member(pinionId) is machinekit.transmission.HelicalPinion)
            || (!(flat.member(rackId) is machinekit.transmission.HelicalRack)
            && !(flat.member(rackId) is machinekit.transmission.GearRackRun)
            && !(flat.member(rackId) is machinekit.transmission.GearRack)))
            throw new TransmissionDesignError("Series rack allowances need matching helical parts");
          var reducer:Null<machinekit.motion.PlanetaryReducer> = null;
          var preload:Null<machinekit.transmission.PreloadedPinionMount> = null;
          if (record.rackReducer != null) {
            var part = flat.member(record.rackReducer);
            if (!(part is machinekit.motion.PlanetaryReducer))
              throw new TransmissionDesignError("Rack reducer has no torsional allowance");
            reducer = cast part;
          }
          if (record.rackPreload != null) {
            var part = flat.member(record.rackPreload);
            if (!(part is machinekit.transmission.PreloadedPinionMount))
              throw new TransmissionDesignError("Rack preload has no spring allowance");
            preload = cast part;
          }
          var compliance = machinekit.sizing.RackDriveSizing.compliance(cast flat.member(pinionId),
            machinekit.transmission.RackGeometry.nominalHelical(flat.member(rackId)),
            reducer,
            preload);
          if (record.stiffness == null) {
            relation.stiffness = compliance.stiffnessNPerM / 1000;
            relation.setBasis("stiffness",
              ValueBasis.Assumed,
              "unverified rack mesh, reducer torsion and preload hinge stiffness");
          }
          if (record.backlash == null) {
            relation.backlash = compliance.backlashM * 1000;
            relation.setBasis("backlash", ValueBasis.Assumed, "unverified rack and reducer backlash");
          }
        }
      case LeadScrew(screwId, nutId):
        var screw:machinekit.motion.LeadScrew = cast flat.member(screwId);
        // During addTransmission the screw's rotary mate may not exist yet. The complete
        // assembly derivation resolves the physical bearing/nut path after all mates are present.
        if (strict && record.stiffness == null
          && screw.thread.family == machinekit.motion.LeadScrewThread.LeadScrewThreadFamily.Ball) {
          if (leader == null) {
            var coupling = findCoupling(mechanical, record.coupling);
            if (coupling != null) leader = coupling.source;
          }
          if (leader == null) throw new TransmissionDesignError("Ball screw law needs its carriage joint");
          relation.stiffnessLaw = machinekit.transmission.ScrewStretch.law(flat, screwId, nutId, leader, context);
        }
      case TimingBelt(beltId, pulley):
        if (leader == null) {
          var coupling = findCoupling(mechanical, record.coupling);
          if (coupling != null) leader = coupling.source;
        }
        var paths = [for (path in flat.beltPaths) if (path.belt == beltId) path];
        if (paths.length != 1 || leader == null) {
          if (strict)
            throw new TransmissionDesignError('Belt "$beltId" needs its clamp and wrap attachments; add a belt path');
        } else {
          var belt:machinekit.transmission.TimingBelt = cast flat.member(beltId);
          if (record.stiffness == null) relation.stiffnessLaw = machinekit.transmission.BeltStretch.law(belt,
            paths[0],
            leader,
            pulley,
            mechanical,
            context);
          beltDamping(relation, belt, record);
        }
      case BeltReduction(beltId, driver, driven):
        var coupling = findCoupling(mechanical, record.coupling);
        if (coupling != null) {
          leader = coupling.source;
          follower = coupling.target;
        }
        var paths = [for (path in flat.beltPaths) if (path.belt == beltId) path];
        if (paths.length != 1 || leader == null || follower == null) {
          if (strict) throw new TransmissionDesignError('Belt "$beltId" needs its wrap attachments; add a belt path');
        } else {
          var belt:machinekit.transmission.TimingBelt = cast flat.member(beltId);
          for (pulleyId in [driver, driven]) {
            var part:machinekit.transmission.TimingPulley = cast flat.member(pulleyId);
            var index = machinekit.transmission.BeltStretch.wrapIndex(paths[0], pulleyId);
            if (Math.abs(belt.wraps()[index].radius - part.pitchDiameter / 2)
              > 1e-5) throw new TransmissionDesignError('Pulley "$pulleyId" tooth count does not match its belt wrap');
          }
          var derived = machinekit.transmission.BeltStretch.reduction(belt,
            paths[0],
            leader,
            follower,
            driver,
            driven,
            mechanical,
            relation,
            context);
          if (record.stiffness == null) relation.stiffness = derived;
          beltDamping(relation, belt, record);
        }
      case _:
    }
    if (record.calibration != null) {
      var measured = record.calibration;
      materia.assembly.BeltCalibration.BeltCalibrations.validate(measured);
      if (record.stiffness != null || record.dampingRatio
        != null)
        throw new TransmissionDesignError("Measured belt calibration conflicts with explicit transmission overrides");
      var beltId = switch record.source {
        case TimingBelt(id, _):
          id;
        case _:
          throw new TransmissionDesignError("Resonance calibration requires a carriage timing belt");
      };
      var belt:machinekit.transmission.TimingBelt = cast flat.member(beltId);
      var factor = measured.rigidityPerWidth / belt.cordRigidityPerWidth();
      if (!(factor > 0)
        || !Math.isFinite(factor)) throw new TransmissionDesignError("Invalid measured rigidity correction");
      if (relation.stiffnessLaw == null) throw new TransmissionDesignError("Measured belt needs its physical span law");
      relation.stiffnessLaw = new materia.assembly.PositionStiffness(relation.stiffnessLaw).scaled(1.0 / factor,
        _ -> 1.0,
        _ -> 0.0).springs;
      relation.dampingRatio = measured.dampingRatio;
      relation.calibration = materia.assembly.BeltCalibration.BeltCalibrations.copy(measured, id -> id);
      relation.setBasis("stiffness", ValueBasis.Measured);
      relation.setBasis("dampingRatio", ValueBasis.Measured);
    }
    if (relation.stiffnessLaw != null) relation.stiffness = new materia.assembly
      .PositionStiffness(relation.stiffnessLaw).range(id -> {
        for (joint in mechanical.joints) if (joint.id == id) {
          var lower = joint.limits.lower, upper = joint.limits.upper;
          if (lower == null
            || upper == null) throw new TransmissionDesignError("Position stiffness needs bounded joint travel");
          var overtravel = joint.limits.overtravel == null ? 0.0 : joint.limits.overtravel;
          return {lower: lower - overtravel, upper: upper + overtravel};
        }
        throw new TransmissionDesignError('Missing stiffness coordinate "$id"');
      }).minimum;
    return relation;
  }

  /** A belt's damping is the belt part's, unless the transmission states its own. */
  static function beltDamping(relation:TransmissionRelation,
      belt:machinekit.transmission.TimingBelt,
      record:TransmissionRecord):Void {
    if (record.dampingRatio != null) {
      relation.dampingRatio = record.dampingRatio;
      relation.setBasis("dampingRatio", ValueBasis.Stated);
    } else if (belt.statedDampingRatio > 0) {
      relation.dampingRatio = belt.statedDampingRatio;
      relation.setBasis("dampingRatio", ValueBasis.Stated);
    }
  }

  /** Write a resolved relation into the coupling and its follower joint's speed limit. */
  public static function write(couplings:Null<Array<AssemblyJointCoupling>>,
      joints:Array<KinematicJoint>,
      transmission:TransmissionRecord,
      relation:TransmissionRelation):Bool {
    var coupling:Null<AssemblyJointCoupling> = null;
    if (couplings != null) for (entry in couplings) if (entry.id == transmission.coupling) coupling = entry;
    if (coupling == null) return false;
    coupling.ratio = relation.ratio;
    coupling.offset = -relation.ratio * transmission.leaderZero;
    coupling.efficiency = relation.efficiency;
    coupling.stiffness = relation.stiffness;
    coupling.stiffnessLaw = relation.stiffnessLaw;
    coupling.calibration = relation.calibration;
    coupling.dampingRatio = relation.dampingRatio;
    coupling.backlash = relation.backlash;
    coupling.drag = relation.drag;
    var fields = relation.assumptions();
    coupling.assumptions = [for (value in fields) if (value.quantity != "speed limit") value];
    var assumed = [for (value in fields) if (value.quantity != "speed limit") value.label];
    coupling.assumed = assumed.length == 0 ? null : assumed;
    for (joint in joints) if (joint.id == coupling.target) {
      var hadScrewCap = false;
      if (joint.limits.assumptions != null) for (value in joint.limits.assumptions) if (value.quantity == "speed limit"
        && value.label == "screw critical-speed margin") hadScrewCap = true;
      if (relation.followerSpeedCap != null) {
        joint.limits.velocity = relation.followerSpeedCap;
        joint.limits.assumptions = [for (value in fields) if (value.quantity == "speed limit") value];
      } else if (hadScrewCap) {
        joint.limits.velocity = null;
        var remaining:Array<QuantityAssumption> = [];
        if (joint.limits.assumptions != null) for (value in joint.limits.assumptions) if (!(value.quantity
          == "speed limit" && value.label == "screw critical-speed margin")) remaining.push(value);
        joint.limits.assumptions = remaining;
      }
    }
    return true;
  }

  static function findCoupling(mechanical:AssemblyDefinition, id:String):Null<AssemblyJointCoupling> {
    if (mechanical.couplings != null) for (coupling in mechanical.couplings) if (coupling.id == id) return coupling;
    return null;
  }
}
