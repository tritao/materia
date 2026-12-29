package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinition.QuantityAssumption;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.motion.transmission.BeltElasticity.BeltCouplingEntry;
import materia.machine.motion.transmission.BeltElasticity.BeltCouplingRole;
import materia.machine.motion.transmission.BeltPoseContext;
import materia.machine.motion.transmission.TransmissionDesignError;
import materia.machine.motion.transmission.TransmissionRelation;
import materia.material.ValueBasis;

/** Transmission resolution, belt elasticity, and coupling writeback for `DriveSystem`. */
class DriveTransmission {
  /**
   * Write every transmission's coupling from its parts into `flat.definition`, and the elastic
   * networks of shared belts. Findings go to `flat.diagnostics`; an unresolved transmission keeps
   * its stated coupling.
   */
  public static function derive(flat:FlatAssembly):Void {
    if (flat.derived) return;
    flat.derived = true;
    final mechanical = flat.definition;
    final context:Null<BeltPoseContext> = flat.beltPaths.length == 0 ? null : BeltPoseContext(mechanical);
    for (transmission in flat.transmissions) apply(flat, transmission, context);
    var elasticNetworks:Null<Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>> = null;
    for (path in flat.beltPaths) {
      var reduction = false;
      for (record in flat.transmissions) {
        switch record.source {
          case BeltReduction(belt, _, _) if (belt == path.belt):
            reduction = true;
          case _:
        }
      }
      if (!reduction) continue;
      try {
        // Only the motors that turn one of this belt's pulleys load it.
        final beltContext = context;
        if (beltContext == null) throw TransmissionDesignError("Belt drive requires pose context");
        final beltActuators:Array<AssemblyActuator> = [];
        for (record in flat.motors) {
          var drives = false;
          for (wrap in path.wraps) {
            if (materia.machine.motion.transmission.BeltElasticity.rotaryJoint(beltContext.definition,
              wrap.instanceId) == record.joint) {
              drives = true;
            }
          }
          if (drives) {
            final driver = DriveMotors.motorDriver(flat, record);
            if (DriveMotors.driverVoltage(flat, record.driver, driver, false) != null) {
              beltActuators.push(DriveMotors.resolveMotor(flat,
                record,
                false));
            }
          }
        }
        final belt = flat.member(path.belt) as? materia.machine.motion.transmission.TimingBelt
          ?? throw TransmissionDesignError('Expected TimingBelt for "${path.belt}"');
        final beltEntries:Array<BeltCouplingEntry> = [];
        for (record in flat.transmissions) {
          switch record.source {
            case BeltReduction(id, driver, driven) if (id == path.belt):
              beltEntries.push({
                coupling: record.coupling,
                role: Reduction(driver, driven),
                stiffness: record.stiffness,
                backlash: record.backlash
              });
            case BeltIdler(id, pulley) if (id == path.belt):
              beltEntries.push({
                coupling: record.coupling,
                role: Idler(pulley),
                stiffness: record.stiffness,
                backlash: record.backlash
              });
            case TimingBelt(id, _) if (id == path.belt):
              beltEntries.push({
                coupling: record.coupling,
                role: Carriage,
                stiffness: record.stiffness,
                backlash: record.backlash
              });
            case _:
          }
        }
        final network = materia.machine.motion.transmission.BeltElasticity.build(belt,
          path,
          beltEntries,
          mechanical,
          flat.member,
          beltActuators,
          context);
        if (elasticNetworks == null) elasticNetworks = [];
        elasticNetworks.push(network);
      } catch (error:TransmissionDesignError) {
        flat.diagnostics.error("transmission.parts", path.belt, error.message);
      } catch (error:Exception) {
        flat.diagnostics.error("transmission.parts", path.belt, '$error');
      }
    }
    var switches = mechanical.switches;
    if (flat.switches.length > 0) {
      final resolvedSwitches = [];
      switches = resolvedSwitches;
      final state = AssemblyState(mechanical);
      for (record in flat.switches) {
        final contact = DriveFeedback.copySwitch(record, id -> id);
        try {
          resolvedSwitches.push(DriveFeedback.resolveSwitch(flat, contact, state));
        } catch (error:Exception) flat.diagnostics.error("assembly.switch-geometry", contact.id, '$error');
      }
    }
    flat.definition = {
      schemaVersion: mechanical.schemaVersion,
      id: mechanical.id,
      lengthUnit: mechanical.lengthUnit,
      definitions: mechanical.definitions,
      occurrences: mechanical.occurrences,
      joints: mechanical.joints,
      couplings: mechanical.couplings,
      assemblies: mechanical.assemblies,
      exposedConnectors: mechanical.exposedConnectors,
      mates: mechanical.mates,
      actuators: mechanical.actuators,
      encoders: mechanical.encoders,
      elasticNetworks: elasticNetworks,
      sensors: mechanical.sensors,
      switches: switches
    };
  }

  /** Resolve `transmission` and write its coupling; false when the coupling does not exist. */
  public static function apply(flat:FlatAssembly, transmission:TransmissionRecord, ?context:BeltPoseContext):Bool {
    final coupling = findCoupling(flat.definition, transmission.coupling);
    if (coupling == null) return false;
    // Missing members are malformed data, even when another member has the wrong kind.
    TransmissionResolver.mapSource(transmission.source, id -> {
      flat.member(id);
      return id;
    });
    try {
      final relation = resolve(flat, transmission, null, true, null, context);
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
    final mechanical = flat.definition;
    final relation = TransmissionResolver.resolve(record, flat.member);
    switch record.source {
      case RackAndPinion(pinionId, rackId):
        if (record.rackReducer != null || record.rackPreload != null) {
          if (rackId == null || !(flat.member(pinionId) is materia.machine.motion.transmission.HelicalPinion)
            || (!(flat.member(rackId) is materia.machine.motion.transmission.HelicalRack)
            && !(flat.member(rackId) is materia.machine.motion.transmission.GearRackRun)
            && !(flat.member(rackId) is materia.machine.motion.transmission.GearRack))) {
            throw TransmissionDesignError("Series rack allowances need matching helical parts");
          }
          var reducer:Null<materia.machine.motion.PlanetaryReducer> = null;
          var preload:Null<materia.machine.motion.transmission.PreloadedPinionMount> = null;
          if (record.rackReducer != null) {
            final part = flat.member(record.rackReducer);
            if (!(part is materia.machine.motion.PlanetaryReducer))
              throw TransmissionDesignError("Rack reducer has no torsional allowance");
            reducer = part;
          }
          if (record.rackPreload != null) {
            final part = flat.member(record.rackPreload);
            if (!(part is materia.machine.motion.transmission.PreloadedPinionMount))
              throw TransmissionDesignError("Rack preload has no spring allowance");
            preload = part;
          }
          final pinion = flat.member(pinionId) as? materia.machine.motion.transmission.HelicalPinion
            ?? throw TransmissionDesignError('Expected HelicalPinion for "$pinionId"');
          final compliance = materia.machine.motion.RackDriveSizing.compliance(pinion,
            materia.machine.motion.transmission.RackGeometry.nominalHelical(flat.member(rackId)),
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
        final screw = flat.member(screwId) as? materia.machine.motion.LeadScrew
          ?? throw TransmissionDesignError('Expected LeadScrew for "$screwId"');
        // During addTransmission the screw's rotary mate may not exist yet. The complete
        // assembly derivation resolves the physical bearing/nut path after all mates are present.
        if (strict && record.stiffness == null
          && screw.thread.family == materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball) {
          if (leader == null) {
            final coupling = findCoupling(mechanical, record.coupling);
            if (coupling != null) leader = coupling.source;
          }
          if (leader == null) throw TransmissionDesignError("Ball screw law needs its carriage joint");
          relation.stiffnessLaw = ScrewStretch.law(flat, screwId, nutId, leader, context);
        }
      case TimingBelt(beltId, pulley):
        if (leader == null) {
          final coupling = findCoupling(mechanical, record.coupling);
          if (coupling != null) leader = coupling.source;
        }
        final paths = [for (path in flat.beltPaths) if (path.belt == beltId) path];
        if (paths.length != 1 || leader == null) {
          if (strict)
            throw TransmissionDesignError('Belt "$beltId" needs its clamp and wrap attachments; add a belt path');
        } else {
          final belt = flat.member(beltId) as? materia.machine.motion.transmission.TimingBelt
            ?? throw TransmissionDesignError('Expected TimingBelt for "$beltId"');
          if (record.stiffness == null) {
            relation.stiffnessLaw = materia.machine.motion.transmission.BeltStretch.law(belt,
              paths[0],
              leader,
              pulley,
              mechanical,
              context);
          }
          beltDamping(relation, belt, record);
        }
      case BeltReduction(beltId, driver, driven):
        final coupling = findCoupling(mechanical, record.coupling);
        if (coupling != null) {
          leader = coupling.source;
          follower = coupling.target;
        }
        final paths = [for (path in flat.beltPaths) if (path.belt == beltId) path];
        if (paths.length != 1 || leader == null || follower == null) {
          if (strict) throw TransmissionDesignError('Belt "$beltId" needs its wrap attachments; add a belt path');
        } else {
          final belt = flat.member(beltId) as? materia.machine.motion.transmission.TimingBelt
            ?? throw TransmissionDesignError('Expected TimingBelt for "$beltId"');
          for (pulleyId in [driver, driven]) {
            final part = flat.member(pulleyId) as? materia.machine.motion.transmission.TimingPulley
              ?? throw TransmissionDesignError('Expected TimingPulley for "$pulleyId"');
            final index = materia.machine.motion.transmission.BeltStretch.wrapIndex(paths[0], pulleyId);
            if (Math.abs(belt.wraps()[index].radius - part.pitchDiameter / 2)
              > 1e-5) {
              throw TransmissionDesignError('Pulley "$pulleyId" tooth count does not match its belt wrap');
            }
          }
          final derived = materia.machine.motion.transmission.BeltStretch.reduction(belt,
            paths[0],
            {leader: leader, follower: follower, driver: driver, driven: driven},
            mechanical,
            relation,
            context);
          if (record.stiffness == null) relation.stiffness = derived;
          beltDamping(relation, belt, record);
        }
      case _:
    }
    if (record.calibration != null) {
      final measured = record.calibration;
      materia.assembly.BeltCalibration.BeltCalibrations.validate(measured);
      if (record.stiffness != null || record.dampingRatio
        != null) {
        throw TransmissionDesignError("Measured belt calibration conflicts with explicit transmission overrides");
      }
      final beltId = switch record.source {
        case TimingBelt(id, _):
          id;
        case _:
          throw TransmissionDesignError("Resonance calibration requires a carriage timing belt");
      };
      final belt = flat.member(beltId) as? materia.machine.motion.transmission.TimingBelt
        ?? throw TransmissionDesignError('Expected TimingBelt for "$beltId"');
      final factor = measured.rigidityPerWidth / belt.cordRigidityPerWidth();
      if (!(factor > 0)
        || !Math.isFinite(factor)) {
        throw TransmissionDesignError("Invalid measured rigidity correction");
      }
      if (relation.stiffnessLaw == null) throw TransmissionDesignError("Measured belt needs its physical span law");
      relation.stiffnessLaw = materia.assembly.PositionStiffness(relation.stiffnessLaw).scaled(1.0 / factor,
        _ -> 1.0,
        _ -> 0.0).springs;
      relation.dampingRatio = measured.dampingRatio;
      relation.calibration = materia.assembly.BeltCalibration.BeltCalibrations.copy(measured, id -> id);
      relation.setBasis("stiffness", ValueBasis.Measured);
      relation.setBasis("dampingRatio", ValueBasis.Measured);
    }
    if (relation.stiffnessLaw != null) {
      relation.stiffness = materia.assembly.PositionStiffness(relation.stiffnessLaw).range(id -> {
        for (joint in mechanical.joints) {
          if (joint.id == id) {
            final lower = joint.limits.lower, upper = joint.limits.upper;
            if (lower == null
              || upper == null) {
              throw TransmissionDesignError("Position stiffness needs bounded joint travel");
            }
            final overtravel = joint.limits.overtravel ?? 0.0;
            return {lower: lower - overtravel, upper: upper + overtravel};
          }
        }
        throw TransmissionDesignError('Missing stiffness coordinate "$id"');
      }).minimum;
    }
    return relation;
  }

  /** A belt's damping is the belt part's, unless the transmission states its own. */
  static function beltDamping(relation:TransmissionRelation,
      belt:materia.machine.motion.transmission.TimingBelt,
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
    var couplingIndex = -1;
    if (couplings != null) {
      for (i in 0...couplings.length) {
        if (couplings[i].id == transmission.coupling) {
          couplingIndex = i;
          break;
        }
      }
    }
    if (couplings == null || couplingIndex < 0) return false;
    final existing = couplings[couplingIndex];
    final fields = relation.assumptions();
    final assumed = [for (value in fields) if (value.quantity != "speed limit") value.label];
    final coupling:AssemblyJointCoupling = {
      id: existing.id,
      source: existing.source,
      target: existing.target,
      ratio: relation.ratio,
      offset: -relation.ratio * transmission.leaderZero,
      efficiency: relation.efficiency,
      stiffness: relation.stiffness,
      stiffnessLaw: relation.stiffnessLaw,
      calibration: relation.calibration,
      dampingRatio: relation.dampingRatio,
      backlash: relation.backlash,
      drag: relation.drag,
      assumptions: [for (value in fields) if (value.quantity != "speed limit") value],
      assumed: assumed.length == 0 ? null : assumed
    };
    couplings[couplingIndex] = coupling;
    for (i in 0...joints.length) {
      final joint = joints[i];
      if (joint.id == coupling.target) {
        var hadScrewCap = false;
        if (joint.limits.assumptions != null) {
          for (value in joint.limits.assumptions) {
            if (value.quantity
              == "speed limit"
              && value.label == "screw critical-speed margin") {
              hadScrewCap = true;
            }
          }
        }
        var nextVelocity = joint.limits.velocity;
        var nextAssumptions = joint.limits.assumptions;
        var changed = false;
        if (relation.followerSpeedCap != null) {
          nextVelocity = relation.followerSpeedCap;
          nextAssumptions = [for (value in fields) if (value.quantity == "speed limit") value];
          changed = true;
        } else if (hadScrewCap) {
          nextVelocity = null;
          final remaining:Array<QuantityAssumption> = [];
          if (joint.limits.assumptions != null) {
            for (value in joint.limits.assumptions) {
              if (!(value.quantity
                == "speed limit" && value.label == "screw critical-speed margin")) {
                remaining.push(value);
              }
            }
          }
          nextAssumptions = remaining;
          changed = true;
        }
        if (changed) {
          final limits = joint.limits;
          joints[i] = {
            id: joint.id,
            type: joint.type,
            role: joint.role,
            parent: joint.parent,
            parentConnector: joint.parentConnector,
            child: joint.child,
            childConnector: joint.childConnector,
            axis: joint.axis,
            limits: {
              lower: limits.lower,
              upper: limits.upper,
              velocity: nextVelocity,
              effort: limits.effort,
              overtravel: limits.overtravel,
              acceleration: limits.acceleration,
              jerk: limits.jerk,
              rackingTolerance: limits.rackingTolerance,
              assumptions: nextAssumptions,
              detents: limits.detents,
              rest: limits.rest
            },
            defaultValue: joint.defaultValue,
            closureTolerance: joint.closureTolerance,
            driven: joint.driven,
            includePath: joint.includePath,
            passive: joint.passive,
            stop: joint.stop,
            biasForce: joint.biasForce
          };
        }
      }
    }
    return true;
  }

  static function findCoupling(mechanical:AssemblyDefinition, id:String):Null<AssemblyJointCoupling> {
    if (mechanical.couplings != null) {
      for (coupling in mechanical.couplings) {
        if (coupling.id == id) return coupling;
      }
    }
    return null;
  }
}
