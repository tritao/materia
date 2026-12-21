package materia.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyDefinition.AssemblyExposedConnector;
import materia.assembly.AssemblyDefinition.AssemblyJointCoupling;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyRootPose;
import materia.assembly.AssemblyDefinition.AssemblySensor;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.AssemblySubdefinition;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.wire.JsonWire;

private typedef FlatEndpoint = {
  var occurrence:String;
  var connector:String;
}
private typedef FlatMember = {
  var connectors:Map<String, FlatEndpoint>;
}

/** Expands reusable assembly occurrences into the flat mechanical solver schema. */
class AssemblyDefinitionFlattener {
  /** Maps a saved subassembly root pose to the roots of its flattened members. */
  public static function flattenState(source:AssemblyDefinition, state:AssemblyStateRecord):AssemblyStateRecord {
    if (source.assemblies == null
      || source.assemblies.length == 0 || state == null || state.rootPoses == null) return state;
    var flat = flatten(source);
    var incoming = new Map<String, Bool>();
    for (joint in flat.joints) if (joint.role
      == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) incoming.set(joint.child,
      true);
    var roots:Array<AssemblyRootPose> = [];
    for (root in state.rootPoses) {
      if (root == null || root.occurrence == null) {
        roots.push(root);
        continue;
      }
      var authored = assemblyPose(source, root.occurrence);
      if (authored == null) {
        roots.push(root);
        continue;
      }
      var prefix = root.occurrence + "/", count = 0;
      var inverse = AssemblyFrames.inverse(authored);
      for (member in flat.occurrences) if (StringTools.startsWith(member.id, prefix) && !incoming.exists(member.id)) {
        roots.push({
          occurrence: member.id,
          pose: AssemblyFrames.compose(root.pose, AssemblyFrames.compose(inverse, member.initialPose))
        });
        count++;
      }
      if (count == 0) throw 'Assembly root pose "${root.occurrence}" has no flattened root';
    }
    return {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: state.jointCoordinates,
      rootPoses: roots
    };
  }

  static function assemblyPose(source:AssemblyDefinition, path:String):Null<AssemblyFrame> {
    var library = new Map<String, AssemblySubdefinition>();
    var assemblies = source.assemblies;
    if (assemblies != null) for (entry in assemblies) library.set(entry.id, entry);
    var members = source.occurrences, pose = AssemblyFrames.identity();
    var segments = path.split("/");
    for (index in 0...segments.length) {
      var found:Null<AssemblyComponentOccurrence> = null;
      for (member in members) if (member.id == segments[index]) found = member;
      var assemblyId = found == null ? null : found.assembly;
      if (found == null || assemblyId == null) return null;
      pose = AssemblyFrames.compose(pose, found.initialPose);
      if (index == segments.length - 1) return pose;
      var next = library.get(assemblyId);
      if (next == null) return null;
      members = next.occurrences;
    }
    return null;
  }

  /** A read-only flat view. Already-flat definitions are borrowed; nested definitions are expanded.
	 * Call flatten instead when the result will be edited independently of the source. */
  public static function flattenView(source:AssemblyDefinition):AssemblyDefinition {
    if (source == null) throw "Assembly definition is null";
    return source.assemblies == null || source.assemblies.length == 0 ? source : flatten(source);
  }

  public static function flatten(source:AssemblyDefinition):AssemblyDefinition {
    if (source == null) throw "Assembly definition is null";
    var sourceAssemblies = source.assemblies;
    if (sourceAssemblies == null
      || sourceAssemblies.length == 0) return JsonWire.decode<AssemblyDefinition>(JsonWire.encode(source)).unwrap();
    var library = new Map<String, AssemblySubdefinition>();
    for (assembly in sourceAssemblies) {
      if (assembly == null || !validName(assembly.id)
        || library.exists(assembly.id)) throw "Assembly has an invalid or duplicate nested definition";
      library.set(assembly.id, assembly);
    }
    var flat:AssemblyDefinition = {
      schemaVersion: source.schemaVersion,
      id: source.id,
      definitions: [],
      occurrences: [],
      joints: []
    };
    flat.lengthUnit = source.lengthUnit;
    flat.couplings = [];
    if (source.actuators != null) flat.actuators = [];
    if (source.encoders != null) flat.encoders = [];
    if (source.sensors != null) flat.sensors = [];
    if (source.elasticNetworks != null) flat.elasticNetworks = [];
    var active = new Map<String, Bool>();
    var rootMembers = expand("",
      AssemblyFrames.identity(),
      source.definitions,
      source.occurrences,
      source.joints,
      source.couplings ?? [],
      source.mates,
      library,
      flat,
      active,
      source.actuators,
      source.encoders,
      source.sensors,
      source.elasticNetworks,
      source.switches);
    exposed(source.exposedConnectors ?? [], rootMembers, source.id);
    for (entry in sourceAssemblies) {
      var unused:AssemblyDefinition = {
        schemaVersion: source.schemaVersion,
        id: entry.id,
        definitions: [],
        occurrences: [],
        joints: [],
        couplings: []
      };
      active.set(entry.id, true);
      var members = expand("",
        AssemblyFrames.identity(),
        entry.definitions,
        entry.occurrences,
        entry.joints,
        entry.couplings ?? [],
        entry.mates,
        library,
        unused,
        active,
        entry.actuators,
        entry.encoders,
        entry.sensors,
        entry.elasticNetworks,
        entry.switches);
      active.remove(entry.id);
      exposed(entry.exposedConnectors ?? [], members, entry.id);
      AssemblyDefinitionCodec.validate(unused);
    }
    return JsonWire.decode<AssemblyDefinition>(JsonWire.encode(flat)).unwrap();
  }

  /** A copy of `actuator` under a new id, on a new joint, with every drive field. */
  public static function copyActuator(actuator:AssemblyActuator,
      id:String, joint:String, prefix:String):AssemblyActuator {
    var copy:AssemblyActuator = {id: id, joint: joint, maxEffort: actuator.maxEffort, maxRate: actuator.maxRate};
    if (actuator.rotorInertia != null) copy.rotorInertia = actuator.rotorInertia;
    if (actuator.fullStepsPerRevolution != null) copy.fullStepsPerRevolution = actuator.fullStepsPerRevolution;
    if (actuator.microsteps != null) copy.microsteps = actuator.microsteps;
    if (actuator.maxStepRate != null) copy.maxStepRate = actuator.maxStepRate;
    if (actuator.positionLoopRate != null) copy.positionLoopRate = actuator.positionLoopRate;
    if (actuator.pneumatic != null) {
      var p = actuator.pneumatic;
      copy.pneumatic = {
        bore: p.bore,
        rod: p.rod,
        stroke: p.stroke,
        ratedSpeed: p.ratedSpeed,
        pressurePa: p.pressurePa,
        channelA: prefix + p.channelA,
        channelB: p.channelB == null ? null : prefix + p.channelB,
        normallyToA: p.normallyToA,
        extendSign: p.extendSign,
        supply: prefix + p.supply,
        loadHolding: p.loadHolding
      };
    }
    if (actuator.hydraulic != null) {
      var h = actuator.hydraulic;
      copy.hydraulic = {
        bore: h.bore,
        rod: h.rod,
        stroke: h.stroke,
        approachSpeed: h.approachSpeed,
        workingSpeed: h.workingSpeed,
        returnSpeed: h.returnSpeed,
        changePoint: h.changePoint,
        pressurePa: h.pressurePa,
        channelA: prefix + h.channelA,
        channelB: prefix + h.channelB,
        extendSign: h.extendSign,
        supply: prefix + h.supply
      };
    }
    if (actuator.processVelocity != null) {
      var process = actuator.processVelocity;
      copy.processVelocity = {
        speedChannel: prefix + process.speedChannel,
        directionChannel: prefix + process.directionChannel,
        radiansPerSpeedUnit: process.radiansPerSpeedUnit
      };
    }
    if (actuator.brake != null) {
      var brake = actuator.brake;
      copy.brake = {
        id: prefix + brake.id,
        releaseChannel: prefix + brake.releaseChannel,
        releasedSensor: prefix + brake.releasedSensor,
        holdingEffort: brake.holdingEffort,
        releaseDelay: brake.releaseDelay,
        applicationDelay: brake.applicationDelay,
        releaseTimeoutMs: brake.releaseTimeoutMs,
        feedbackMaxAgeMs: brake.feedbackMaxAgeMs
      };
    }
    if (actuator.drive != null) copy.drive = actuator.drive;
    if (actuator.torqueSpeed != null) copy.torqueSpeed = actuator.torqueSpeed.copy();
    if (actuator.holdingTorque != null) copy.holdingTorque = actuator.holdingTorque;
    if (actuator.ratedTorque != null) copy.ratedTorque = actuator.ratedTorque;
    if (actuator.peakTorque != null) copy.peakTorque = actuator.peakTorque;
    if (actuator.ratedSpeed != null) copy.ratedSpeed = actuator.ratedSpeed;
    if (actuator.maxSpeed != null) copy.maxSpeed = actuator.maxSpeed;
    if (actuator.encoderCounts != null) copy.encoderCounts = actuator.encoderCounts;
    if (actuator.servoStiffness != null) copy.servoStiffness = actuator.servoStiffness;
    if (actuator.servoDamping != null) copy.servoDamping = actuator.servoDamping;
    if (actuator.encoder != null) copy.encoder = actuator.encoder;
    if (actuator.gearRatio != null) copy.gearRatio = actuator.gearRatio;
    if (actuator.gearEfficiency != null) copy.gearEfficiency = actuator.gearEfficiency;
    if (actuator.assumptions != null) copy.assumptions = [for (value in actuator.assumptions) {
      quantity: value.quantity, label: value.label
    }];
    if (actuator.assumed != null && actuator.assumed.length > 0) copy.assumed = [for (label in actuator.assumed) label];
    return copy;
  }

  /** A copy of `encoder` under a new id, on a new joint. */
  public static function copyEncoder(encoder:AssemblyEncoder, id:String, joint:String):AssemblyEncoder {
    var copy:AssemblyEncoder = {id: id, joint: joint, kind: encoder.kind, counts: encoder.counts};
    if (encoder.index != null) copy.index = encoder.index;
    return copy;
  }

  /** A copy of `sensor` under the supplied scope prefix. */
  public static function copySensor(sensor:AssemblySensor, id:String, prefix:String):AssemblySensor {
    var copy:AssemblySensor = {id: scoped(prefix, id), kind: sensor.kind};
    if (sensor.joint != null) copy.joint = scoped(prefix, sensor.joint);
    if (sensor.occurrence != null) copy.occurrence = scoped(prefix, sensor.occurrence);
    if (sensor.connector != null) copy.connector = sensor.connector;
    if (sensor.windowLower != null) copy.windowLower = sensor.windowLower;
    if (sensor.windowUpper != null) copy.windowUpper = sensor.windowUpper;
    if (sensor.hysteresis != null) copy.hysteresis = sensor.hysteresis;
    if (sensor.range != null) copy.range = sensor.range;
    if (sensor.zoneBoxes != null) copy.zoneBoxes = sensor.zoneBoxes.copy();
    if (sensor.role != null) copy.role = sensor.role;
    return copy;
  }
  /** Copy physical switch references into a containing namespace. */
  public static function copySwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      map:String->String):materia.assembly.AssemblyDefinition.AssemblySwitch return {
        id: map(contact.id),
        joint: map(contact.joint),
        part: map(contact.part),
        connector: contact.connector,
        trigger: map(contact.trigger),
        triggerConnector: contact.triggerConnector,
        role: contact.role,
        side: contact.side,
        trip: contact.trip,
        hysteresis: contact.hysteresis,
        repeatability: contact.repeatability,
        seed: contact.seed,
        driveJoint: contact.driveJoint == null ? null : map(contact.driveJoint),
        homeAfter: contact.homeAfter == null ? null : [for (id in contact.homeAfter) map(id)]
      };

  /** Copy every compliance coordinate into its containing joint namespace. */
  public static function copyComplianceLaw(law:Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>,
      map:String->String):Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring> return [for (spring in law)
    {
      compliance: spring.compliance, coordinates: [for (coordinate in spring.coordinates) {
        joint: map(coordinate.joint), coefficient: coordinate.coefficient
      }]
    }];

  /** Keep every coordinate and motion-source reference in a network's namespace. */
  public static function copyElasticNetwork(network:materia.assembly.AssemblyDefinition.AssemblyElasticNetwork,
      map:String->String):materia.assembly.AssemblyDefinition.AssemblyElasticNetwork return {
        id: map(network.id),
        couplings: [for (id in network.couplings) map(id)],
        spans: [for (span in network.spans) {
          stiffness: span.stiffness, terms: [for (term in span.terms) {
            joint: map(term.joint), coefficient: term.coefficient
          }]
        }],
        assumptions: network.assumptions == null ? null : network.assumptions.copy(),
        clearances: network.clearances == null ? null : [for (clearance in network.clearances) {
          joint: map(clearance.joint), allowance: clearance.allowance
        }]
      };

  static function expand(prefix:String,
      pose:AssemblyFrame,
      definitions:Array<AssemblyComponentDefinition>,
      occurrences:Array<AssemblyComponentOccurrence>,
      joints:Array<KinematicJoint>,
      couplings:Array<AssemblyJointCoupling>,
      mates:Null<Array<AssemblyMate>>,
      library:Map<String, AssemblySubdefinition>,
      flat:AssemblyDefinition,
      active:Map<String, Bool>,
      ?actuators:Array<AssemblyActuator>,
      ?encoders:Array<AssemblyEncoder>,
      ?sensors:Array<AssemblySensor>,
      ?networks:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>,
      ?switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch>,
      parentVisible:Bool = true,
      groupPrefix:String = ""):Map<String, FlatMember> {
    if (definitions == null
      || occurrences == null || joints == null) throw "Nested assembly has missing members or joints";
    var localDefinitions = new Map<String, AssemblyComponentDefinition>();
    var emittedDefinitions = new Map<String, Bool>();
    for (definition in definitions) {
      if (definition == null || !validName(definition.id) || localDefinitions.exists(definition.id))
        throw "Nested assembly has an invalid or duplicate component definition";
      if (definition.connectors == null
        || definition.connectors.length > 100) throw 'Nested component "${definition.id}" has invalid connectors';
      var connectorNames = new Map<String, Bool>();
      for (connector in definition.connectors) {
        if (connector == null
          || connector.name == null || StringTools.trim(connector.name).length == 0
          || connectorNames.exists(connector.name))
          throw 'Nested component "${definition.id}" has an invalid or duplicate connector';
        connectorNames.set(connector.name, true);
        AssemblyCodec.validateFrame(connector.frame);
      }
      localDefinitions.set(definition.id, definition);
    }
    var members = new Map<String, FlatMember>();
    for (occurrence in occurrences) {
      if (occurrence == null || !validName(occurrence.id)
        || members.exists(occurrence.id)) throw "Nested assembly has an invalid or duplicate occurrence";
      var path = scoped(prefix, occurrence.id);
      var worldPose = AssemblyFrames.compose(pose, occurrence.initialPose);
      var connectors = new Map<String, FlatEndpoint>();
      if (occurrence.assembly != null) {
        if (occurrence.definition != occurrence.assembly || active.exists(occurrence.assembly))
          throw 'Assembly nesting contains a cycle or invalid reference at "$path"';
        var nested = library.get(occurrence.assembly);
        if (nested == null) throw 'Assembly "$path" references a missing nested definition';
        active.set(nested.id, true);
        var children = expand(path,
          worldPose,
          nested.definitions,
          nested.occurrences,
          nested.joints,
          nested.couplings ?? [],
          nested.mates,
          library,
          flat,
          active,
          nested.actuators,
          nested.encoders,
          nested.sensors,
          nested.elasticNetworks,
          nested.switches,
          parentVisible && occurrence.visible != false,
          includeGroup(groupPrefix, occurrence));
        active.remove(nested.id);
        connectors = exposed(nested.exposedConnectors ?? [], children, path);
      } else {
        var component = localDefinitions.get(occurrence.definition);
        if (component == null) throw 'Assembly "$path" references a missing component definition';
        if (!emittedDefinitions.exists(component.id)) {
          var copied:AssemblyComponentDefinition = {id: scoped(prefix, component.id), connectors: component.connectors};
          if (component.robotFlangeConnector != null) copied.robotFlangeConnector = component.robotFlangeConnector;
          if (component.collisionHulls
            != null) copied.collisionHulls = [for (hull in component.collisionHulls) hull.copy()];
          flat.definitions.push(copied);
          emittedDefinitions.set(component.id, true);
        }
        var flatOccurrence:AssemblyComponentOccurrence = {
          id: path,
          definition: scoped(prefix, occurrence.definition),
          initialPose: worldPose
        };
        flatOccurrence.includePath = occurrence.includePath == null
          || occurrence.includePath == "" ? prefix : scoped(prefix,
          occurrence.includePath);
        if (occurrence.groupPath != null) flatOccurrence.groupPath = occurrence.groupPath == "Ungrouped"
          && groupPrefix != "" ? groupPrefix : (groupPrefix == "" ? "" : groupPrefix + "/") + occurrence.groupPath;
        if (occurrence.selectionKinds != null) flatOccurrence.selectionKinds = occurrence.selectionKinds.copy();
        if (occurrence.grounded == true) flatOccurrence.grounded = true;
        if (!parentVisible || occurrence.visible == false) flatOccurrence.visible = false;
        flat.occurrences.push(flatOccurrence);
        for (connector in component.connectors) connectors.set(connector.name,
          {occurrence: path, connector: connector.name});
      }
      members.set(occurrence.id, {connectors: connectors});
    }
    for (joint in joints) {
      var parent = endpoint(members, joint.parent, joint.parentConnector, prefix);
      var child = endpoint(members, joint.child, joint.childConnector, prefix);
      var expanded:KinematicJoint = {
        id: scoped(prefix, joint.id),
        type: joint.type,
        role: joint.role,
        parent: parent.occurrence,
        parentConnector: parent.connector,
        child: child.occurrence,
        childConnector: child.connector,
        axis: joint.axis,
        limits: joint.limits,
        defaultValue: joint.defaultValue
      };
      if (joint.closureTolerance != null) expanded.closureTolerance = joint.closureTolerance;
      if (joint.driven == true) expanded.driven = true;
      expanded.includePath = joint.includePath == null || joint.includePath == "" ? prefix : scoped(prefix,
        joint.includePath);
      if (joint.passive == true) expanded.passive = true;
      if (joint.stop != null) expanded.stop = {
        timeConstantSec: joint.stop.timeConstantSec,
        dampingRatio: joint.stop.dampingRatio
      };
      if (joint.biasForce != null) expanded.biasForce = joint.biasForce;
      flat.joints.push(expanded);
    }
    if (networks != null) {
      var flatNetworks = flat.elasticNetworks;
      if (flatNetworks == null) {
        flatNetworks = [];
        flat.elasticNetworks = flatNetworks;
      }
      for (network in networks) flatNetworks.push(copyElasticNetwork(network, id -> scoped(prefix, id)));
    }

    if (couplings != null) {
      var flatCouplings = flat.couplings;
      if (flatCouplings == null) {
        flatCouplings = [];
        flat.couplings = flatCouplings;
      }
      for (coupling in couplings) {
        var expanded:AssemblyJointCoupling = {
          id: scoped(prefix, coupling.id),
          source: scoped(prefix, coupling.source),
          target: scoped(prefix, coupling.target),
          ratio: coupling.ratio,
          offset: coupling.offset
        };
        if (coupling.efficiency != null) expanded.efficiency = coupling.efficiency;
        if (coupling.stiffness != null) expanded.stiffness = coupling.stiffness;
        if (coupling.calibration != null) expanded.calibration =
          BeltCalibration.BeltCalibrations.copy(coupling.calibration,
          id -> scoped(prefix, id));
        if (coupling.stiffnessLaw != null) expanded.stiffnessLaw = copyComplianceLaw(coupling.stiffnessLaw,
          id -> scoped(prefix, id));
        if (coupling.dampingRatio != null) expanded.dampingRatio = coupling.dampingRatio;
        if (coupling.backlash != null) expanded.backlash = coupling.backlash;
        if (coupling.drag != null) expanded.drag = coupling.drag;
        if (coupling.assumptions != null) expanded.assumptions = [for (value in coupling.assumptions) {
          quantity: value.quantity, label: value.label
        }];
        if (coupling.assumed != null
          && coupling.assumed.length > 0) expanded.assumed = [for (label in coupling.assumed) label];
        flatCouplings.push(expanded);
      }
    }
    if (actuators != null) {
      var flatActuators = flat.actuators;
      if (flatActuators == null) {
        flatActuators = [];
        flat.actuators = flatActuators;
      }
      for (actuator in actuators) {
        var copy = copyActuator(actuator,
          scoped(prefix, actuator.id),
          scoped(prefix, actuator.joint),
          prefix.length == 0 ? "" : prefix + "/");
        if (actuator.encoder != null) copy.encoder = scoped(prefix, actuator.encoder);
        flatActuators.push(copy);
      }
    }
    if (encoders != null) {
      var flatEncoders = flat.encoders;
      if (flatEncoders == null) {
        flatEncoders = [];
        flat.encoders = flatEncoders;
      }
      for (encoder in encoders) flatEncoders.push(copyEncoder(encoder,
        scoped(prefix, encoder.id),
        scoped(prefix, encoder.joint)));
    }
    if (sensors != null) {
      var flatSensors = flat.sensors;
      if (flatSensors == null) {
        flatSensors = [];
        flat.sensors = flatSensors;
      }
      for (sensor in sensors) flatSensors.push(copySensor(sensor, sensor.id, prefix));
    }
    if (switches != null) {
      var flatSwitches = flat.switches;
      if (flatSwitches == null) {
        flatSwitches = [];
        flat.switches = flatSwitches;
      }
      for (contact in switches) {
        var part = switchEndpoint(members, flat, contact.part, contact.connector, prefix);
        var trigger = switchEndpoint(members, flat, contact.trigger, contact.triggerConnector, prefix);
        flatSwitches.push({
          id: scoped(prefix, contact.id),
          joint: scoped(prefix, contact.joint),
          part: part.occurrence,
          connector: part.connector,
          trigger: trigger.occurrence,
          triggerConnector: trigger.connector,
          role: contact.role,
          side: contact.side,
          trip: contact.trip,
          hysteresis: contact.hysteresis,
          repeatability: contact.repeatability,
          seed: contact.seed,
          driveJoint: contact.driveJoint == null ? null : scoped(prefix, contact.driveJoint),
          homeAfter: contact.homeAfter == null ? null : [for (id in contact.homeAfter) scoped(prefix, id)]
        });
      }
    }
    if (mates != null) for (mate in mates) {
      var first = endpoint(members, mate.first, mate.firstConnector, prefix);
      var second = endpoint(members, mate.second, mate.secondConnector, prefix);
      var expanded:AssemblyMate = {
        id: scoped(prefix, mate.id),
        kind: mate.kind,
        first: first.occurrence,
        firstConnector: first.connector,
        second: second.occurrence,
        secondConnector: second.connector,
        axis: mate.axis
      };
      if (mate.value != null) expanded.value = mate.value;
      if (flat.mates == null) flat.mates = [];
      flat.mates.push(expanded);
    }
    return members;
  }

  static function exposed(items:Array<AssemblyExposedConnector>, members:Map<String, FlatMember>,
      path:String):Map<String, FlatEndpoint> {
    var result = new Map<String, FlatEndpoint>();
    if (items != null) for (item in items) {
      if (item == null || !validExposedName(item.name)
        || result.exists(item.name)) throw 'Assembly "$path" has an invalid or duplicate exposed connector';
      result.set(item.name, endpoint(members, item.occurrence, item.connector, path));
    }
    return result;
  }

  /** Builder side records can name concrete paths below a nested occurrence. */
  static function switchEndpoint(members:Map<String, FlatMember>,
      flat:AssemblyDefinition,
      occurrence:String,
      connector:String,
      prefix:String):FlatEndpoint {
    if (members.exists(occurrence)) return endpoint(members, occurrence, connector, prefix);
    var path = scoped(prefix, occurrence);
    for (item in flat.occurrences) if (item.id == path) for (definition in flat.definitions) if (definition.id
      == item.definition) for (mount in definition.connectors) if (mount.name == connector) return {
        occurrence: path,
        connector: connector
      };
    throw 'Assembly "$prefix" has a missing switch connector "$occurrence.$connector"';
  }

  static function endpoint(members:Map<String, FlatMember>, occurrence:String, connector:String,
      path:String):FlatEndpoint {
    var member = members.get(occurrence);
    var result = member == null ? null : member.connectors.get(connector);
    if (result == null) throw 'Assembly "$path" has a missing connector "$occurrence.$connector"';
    return result;
  }

  static function scoped(prefix:String, name:String):String return prefix == "" ? name : prefix + "/" + name;

  /**
   * The group folder an included assembly's members are placed under: the include's own group below the parent's, then a folder
   * named after the include, unless the occurrence says the include is that group (`includeFolder` false).
   */
  static function includeGroup(groupPrefix:String, occurrence:AssemblyComponentOccurrence):String {
    if (occurrence.groupPath == null) return groupPrefix;
    var own = occurrence.groupPath == "Ungrouped"
      && groupPrefix != "" ? groupPrefix : (groupPrefix == "" ? "" : groupPrefix + "/") + occurrence.groupPath;
    return occurrence.includeFolder == false ? own : own + "/" + occurrence.id;
  }

  static function validName(name:String):Bool return name != null && name.length > 0 && name.indexOf("/") < 0;

  /** Public connector labels may be paths; only occurrence and definition IDs are local segments. */
  static function validExposedName(name:String):Bool return name != null
    && StringTools.trim(name).length > 0 && !AssemblyCodec.containsNul(name);
}
