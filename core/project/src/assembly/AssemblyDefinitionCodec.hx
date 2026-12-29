package materia.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionError;
import materia.assembly.AssemblyDefinitionError.AssemblyDefinitionErrors;
import materia.spatial.LengthUnit;
import std.wire.JsonWire;
import std.wire.WireFailure;

/** Versioned transport and validation for reusable assembly definitions and states. */
class AssemblyDefinitionCodec {
  /** Real assemblies include individual fasteners. Keep a finite decode bound
   * without limiting a complete machine to 1,000 occurrences. */
  public static inline final MAX_PARTS = 4096;
  /**
   * Occurrences visited while expanding one assembly, counting subassembly references as well as components. Every
   * valid subassembly holds a component, so this admits `MAX_PARTS` components each nested up to 16 levels deep.
   * It stops branching references during expansion, before the flat part count can be checked.
   */
  public static inline final MAX_EXPANSION = 65536;
  /**
   * Long machine hosts own individual fastener/mate connectors, and a definition shared by many occurrences (every washer
   * of one size) carries the attach/to connectors of all of them, about 0.6 per occurrence on the sheet router. So the
   * bound matches the occurrence bound (`MAX_PARTS`).
   */
  public static inline final MAX_CONNECTORS:Int = 4096;

  public static inline final VERSION:Int = 13;

  public static function validateStop(stop:AssemblyJointStop, joint:String):Void {
    if (stop == null
      || !Math.isFinite(stop.timeConstantSec) || stop.timeConstantSec <= 0 || !Math.isFinite(stop.dampingRatio)
      || stop.dampingRatio <= 0) {
      throw 'Assembly joint "$joint" has an invalid end-stop response';
    }
  }

  static function supportedVersion(version:Int):Bool return version == VERSION;

  public static function encode(definition:AssemblyDefinition):String {
    validate(definition);
    return JsonWire.encode(definition);
  }

  /** Whether `a` and `b` are the same definition: both are valid and save to the same text. */
  public static function same(a:AssemblyDefinition, b:AssemblyDefinition):Bool return encode(a) == encode(b);

  public static function tryDecode(text:String):Result<AssemblyDefinition, AssemblyDefinitionError> {
    final result:AssemblyDefinition = switch JsonWire.decode<AssemblyDefinition>(text) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryValidate(result);
  }

  public static function decode(text:String):AssemblyDefinition return switch tryDecode(text) {
    case Ok(value): value;
    case Err(CorruptWire(error)): throw WireFailure(error);
    case Err(error): throw AssemblyDefinitionErrors.format(error);
  };

  public static function encodeState(definition:AssemblyDefinition, state:AssemblyStateRecord):String {
    validateState(definition, state);
    return JsonWire.encode(state);
  }

  public static function tryDecodeState(definition:AssemblyDefinition,
      text:String):Result<AssemblyStateRecord, AssemblyDefinitionError> {
    final decoded:AssemblyStateRecord = switch JsonWire.decode<AssemblyStateRecord>(text) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryValidateState(definition, decoded);
  }

  public static function decodeState(definition:AssemblyDefinition,
      text:String):AssemblyStateRecord return switch tryDecodeState(definition, text) {
        case Ok(value): value;
        case Err(CorruptWire(error)): throw WireFailure(error);
        case Err(error): throw AssemblyDefinitionErrors.format(error);
      };

  public static function tryValidate(definition:AssemblyDefinition):Result<AssemblyDefinition, AssemblyDefinitionError> {
    if (definition != null && !supportedVersion(definition.schemaVersion))
      return Err(UnsupportedVersion(definition.schemaVersion, VERSION));
    try {
      if (definition != null && definition.assemblies != null && definition.assemblies.length > 0) {
        validateFlat(AssemblyDefinitionFlattener.flattenView(definition));
        return Ok(definition);
      }
      validateFlat(definition);
      return Ok(definition);
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  public static function validate(definition:AssemblyDefinition):Void {
    if (tryValidate(definition) is Err(error)) {
      throw AssemblyDefinitionErrors.format(error);
    }
  }

  static function validateFlat(definition:AssemblyDefinition):Void {
    if (definition == null || definition.schemaVersion != VERSION
      || !validText(definition.id) || definition.definitions == null || definition.definitions.length == 0
      || definition.definitions.length > MAX_PARTS || definition.occurrences == null
      || definition.occurrences.length == 0 || definition.occurrences.length > MAX_PARTS || definition.joints == null
      || definition.joints.length > 4000) {
      throw "Assembly definition has an invalid version, ID, or item count";
    }
    LengthUnit.metresPerUnit(definition.lengthUnit ?? "mm");

    final definitions = Map<String, AssemblyComponentDefinition>();
    for (component in definition.definitions) {
      if (component == null || !validText(component.id)
        || definitions.exists(component.id) || component.connectors == null || component.connectors.length
        > MAX_CONNECTORS) {
        throw component == null ? "Assembly definition has a null component definition"
          : 'Invalid or duplicate component definition "${component.id}" (connectors=${component.connectors?.length ?? -1}, maximum=$MAX_CONNECTORS)';
      }
      final names = Map<String, Bool>();
      for (connector in component.connectors) {
        if (connector == null || !validText(connector.name) || names.exists(connector.name))
          throw 'Component definition "${component.id}" has an invalid or duplicate connector';
        names.set(connector.name, true);
        AssemblyCodec.validateFrame(connector.frame);
        final reference = connector.reference;
        if (reference != null && (reference == "" || reference.byteLength()
          > 4096)) {
          throw 'Connector "${connector.name}" of "${component.id}" has an invalid reference';
        }
      }
      if (component.robotFlangeConnector != null && !names.exists(component.robotFlangeConnector))
        throw 'Robot flange "${component.id}" references a missing face connector';
      if (component.collisionHulls != null) {
        for (hull in component.collisionHulls) {
          if (hull == null || hull.length < 12 || hull.length > 192
            || hull.length % 3 != 0) {
            throw 'Component "${component.id}" has an invalid collision hull';
          }
          for (value in hull) {
            if (!Math.isFinite(value))
              throw 'Component "${component.id}" has a non-finite collision hull';
          }
        }
      }
      definitions.set(component.id, component);
    }

    final occurrences = Map<String, AssemblyComponentOccurrence>();
    for (occurrence in definition.occurrences) {
      if (occurrence == null
        || !validText(occurrence.id) || occurrences.exists(occurrence.id) || occurrence.assembly != null
        || !definitions.exists(occurrence.definition)) {
        throw "Assembly definition has an invalid or duplicate occurrence";
      }
      AssemblyCodec.validateFrame(occurrence.initialPose);
      occurrences.set(occurrence.id, occurrence);
    }
    final exposedNames = Map<String, Bool>();
    if (definition.exposedConnectors != null) {
      for (exposed in definition.exposedConnectors) {
        final member = exposed == null ? null : occurrences.get(exposed.occurrence);
        if (exposed == null
          || !validText(exposed.name) || exposedNames.exists(exposed.name) || member == null
          || !hasConnector(definitions.get(member.definition),
          exposed.connector)) {
          throw "Assembly has an invalid or duplicate exposed connector";
        }
        exposedNames.set(exposed.name, true);
      }
    }

    final joints = Map<String, Bool>();
    final incoming = Map<String, String>();
    final movable = Map<String, KinematicJoint>();
    for (joint in definition.joints) {
      if (joint == null || !validText(joint.id) || joints.exists(joint.id) || !validJointType(joint.type) || (joint.role
        != AssemblyJointRole.Tree && joint.role != AssemblyJointRole.Closure) || joint.parent == joint.child
        || !Math.isFinite(joint.defaultValue) || !validAxis(joint.axis) || (joint.type == AssemblyJointType.Fixed
        && joint.defaultValue != 0) || (joint.closureTolerance != null && (joint.role != AssemblyJointRole.Closure
        || !Math.isFinite(joint.closureTolerance) || joint.closureTolerance < 0)) || (joint.driven == true
        && (joint.role != AssemblyJointRole.Tree || !hasCoordinate(joint.type))) || (joint.passive == true
        && (joint.driven == true || joint.role != AssemblyJointRole.Tree || !hasCoordinate(joint.type)))
        || (closureOnlyType(joint.type) && joint.role != AssemblyJointRole.Closure) || !validLimits(joint.limits,
        joint.defaultValue)) {
        throw "Assembly definition has an invalid joint";
      }
      final stop = joint.stop;
      if (stop != null) {
        if (joint.role != AssemblyJointRole.Tree || !hasCoordinate(joint.type)
          || joint.limits.lower == null || joint.limits.upper == null || joint.limits.lower
          >= joint.limits.upper) {
          throw 'Assembly joint "${joint.id}" needs bounded tree travel for its end stops';
        }
        validateStop(stop, joint.id);
      }
      final bias = joint.biasForce;
      if (bias != null && (!Math.isFinite(bias) || joint.role != AssemblyJointRole.Tree || !hasCoordinate(joint.type)))
        throw 'Assembly joint "${joint.id}" can carry a finite bias force only as a movable tree joint';
      joints.set(joint.id, true);
      if (joint.role == AssemblyJointRole.Tree && hasCoordinate(joint.type)) movable.set(joint.id, joint);
      final parent = occurrences.get(joint.parent);
      final child = occurrences.get(joint.child);
      if (parent == null || child == null || !hasConnector(definitions.get(parent.definition),
        joint.parentConnector) || !hasConnector(definitions.get(child.definition),
        joint.childConnector)) {
        throw 'Assembly joint "${joint.id}" has a missing endpoint';
      }
      if (joint.role == AssemblyJointRole.Tree) {
        if (incoming.exists(joint.child)) throw 'Assembly occurrence "${joint.child}" has multiple tree parents';
        incoming.set(joint.child, joint.parent);
      }
    }
    validateTree(occurrences, incoming);
    final mates = definition.mates ?? [];
    final mateIds = Map<String, Bool>();
    for (mate in mates) {
      final first = mate == null ? null : occurrences.get(mate.first);
      final second = mate == null ? null : occurrences.get(mate.second);
      final value:Null<Float> = mate?.value;
      if (mate == null
        || !validText(mate.id) || mateIds.exists(mate.id) || joints.exists(mate.id) || !validMateKind(mate.kind)
        || first == null || second == null || mate.first == mate.second || !validAxis(mate.axis)
        || !hasConnector(definitions.get(first.definition),
        mate.firstConnector) || !hasConnector(definitions.get(second.definition),
        mate.secondConnector) || (value != null && !Math.isFinite(value))
        || ((mate.kind == AssemblyMateKind.Distance || mate.kind
        == AssemblyMateKind.Angle) && value == null)) {
        throw 'Assembly mate "${mate?.id ?? ""}" is invalid';
      }
      // A distance's direction is undefined where the origins meet; an angle between axes lies in [0, π].
      if (mate.kind == AssemblyMateKind.Distance && value != null
        && !(value > 0)) {
        throw 'Assembly mate "${mate.id}" needs a positive distance (use a coincident mate for zero)';
      }
      if (mate.kind == AssemblyMateKind.Angle && value != null
        && !(value >= 0 && value <= Math.PI)) {
        throw 'Assembly mate "${mate.id}" needs an angle between 0 and π';
      }
      mateIds.set(mate.id, true);
    }
    final couplings = definition.couplings ?? [];
    if (couplings.length > 4000) throw "Assembly has too many coupled joints";
    final targets = Map<String, Bool>();
    final names = Map<String, Bool>();
    final sourcesByTarget = Map<String, Array<String>>();
    for (coupling in couplings) {
      if (coupling == null || !validText(coupling.id)
        || names.exists(coupling.id) || coupling.source == coupling.target || movable.get(coupling.source) == null
        || movable.get(coupling.target) == null || (sourcesByTarget.exists(coupling.target)
        && sourcesByTarget.get(coupling.target).contains(coupling.source)) || !Math.isFinite(coupling.ratio)
        || coupling.ratio == 0 || !Math.isFinite(coupling.offset) || (coupling.efficiency != null
        && !(coupling.efficiency > 0 && coupling.efficiency <= 1)) || (coupling.stiffness != null
        && !(coupling.stiffness > 0 && Math.isFinite(coupling.stiffness))) || (coupling.dampingRatio != null
        && !(coupling.dampingRatio >= 0 && Math.isFinite(coupling.dampingRatio))) || (coupling.backlash != null
        && !(coupling.backlash >= 0 && Math.isFinite(coupling.backlash))) || (coupling.drag != null
        && !(coupling.drag >= 0 && Math.isFinite(coupling.drag)))) {
        throw "Assembly has an invalid coupled joint";
      }
      if (coupling.calibration != null) BeltCalibration.BeltCalibrations.validate(coupling.calibration);
      if (coupling.stiffnessLaw != null) {
        if (coupling.stiffnessLaw.length == 0 || coupling.stiffness == null
          || !(coupling.stiffness > 0.0)) {
          throw "A position stiffness law needs a positive planning stiffness";
        }
        PositionStiffness(coupling.stiffnessLaw).range(id -> {
          final joint = movable.get(id);
          if (joint == null || joint.limits.lower == null
            || joint.limits.upper == null) {
            throw "Position stiffness needs bounded joint coordinates";
          }
          final overtravel = joint.limits.overtravel ?? 0.0;
          return {lower: joint.limits.lower - overtravel, upper: joint.limits.upper + overtravel};
        });
      }
      final targetJoint = movable.get(coupling.target);
      if (targetJoint != null
        && targetJoint.driven
        == true) {
        throw 'Assembly joint "${coupling.target}" is driven by a coupling, so it cannot also be an input';
      }
      names.set(coupling.id, true);
      targets.set(coupling.target, true);
      // A target with several couplings is the sum of their terms (see AssemblyJointCoupling).
      var sources = sourcesByTarget.get(coupling.target);
      if (sources == null) {
        sources = [];
        sourcesByTarget.set(coupling.target, sources);
      }
      sources.push(coupling.source);
    }
    final networkIds = Map<String, Bool>();
    final owned = Map<String, Bool>();
    if (definition.elasticNetworks != null) {
      for (network in definition.elasticNetworks) {
        if (!validText(network.id)
          || networkIds.exists(network.id) || network.spans.length == 0) {
          throw "Assembly has an invalid elastic network";
        }
        networkIds.set(network.id, true);
        for (id in network.couplings) {
          if (!names.exists(id) || owned.exists(id))
            throw "Elastic networks require distinct, existing motion couplings";
          owned.set(id, true);
        }
        final clearanceJoints = Map<String, Bool>();
        if (network.clearances != null) {
          for (clearance in network.clearances) {
            if (!movable.exists(clearance.joint)
              || clearanceJoints.exists(clearance.joint) || !Math.isFinite(clearance.allowance)
              || clearance.allowance < 0) {
              throw "Elastic network has an invalid tooth-clearance coordinate";
            }
            clearanceJoints.set(clearance.joint, true);
          }
        }
        for (span in network.spans) {
          if (!(span.stiffness > 0) || !Math.isFinite(span.stiffness)
            || span.terms.length == 0) {
            throw "Elastic span needs positive finite stiffness and coordinate terms";
          }
          final terms = Map<String, Bool>();
          for (term in span.terms) {
            if (!movable.exists(term.joint) || terms.exists(term.joint) || !Math.isFinite(term.coefficient)
              || term.coefficient == 0) {
              throw "Elastic span has an invalid or duplicate coordinate";
            }
            terms.set(term.joint, true);
          }
        }
      }
    }

    final actuators = definition.actuators ?? [];
    if (actuators.length > 4000) throw "Assembly has too many actuators";
    final actuatorIds = Map<String, Bool>();
    for (actuator in actuators) {
      if (actuator == null || !validText(actuator.id) || actuatorIds.exists(actuator.id)
        || movable.get(actuator.joint) == null || !Math.isFinite(actuator.maxEffort) || actuator.maxEffort < 0
        || !Math.isFinite(actuator.maxRate) || actuator.maxRate < 0 || (actuator.rotorInertia != null
        && !(actuator.rotorInertia >= 0 && Math.isFinite(actuator.rotorInertia))) || (actuator.fullStepsPerRevolution
        != null && !(actuator.fullStepsPerRevolution > 0 && Math.isFinite(actuator.fullStepsPerRevolution)))
        || !validDrive(actuator)) {
        throw 'Assembly has an invalid actuator "${actuator?.id ?? ""}"';
      }
      final boundJoint = movable.get(actuator.joint);
      if (boundJoint != null
        && boundJoint.passive == true) {
        throw 'Actuator "${actuator.id}" cannot drive passive joint "${actuator.joint}"';
      }
      actuatorIds.set(actuator.id, true);
      final cylinder = actuator.cylinder;
      if (cylinder != null) {
        if (cylinder.control is Hydraulic(approachSpeed, workingSpeed, returnSpeed, _)) {
          final joint = movable.get(actuator.joint);
          if (joint == null || joint.type
            != AssemblyJointType.Prismatic) {
            throw 'Hydraulic actuator "${actuator.id}" needs a prismatic joint';
          }
          if (joint.limits.lower == null || joint.limits.upper == null
            || Math.abs(joint.limits.upper - joint.limits.lower - cylinder.stroke)
            > 1e-6) {
            throw 'Hydraulic actuator "${actuator.id}" stroke differs from its guide travel';
          }
          if (actuator.maxRate < Math.max(approachSpeed, Math.max(workingSpeed,
            returnSpeed))) {
            throw 'Hydraulic actuator "${actuator.id}" phase speed exceeds its rate ceiling';
          }
        }
      }
      if (actuator.processVelocity != null) {
        final process = actuator.processVelocity;
        final joint = movable.get(actuator.joint);
        if (actuator.drive != "servo" || actuator.cylinder != null
          || joint == null || joint.type != AssemblyJointType.Continuous || !validText(process.speedChannel)
          || !validText(process.directionChannel) || process.speedChannel == process.directionChannel
          || !(process.radiansPerSpeedUnit > 0) || !Math.isFinite(process.radiansPerSpeedUnit)) {
          throw 'Assembly actuator "${actuator.id}" has an invalid process-velocity binding';
        }
      }
    }
    final sensorIds = Map<String, Bool>();
    final sensors = definition.sensors ?? [];
    if (sensors.length > 4000) throw "Assembly has too many sensors";
    for (sensor in sensors) {
      if (sensor == null || !validText(sensor.id) || sensorIds.exists(sensor.id) || (sensor.kind != "joint_switch"
        && sensor.kind != "at_speed" && sensor.kind != "presence" && sensor.kind != "robot_zone"
        && sensor.kind != "brake_released" && sensor.kind != "pressure_switch")) {
        throw "Assembly has an invalid or duplicate native sensor";
      }
      sensorIds.set(sensor.id, true);
      if (sensor.role != null && !validText(sensor.role))
        throw 'Assembly sensor "${sensor.id}" has an empty interlock role';
      if (sensor.kind != "robot_zone"
        && sensor.zoneBoxes != null) {
        throw 'Assembly sensor "${sensor.id}" has zone boxes but is no robot zone';
      }
      if (sensor.kind == "brake_released") {
        if (sensor.joint == null || movable.get(sensor.joint) == null || sensor.occurrence != null
          || sensor.connector != null || sensor.windowLower != null || sensor.windowUpper != null || sensor.hysteresis
          != null || sensor.range != null) {
          throw 'Brake contact "${sensor.id}" needs only its motor joint';
        }
      } else if (sensor.kind == "pressure_switch") {
        // A pressure switch watches its supply occurrence: on at windowLower Pa, off below it less hysteresis.
        if (sensor.occurrence == null || occurrences.get(sensor.occurrence) == null || sensor.joint != null
          || sensor.connector != null || sensor.windowUpper != null || sensor.range != null
          || sensor.windowLower == null || sensor.hysteresis == null
          || !Math.isFinite(sensor.windowLower + sensor.hysteresis) || !(sensor.windowLower > 0)
          || !(sensor.hysteresis >= 0 && sensor.hysteresis < sensor.windowLower)) {
          throw 'Pressure switch "${sensor.id}" needs its supply, a positive setpoint and a hysteresis below it';
        }
      } else if (sensor.kind == "joint_switch" || sensor.kind == "at_speed") {
        final joint = sensor.joint == null ? null : movable.get(sensor.joint);
        if (joint == null || sensor.occurrence != null || sensor.connector != null || sensor.windowLower == null
          || !Math.isFinite(sensor.windowLower) || sensor.hysteresis == null || !Math.isFinite(sensor.hysteresis)
          || sensor.hysteresis < 0 || (sensor.kind == "joint_switch" && (sensor.windowUpper == null
          || !Math.isFinite(sensor.windowUpper) || sensor.windowLower > sensor.windowUpper))
          || (sensor.kind == "at_speed" && (sensor.windowLower <= 0 || sensor.windowLower >= 1 || sensor.hysteresis >= 1
          || sensor.windowUpper != null))) {
          throw 'Assembly sensor "${sensor.id}" has an invalid joint window';
        }
      } else {
        final member = sensor.occurrence == null ? null : occurrences.get(sensor.occurrence);
        final connectorName = sensor.connector;
        final zone = sensor.kind == "robot_zone";
        if (sensor.joint != null || sensor.windowLower != null || sensor.windowUpper != null
          || sensor.hysteresis != null || member == null || connectorName == null || !validText(connectorName)
          || !hasConnector(definitions.get(member.definition),
          connectorName)) {
          throw 'Assembly sensor "${sensor.id}" has an invalid volume connector';
        }
        if (zone ? sensor.range != null
          || !validZoneBoxes(sensor.zoneBoxes) : sensor.range == null || !(sensor.range > 0)
          || !Math.isFinite(sensor.range)) {
          throw 'Assembly sensor "${sensor.id}" has invalid ${zone ? "zone boxes" : "presence range"}';
        }
      }
    }
    final switches = definition.switches ?? [];
    if (switches.length > 4000) throw "Assembly has too many switches";
    final switchIds = Map<String, Bool>();
    for (contact in switches) {
      if (contact == null) throw "Assembly has a null switch";
      final part = occurrences.get(contact.part);
      final trigger = occurrences.get(contact.trigger);
      final driveJoint = contact.driveJoint;
      if (!validText(contact.id) || switchIds.exists(contact.id) || movable.get(contact.joint) == null
        || (driveJoint != null && (!validText(driveJoint) || movable.get(driveJoint) == null))
        || part == null || trigger == null || part.id == trigger.id || !hasConnector(definitions.get(part.definition),
        contact.connector) || !hasConnector(definitions.get(trigger.definition),
        contact.triggerConnector) || (contact.role != "home"
        && contact.role != "limit") || (contact.side != -1 && contact.side != 1) || !Math.isFinite(contact.trip)
        || !Math.isFinite(contact.hysteresis) || contact.hysteresis < 0 || !Math.isFinite(contact.repeatability)
        || contact.repeatability < 0) {
        throw 'Assembly has an invalid switch "${contact.id}"';
      }
      switchIds.set(contact.id, true);
    }
    final homeDependencies = Map<String, Array<String>>();
    for (contact in switches) {
      final dependencies = contact.homeAfter ?? [];
      if (contact.role != "home" && dependencies.length > 0) throw "Only home switches may declare homing dependencies";
      if (contact.role != "home"
        && contact.limitOnceReferenced == true) {
        throw 'Switch "${contact.id}" is a limit once referenced but not a home';
      }
      if (contact.role != "home") continue;
      final seenDependencies = Map<String, Bool>();
      for (id in dependencies) {
        if (!validText(id) || id == contact.joint || seenDependencies.exists(id)) throw "Invalid home dependency";
        seenDependencies.set(id, true);
      }
      final sorted = dependencies.copy();
      std.Comparison.sort(sorted);
      if (homeDependencies.exists(contact.joint) && homeDependencies.get(contact.joint).join("\n")
        != sorted.join("\n")) {
        throw "Home switches on one coordinate must agree on dependencies";
      }
      homeDependencies.set(contact.joint, sorted);
    }
    final homeVisiting = Map<String, Bool>();
    final homeVisited = Map<String, Bool>();
    function visitHome(id:String):Void {
      if (!homeDependencies.exists(id)) throw 'Home dependency "$id" has no home switch';
      if (homeVisiting.exists(id)) throw "Homing dependencies contain a cycle";
      if (homeVisited.exists(id)) return;
      homeVisiting.set(id, true);
      for (dependency in homeDependencies.get(id)) visitHome(dependency);
      homeVisiting.remove(id);
      homeVisited.set(id, true);
    }
    for (id in homeDependencies.keys()) visitHome(id);
    final brakeIds = Map<String, Bool>();
    final brakeOutputs = Map<String, Bool>();
    final brakeJoints = Map<String, Bool>();
    final brakeContacts = Map<String, Bool>();
    for (actuator in actuators) {
      if (actuator.brake != null) {
        final brake = actuator.brake;
        final joint = movable.get(actuator.joint);
        if (brakeIds.exists(brake.id) || brakeOutputs.exists(brake.releaseChannel)
          || brakeJoints.exists(actuator.joint) || brakeContacts.exists(brake.releasedSensor)
          || joint == null || (joint.type != AssemblyJointType.Continuous && joint.type
          != AssemblyJointType.Revolute)) {
          throw 'Brake "${brake.id}" has duplicate ownership or no turning motor joint';
        }
        brakeIds.set(brake.id, true);
        brakeOutputs.set(brake.releaseChannel, true);
        brakeJoints.set(actuator.joint, true);
        brakeContacts.set(brake.releasedSensor, true);
        var contact = false;
        for (sensor in sensors) {
          if (sensor.id == brake.releasedSensor
            && sensor.kind == "brake_released" && sensor.joint == actuator.joint) {
            contact = true;
          }
        }
        if (!contact) throw 'Brake "${brake.id}" needs its released contact on the motor joint';
        for (other in actuators) {
          final p = other.cylinder;
          final v = other.processVelocity;
          if ((p != null && (p.channelA == brake.releaseChannel
            || p.channelB == brake.releaseChannel)) || (v != null && (v.speedChannel == brake.releaseChannel
            || v.directionChannel == brake.releaseChannel))) {
            throw 'Brake "${brake.id}" shares another device output';
          }
        }
      }
    }
    final encoders = definition.encoders ?? [];
    if (encoders.length > 4000) throw "Assembly has too many encoders";
    final encoderIds = Map<String, Bool>();
    for (encoder in encoders) {
      if (encoder == null || !validText(encoder.id) || encoderIds.exists(encoder.id) || movable.get(encoder.joint)
        == null || (encoder.kind != "incremental" && encoder.kind != "absolute")
        || !(encoder.counts > 0 && Math.isFinite(encoder.counts))) {
        throw 'Assembly has an invalid encoder "${encoder?.id ?? ""}"';
      }
      encoderIds.set(encoder.id, true);
    }
    for (actuator in actuators) {
      if (actuator.encoder != null && !encoderIds.exists(actuator.encoder))
        throw 'Assembly actuator "${actuator.id}" names an unknown encoder "${actuator.encoder}"';
    }
    // No joint may depend on itself through any chain of terms: depth-first search, 1 on the path, 2 done.
    final visiting = Map<String, Int>();
    function visit(joint:String):Void {
      final mark = visiting.get(joint);
      if (mark == 2) return;
      if (mark == 1) throw "Assembly coupled joints contain a cycle";
      visiting.set(joint, 1);
      final sources = sourcesByTarget.get(joint);
      if (sources != null) {
        for (source in sources) visit(source);
      }
      visiting.set(joint, 2);
    }
    for (coupling in couplings) visit(coupling.target);
  }

  public static function tryValidateState(definition:AssemblyDefinition,
      state:AssemblyStateRecord):Result<AssemblyStateRecord, AssemblyDefinitionError> {
    if (tryValidate(definition) is Err(error)) {
      return Err(error);
    }
    if (state != null && !supportedVersion(state.schemaVersion))
      return Err(UnsupportedVersion(state.schemaVersion, VERSION));
    try {
      final flattenedState = AssemblyDefinitionFlattener.flattenState(definition, state);
      final flattenedDefinition = AssemblyDefinitionFlattener.flattenView(definition);
      return tryValidateStateForValidatedDefinition(flattenedDefinition, flattenedState);
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  public static function validateState(definition:AssemblyDefinition, state:AssemblyStateRecord):Void {
    if (tryValidateState(definition, state) is Err(error)) {
      throw AssemblyDefinitionErrors.format(error);
    }
  }

  /** State boundary for an immutable, already validated and flattened compiled definition. */
  public static function tryValidateStateForValidatedDefinition(definition:AssemblyDefinition,
      state:AssemblyStateRecord):Result<AssemblyStateRecord, AssemblyDefinitionError> {
    if (state != null && !supportedVersion(state.schemaVersion))
      return Err(UnsupportedVersion(state.schemaVersion, VERSION));
    try {
      validateStateForValidatedDefinitionInner(definition, state);
      return Ok(state);
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  public static function validateStateForValidatedDefinition(definition:AssemblyDefinition,
      state:AssemblyStateRecord):Void {
    if (tryValidateStateForValidatedDefinition(definition, state) is Err(error)) {
      throw AssemblyDefinitionErrors.format(error);
    }
  }

  static function validateStateForValidatedDefinitionInner(definition:AssemblyDefinition,
      state:AssemblyStateRecord):Void {
    if (state == null
      || !supportedVersion(state.schemaVersion) || state.definition != definition.id || state.jointCoordinates == null
      || state.rootPoses == null || state.jointCoordinates.length > definition.joints.length || state.rootPoses.length
      > definition.occurrences.length) {
      throw "Assembly state has an invalid version, definition, or item count";
    }

    final joints = Map<String, KinematicJoint>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree
        && hasCoordinate(joint.type)) {
        joints.set(joint.id,
          joint);
      }
    }
    final values = Map<String, Bool>();
    final coordinateValues = Map<String, Float>();
    for (coordinate in state.jointCoordinates) {
      final joint = coordinate == null ? null : joints.get(coordinate.joint);
      if (joint == null || values.exists(coordinate.joint) || !Math.isFinite(coordinate.value)
        || !withinLimits(joint.limits,
        coordinate.value)) {
        throw "Assembly state has an invalid joint coordinate";
      }
      values.set(coordinate.joint, true);
      coordinateValues.set(coordinate.joint, coordinate.value);
    }
    if (definition.couplings != null) {
      final expected = Map<String, Float>();
      for (coupling in definition.couplings) {
        var source = coordinateValues.get(coupling.source);
        final sourceJoint = joints.get(coupling.source);
        final targetJoint = joints.get(coupling.target);
        if (sourceJoint == null || targetJoint == null) throw "Assembly coupling has a missing joint";
        if (source == null) source = sourceJoint.defaultValue;
        final sum = expected.get(coupling.target);
        expected.set(coupling.target, (sum ?? 0.0) + source * coupling.ratio + coupling.offset);
      }
      for (target => sum in expected) {
        var value = coordinateValues.get(target);
        final targetJoint = joints.get(target);
        if (targetJoint == null) throw "Assembly coupling has a missing joint";
        if (value == null) value = targetJoint.defaultValue;
        if (Math.abs(value - sum) > 1e-7) throw 'Assembly coupling on "$target" has inconsistent state';
      }
    }

    final roots = rootOccurrences(definition);
    final seenRoots = Map<String, Bool>();
    for (root in state.rootPoses) {
      if (root == null || !roots.exists(root.occurrence)
        || seenRoots.exists(root.occurrence)) {
        throw "Assembly state has an invalid root pose";
      }
      AssemblyCodec.validateFrame(root.pose);
      seenRoots.set(root.occurrence, true);
    }
  }

  public static function rootOccurrences(definition:AssemblyDefinition):Map<String, Bool> {
    definition = AssemblyDefinitionFlattener.flattenView(definition);
    final hasParent = Map<String, Bool>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) hasParent.set(joint.child, true);
    }
    final result = Map<String, Bool>();
    for (occurrence in definition.occurrences) {
      if (!hasParent.exists(occurrence.id)) result.set(occurrence.id, true);
    }
    return result;
  }

  public static function hasCoordinate(type:AssemblyJointType):Bool return type == AssemblyJointType.Revolute
    || type == AssemblyJointType.Continuous || type == AssemblyJointType.Prismatic;

  static function validateTree(occurrences:Map<String, AssemblyComponentOccurrence>,
      incoming:Map<String, String>):Void {
    for (id in occurrences.keys()) {
      final path = Map<String, Bool>();
      var current:Null<String> = id;
      while (current != null) {
        if (path.exists(current)) throw 'Assembly tree contains a cycle at "$current"';
        path.set(current, true);
        current = incoming.get(current);
      }
    }
  }

  static function hasConnector(definition:Null<AssemblyComponentDefinition>, name:String):Bool {
    if (definition == null) return false;
    for (connector in definition.connectors) {
      if (connector.name == name) return true;
    }
    return false;
  }

  static function validJointType(type:AssemblyJointType):Bool return type == AssemblyJointType.Fixed
    || type == AssemblyJointType.Revolute
    || type == AssemblyJointType.Continuous || type == AssemblyJointType.Prismatic || closureOnlyType(type);

  /** Joint types a closure can have but a tree joint cannot (they have more than one coordinate). */
  public static function closureOnlyType(type:AssemblyJointType):Bool return type == AssemblyJointType.Spherical
    || type == AssemblyJointType.Cylindrical || type == AssemblyJointType.Planar;

  static function validMateKind(kind:AssemblyMateKind):Bool return kind == AssemblyMateKind.Coincident
    || kind == AssemblyMateKind.Coaxial
    || kind == AssemblyMateKind.Planar || kind == AssemblyMateKind.Parallel || kind == AssemblyMateKind.Perpendicular
    || kind == AssemblyMateKind.Distance || kind == AssemblyMateKind.Angle || kind == AssemblyMateKind.Lock;

  static function validAxis(axis:AssemblyVector):Bool {
    if (!Math.isFinite(axis.x) || !Math.isFinite(axis.y) || !Math.isFinite(axis.z)) return false;
    final length = Math.sqrt(axis.x * axis.x + axis.y * axis.y + axis.z * axis.z);
    return Math.isFinite(length) && Math.abs(length - 1) <= 1e-5;
  }

  static function validLimits(limits:AssemblyJointLimits, value:Float):Bool {
    if (limits == null) return false;
    for (limit in [limits.lower,
      limits.upper, limits.velocity, limits.effort]) {
      if (limit != null && !Math.isFinite(limit)) return false;
    }
    if (limits.lower != null && limits.upper != null && limits.lower > limits.upper) return false;
    if ((limits.velocity != null && limits.velocity < 0) || (limits.effort != null && limits.effort < 0)) return false;
    if (limits.rackingTolerance != null
      && (!Math.isFinite(limits.rackingTolerance) || limits.rackingTolerance <= 0)) {
      return false;
    }
    if (limits.overtravel != null && (!Math.isFinite(limits.overtravel) || limits.overtravel < 0)) return false;
    if (limits.acceleration != null && (!Math.isFinite(limits.acceleration) || limits.acceleration < 0)) return false;
    if (limits.jerk != null && (!Math.isFinite(limits.jerk.maximum) || limits.jerk.maximum < 0
      || limits.jerk.source == null || limits.jerk.source.trim() == "")) {
      return false;
    }
    if (!JointDetents.valid(limits.detents, limits.lower, limits.upper)) return false;
    if (limits.rest != null && (!Math.isFinite(limits.rest) || !withinLimits(limits, limits.rest))) return false;
    return withinLimits(limits, value);
  }

  static function withinLimits(limits:AssemblyJointLimits, value:Float):Bool return (limits.lower == null
    || value >= limits.lower) && (limits.upper == null || value <= limits.upper);

  /** An actuator's drive fields: each present number finite and not negative, and a drive kind that needs its numbers has them. */
  static function validDrive(actuator:AssemblyActuator):Bool {
    for (value in [
      actuator.holdingTorque,
      actuator.ratedTorque,
      actuator.peakTorque,
      actuator.ratedSpeed,
      actuator.maxSpeed,
      actuator.encoderCounts,
      actuator.servoStiffness,
      actuator.servoDamping
    ]) {
      if (value != null && !(value >= 0 && Math.isFinite(value))) return false;
    }
    if (actuator.servoBandwidthHz != null || actuator.servoDampingRatio != null) {
      if (actuator.drive != "servo" || actuator.processVelocity != null || actuator.servoBandwidthHz == null
        || actuator.servoDampingRatio == null || !(actuator.servoBandwidthHz > 0)
        || !Math.isFinite(actuator.servoBandwidthHz) || !(actuator.servoDampingRatio > 0)
        || !Math.isFinite(actuator.servoDampingRatio) || (actuator.servoStiffness != null
        && actuator.servoStiffness != 0) || (actuator.servoDamping != null
        && actuator.servoDamping != 0)) {
        return false;
      }
    }
    if (actuator.microsteps != null && (actuator.microsteps < 1 || actuator.microsteps > 1024)) return false;
    if (actuator.positionLoopRate != null
      && (!(actuator.positionLoopRate > 0) || !Math.isFinite(actuator.positionLoopRate))) {
      return false;
    }
    if (actuator.maxStepRate != null
      && (!(actuator.maxStepRate > 0) || !Math.isFinite(actuator.maxStepRate))) {
      return false;
    }
    if (actuator.gearRatio != null && !(actuator.gearRatio > 0 && Math.isFinite(actuator.gearRatio))) return false;
    if (actuator.gearStiffness != null && !(actuator.gearStiffness > 0
      && Math.isFinite(actuator.gearStiffness))) {
      return false;
    }
    if (actuator.servoEncoderPlacement != null && actuator.servoEncoderPlacement != "motor"
      && actuator.servoEncoderPlacement != "output") {
      return false;
    }
    if (actuator.gearEfficiency != null && !(actuator.gearEfficiency > 0 && actuator.gearEfficiency <= 1)) return false;
    final curve = actuator.torqueSpeed;
    if (curve != null) {
      if (curve.length == 0 || curve.length % 2 != 0) return false;
      for (index in 0...curve.length) {
        if (!(curve[index] >= 0 && Math.isFinite(curve[index]))) return false;
        if (index >= 2 && index % 2 == 0 && !(curve[index] > curve[index - 2])) return false;
      }
    }
    if (actuator.fullStepsPerRevolution != null && actuator.fullStepsPerRevolution > 0
      && (actuator.microsteps == null || actuator.maxStepRate == null)) {
      return false;
    }
    final kind = actuator.drive;
    if (actuator.brake != null) {
      final brake = actuator.brake;
      if (kind != "servo" || actuator.gearRatio != null
        || !validText(brake.id) || !validText(brake.releaseChannel) || !validText(brake.releasedSensor)
        || !(brake.holdingEffort > 0) || !Math.isFinite(brake.holdingEffort) || brake.releaseDelay < 0
        || brake.applicationDelay < 0 || !Math.isFinite(brake.releaseDelay + brake.applicationDelay)
        || brake.releaseTimeoutMs <= brake.releaseDelay * 1000 || brake.feedbackMaxAgeMs <= 0) {
        return false;
      }
    }
    if (kind == null) return actuator.cylinder == null;
    final cylinder = actuator.cylinder;
    if (kind == "cylinder") {
      if (cylinder == null || actuator.processVelocity != null || !(cylinder.bore > cylinder.rod && cylinder.rod > 0
        && cylinder.stroke > 0 && cylinder.pressurePa >= 0) || !Math.isFinite(cylinder.bore + cylinder.rod
        + cylinder.stroke + cylinder.pressurePa) || !validText(cylinder.supply) || !validText(cylinder.channelA)
        || (cylinder.channelB != null && !validText(cylinder.channelB))
        || Math.abs(cylinder.extendSign) != 1) {
        return false;
      }
      return switch cylinder.control {
        case Pneumatic(ratedSpeed, _, _): ratedSpeed > 0 && Math.isFinite(ratedSpeed);
        case Hydraulic(approachSpeed, workingSpeed, returnSpeed, changePoint):
          cylinder.channelB != null && cylinder.channelA != cylinder.channelB
            && approachSpeed > 0 && workingSpeed > 0 && returnSpeed > 0 && changePoint >= 0
            && changePoint <= cylinder.stroke
            && Math.isFinite(approachSpeed + workingSpeed + returnSpeed + changePoint);
      };
    }
    if (cylinder != null) return false;
    if (kind == "stepper") {
      return actuator.fullStepsPerRevolution != null
        && actuator.holdingTorque != null && curve != null && actuator.microsteps != null
        && actuator.maxStepRate != null;
    }
    if (kind == "servo") {
      return actuator.ratedTorque != null && actuator.peakTorque != null
        && actuator.ratedSpeed != null && actuator.maxSpeed != null && actuator.ratedTorque > 0 && actuator.peakTorque
        >= actuator.ratedTorque && actuator.ratedSpeed > 0 && actuator.maxSpeed >= actuator.ratedSpeed;
    }
    return false;
  }

  /** One or more boxes of six finite numbers: a centre, then three positive half extents. */
  public static function validZoneBoxes(boxes:Null<Array<Float>>):Bool {
    if (boxes == null || boxes.length == 0 || boxes.length % 6 != 0 || boxes.length > 6 * 64) return false;
    for (index in 0...boxes.length) {
      if (!Math.isFinite(boxes[index])
        || (index % 6 >= 3 && !(boxes[index] > 0))) {
        return false;
      }
    }
    return true;
  }

  static function validText(value:Null<String>):Bool return value != null && value != ""
    && value.byteLength() <= 4096 && value.trim() != "" && !AssemblyCodec.containsNul(value);
}
