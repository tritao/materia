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
import std.wire.MessagePack;
import std.wire.WireFailure;

private typedef FlatEndpoint = {
  var occurrence:String;
  var connector:String;
}
private typedef FlatMember = {
  var connectors:Map<String, FlatEndpoint>;
}

private class FlatBuilder {
  public final lengthUnit:Null<String>;
  public final definitions:Array<AssemblyComponentDefinition> = [];
  public final occurrences:Array<AssemblyComponentOccurrence> = [];
  public final joints:Array<KinematicJoint> = [];
  public final couplings:Array<AssemblyJointCoupling> = [];
  public var actuators:Null<Array<AssemblyActuator>>;
  public var encoders:Null<Array<AssemblyEncoder>>;
  public var sensors:Null<Array<AssemblySensor>>;
  public var elasticNetworks:Null<Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>>;
  public var switches:Null<Array<materia.assembly.AssemblyDefinition.AssemblySwitch>>;
  public var mates:Null<Array<AssemblyMate>>;
  /** Occurrences expanded so far, subassembly references included. */
  public var visited = 0;

  public function new(public final schemaVersion:Int,
      public final id:String,
      ?lengthUnit:String,
      hasActuators:Bool = false,
      hasEncoders:Bool = false,
      hasSensors:Bool = false,
      hasElasticNetworks:Bool = false) {
    this.lengthUnit = lengthUnit;
    this.actuators = hasActuators ? [] : null;
    this.encoders = hasEncoders ? [] : null;
    this.sensors = hasSensors ? [] : null;
    this.elasticNetworks = hasElasticNetworks ? [] : null;
  }

  public function toDefinition():AssemblyDefinition return {
    schemaVersion: schemaVersion,
    id: id,
    lengthUnit: lengthUnit,
    definitions: definitions,
    occurrences: occurrences,
    joints: joints,
    couplings: couplings,
    actuators: actuators,
    encoders: encoders,
    sensors: sensors,
    elasticNetworks: elasticNetworks,
    switches: switches,
    mates: mates
  };
}

/** Where a flattened component occurrence was authored. A revision-local lookup result, never saved. */
typedef AssemblyOccurrenceSource = {
  /** The `assemblies` entry that owns the occurrence; null for the root assembly. */
  var assembly:Null<String>;
  /** The occurrence ID inside its owner. */
  var occurrence:String;
  /** The component definition ID inside its owner. */
  var definition:String;
}

/** Expands reusable assembly occurrences into the flat mechanical solver schema. */
class AssemblyDefinitionFlattener {
  /** Maps a saved subassembly root pose to the roots of its flattened members. */
  public static function flattenState(source:AssemblyDefinition, state:AssemblyStateRecord):AssemblyStateRecord {
    if (source.assemblies == null
      || source.assemblies.length == 0 || state == null || state.rootPoses == null) {
      return state;
    }
    final flat = flatten(source);
    final incoming = Map<String, Bool>();
    for (joint in flat.joints) {
      if (joint.role
        == materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree) {
        incoming.set(joint.child,
          true);
      }
    }
    final roots:Array<AssemblyRootPose> = [];
    for (root in state.rootPoses) {
      if (root == null || root.occurrence == null) {
        roots.push(root);
        continue;
      }
      final authored = assemblyPose(source, root.occurrence);
      if (authored == null) {
        roots.push(root);
        continue;
      }
      final prefix = root.occurrence + "/";
      var count = 0;
      final inverse = AssemblyFrames.inverse(authored);
      for (member in flat.occurrences) {
        if (member.id.startsWith(prefix) && !incoming.exists(member.id)) {
          roots.push({
            occurrence: member.id,
            pose: AssemblyFrames.compose(root.pose, AssemblyFrames.compose(inverse, member.initialPose))
          });
          count++;
        }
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

  /**
   * The authored source of the component occurrence at a flattened `path`, read from the accepted definition the
   * path was flattened from. Repeated uses of one part share `(assembly, definition)`; equal definition IDs in
   * different assemblies do not.
   *
   * Null when `path` names no component occurrence: a missing, partial or empty segment, or a subassembly
   * occurrence, which has members instead of a source part. Group folders (`groupPath`) are presentation labels
   * and never part of a path.
   *
   * A definition without nested assemblies owns its IDs as written, so they are matched whole, "/" included.
   * Flattened output therefore resolves to itself: pass the original definition to recover nested sources.
   */
  public static function sourceOf(source:AssemblyDefinition, path:String):Null<AssemblyOccurrenceSource> {
    final chain = occurrenceChain(source, path);
    if (chain == null) return null;
    final leaf = chain[chain.length - 1];
    return leaf.assembly != null ? null : {
      assembly: chain.length == 1 ? null : chain[chain.length - 2].assembly,
      occurrence: leaf.id,
      definition: leaf.definition
    };
  }

  static function assemblyPose(source:AssemblyDefinition, path:String):Null<AssemblyFrame> {
    final chain = occurrenceChain(source, path);
    if (chain == null || chain[chain.length - 1].assembly == null) return null;
    var pose = AssemblyFrames.identity();
    for (occurrence in chain) pose = AssemblyFrames.compose(pose, occurrence.initialPose);
    return pose;
  }

  /** The authored occurrences along `path`, outermost first, or null when a segment is missing. */
  static function occurrenceChain(source:AssemblyDefinition, path:String):Null<Array<AssemblyComponentOccurrence>> {
    final library = Map<String, AssemblySubdefinition>();
    final assemblies = source.assemblies;
    if (assemblies != null) {
      for (entry in assemblies) library.set(entry.id, entry);
    }
    final segments = assemblies == null || assemblies.length == 0 ? [path] : path.split("/");
    var members = source.occurrences;
    final chain:Array<AssemblyComponentOccurrence> = [];
    for (index in 0...segments.length) {
      var found:Null<AssemblyComponentOccurrence> = null;
      for (member in members) {
        if (member.id == segments[index]) found = member;
      }
      if (found == null) return null;
      chain.push(found);
      if (index == segments.length - 1) return chain;
      final assemblyId = found.assembly;
      final next = assemblyId == null ? null : library.get(assemblyId);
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

  /** An independent flat copy, for a caller that edits it or outlives edits to `source`. Read through flattenView. */
  public static function flatten(source:AssemblyDefinition):AssemblyDefinition {
    if (source == null) throw "Assembly definition is null";
    final sourceAssemblies = source.assemblies;
    if (sourceAssemblies == null
      || sourceAssemblies.length == 0) {
      return copy(source);
    }
    final library = Map<String, AssemblySubdefinition>();
    for (assembly in sourceAssemblies) {
      if (assembly == null || !validName(assembly.id)
        || library.exists(assembly.id)) {
        throw "Assembly has an invalid or duplicate nested definition";
      }
      library.set(assembly.id, assembly);
    }
    final flat = FlatBuilder(source.schemaVersion,
      source.id,
      source.lengthUnit,
      source.actuators != null,
      source.encoders != null,
      source.sensors != null,
      source.elasticNetworks != null);
    final active = Map<String, Bool>();
    final rootMembers = expand({
      prefix: "",
      pose: AssemblyFrames.identity(),
      parentVisible: true,
      groupPrefix: ""
    }, {
      definitions: source.definitions,
      occurrences: source.occurrences,
      joints: source.joints,
      couplings: source.couplings ?? [],
      mates: source.mates,
      actuators: source.actuators,
      encoders: source.encoders,
      sensors: source.sensors,
      networks: source.elasticNetworks,
      switches: source.switches
    }, {
      library: library,
      flat: flat,
      active: active
    });
    exposed(source.exposedConnectors ?? [], rootMembers, source.id);
    for (entry in sourceAssemblies) {
      final unused = FlatBuilder(source.schemaVersion,
        entry.id,
        null,
        entry.actuators != null,
        entry.encoders != null,
        entry.sensors != null,
        entry.elasticNetworks != null);
      active.set(entry.id, true);
      final members = expand({
        prefix: "",
        pose: AssemblyFrames.identity(),
        parentVisible: true,
        groupPrefix: ""
      }, {
        definitions: entry.definitions,
        occurrences: entry.occurrences,
        joints: entry.joints,
        couplings: entry.couplings ?? [],
        mates: entry.mates,
        actuators: entry.actuators,
        encoders: entry.encoders,
        sensors: entry.sensors,
        networks: entry.elasticNetworks,
        switches: entry.switches
      }, {
        library: library,
        flat: unused,
        active: active
      });
      active.remove(entry.id);
      exposed(entry.exposedConnectors ?? [], members, entry.id);
      AssemblyDefinitionCodec.validate(unused.toDefinition());
    }
    return copy(flat.toDefinition());
  }

  /** `definition` with every nested record and array its own, through the binary form of its saved schema. */
  static function copy(definition:AssemblyDefinition):AssemblyDefinition return switch MessagePack.decode<AssemblyDefinition>(MessagePack.encode(definition)) {
    case Ok(copied): copied;
    case Err(error): throw WireFailure(error);
  };

  /** A copy of `actuator` under a new id, on a new joint, with every drive field. */
  public static function copyActuator(actuator:AssemblyActuator,
      id:String, joint:String, prefix:String):AssemblyActuator {
    return copyActuatorWithEncoder(actuator, id, joint, prefix, actuator.encoder);
  }

  static function copyActuatorWithEncoder(actuator:AssemblyActuator,
      id:String, joint:String, prefix:String, encoder:Null<String>):AssemblyActuator {
    final cylinder = actuator.cylinder == null ? null : {
      bore: actuator.cylinder.bore,
      rod: actuator.cylinder.rod,
      stroke: actuator.cylinder.stroke,
      pressurePa: actuator.cylinder.pressurePa,
      channelA: prefix + actuator.cylinder.channelA,
      channelB: actuator.cylinder.channelB == null ? null : prefix + actuator.cylinder.channelB,
      extendSign: actuator.cylinder.extendSign,
      control: actuator.cylinder.control,
      supply: prefix + actuator.cylinder.supply
    };
    final processVelocity = actuator.processVelocity == null ? null : {
      speedChannel: prefix + actuator.processVelocity.speedChannel,
      directionChannel: prefix + actuator.processVelocity.directionChannel,
      radiansPerSpeedUnit: actuator.processVelocity.radiansPerSpeedUnit
    };
    final brake = actuator.brake == null ? null : {
      id: prefix + actuator.brake.id,
      releaseChannel: prefix + actuator.brake.releaseChannel,
      releasedSensor: prefix + actuator.brake.releasedSensor,
      holdingEffort: actuator.brake.holdingEffort,
      releaseDelay: actuator.brake.releaseDelay,
      applicationDelay: actuator.brake.applicationDelay,
      releaseTimeoutMs: actuator.brake.releaseTimeoutMs,
      feedbackMaxAgeMs: actuator.brake.feedbackMaxAgeMs
    };
    final assumptions = actuator.assumptions == null ? null : [for (value in actuator.assumptions) {
      quantity: value.quantity, label: value.label
    }];
    final assumed = actuator.assumed != null && actuator.assumed.length > 0 ? [for (label in actuator.assumed) label]
      : null;
    return {
      id: id,
      joint: joint,
      maxEffort: actuator.maxEffort,
      maxRate: actuator.maxRate,
      rotorInertia: actuator.rotorInertia,
      fullStepsPerRevolution: actuator.fullStepsPerRevolution,
      microsteps: actuator.microsteps,
      maxStepRate: actuator.maxStepRate,
      positionLoopRate: actuator.positionLoopRate,
      cylinder: cylinder,
      processVelocity: processVelocity,
      brake: brake,
      drive: actuator.drive,
      torqueSpeed: actuator.torqueSpeed?.copy(),
      holdingTorque: actuator.holdingTorque,
      ratedTorque: actuator.ratedTorque,
      peakTorque: actuator.peakTorque,
      ratedSpeed: actuator.ratedSpeed,
      maxSpeed: actuator.maxSpeed,
      encoderCounts: actuator.encoderCounts,
      servoStiffness: actuator.servoStiffness,
      servoDamping: actuator.servoDamping,
      servoBandwidthHz: actuator.servoBandwidthHz,
      servoDampingRatio: actuator.servoDampingRatio,
      encoder: encoder,
      gearRatio: actuator.gearRatio,
      gearEfficiency: actuator.gearEfficiency,
      gearStiffness: actuator.gearStiffness,
      servoEncoderPlacement: actuator.servoEncoderPlacement,
      assumptions: assumptions,
      assumed: assumed
    };
  }

  /** A copy of `encoder` under a new id, on a new joint. */
  public static function copyEncoder(encoder:AssemblyEncoder, id:String, joint:String):AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: encoder.kind,
    counts: encoder.counts,
    index: encoder.index
  };

  /** A copy of `sensor` under the supplied scope prefix. */
  public static function copySensor(sensor:AssemblySensor, id:String, prefix:String):AssemblySensor return {
    id: scoped(prefix, id),
    kind: sensor.kind,
    joint: sensor.joint == null ? null : scoped(prefix, sensor.joint),
    occurrence: sensor.occurrence == null ? null : scoped(prefix, sensor.occurrence),
    connector: sensor.connector,
    windowLower: sensor.windowLower,
    windowUpper: sensor.windowUpper,
    hysteresis: sensor.hysteresis,
    range: sensor.range,
    zoneBoxes: sensor.zoneBoxes?.copy(),
    role: sensor.role
  };
  /** Copy physical switch references into a containing namespace. */
  public static function copySwitch(contact:materia.assembly.AssemblyDefinition.AssemblySwitch,
      map:(String) -> String):materia.assembly.AssemblyDefinition.AssemblySwitch return {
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
        homeAfter: contact.homeAfter == null ? null : [for (id in contact.homeAfter) map(id)],
        limitOnceReferenced: contact.limitOnceReferenced
      };

  /** Copy every compliance coordinate into its containing joint namespace. */
  public static function copyComplianceLaw(law:Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring>,
      map:(String) -> String):Array<materia.assembly.AssemblyDefinition.AssemblyComplianceSpring> return [for (spring in law)
    {
      compliance: spring.compliance, coordinates: [for (coordinate in spring.coordinates) {
        joint: map(coordinate.joint), coefficient: coordinate.coefficient
      }]
    }];

  /** Keep every coordinate and motion-source reference in a network's namespace. */
  public static function copyElasticNetwork(network:materia.assembly.AssemblyDefinition.AssemblyElasticNetwork,
      map:(String) -> String):materia.assembly.AssemblyDefinition.AssemblyElasticNetwork return {
        id: map(network.id),
        couplings: [for (id in network.couplings) map(id)],
        spans: [for (span in network.spans) {
          stiffness: span.stiffness, terms: [for (term in span.terms) {
            joint: map(term.joint), coefficient: term.coefficient
          }]
        }],
        assumptions: network.assumptions?.copy(),
        clearances: network.clearances == null ? null : [for (clearance in network.clearances) {
          joint: map(clearance.joint), allowance: clearance.allowance
        }]
      };

  static function expand(placement:FlattenPlacement,
      scope:FlattenScope,
      ctx:FlattenContext):Map<String, FlatMember> {
    final prefix = placement.prefix;
    final pose = placement.pose;
    final parentVisible = placement.parentVisible;
    final groupPrefix = placement.groupPrefix;
    final definitions = scope.definitions;
    final occurrences = scope.occurrences;
    final joints = scope.joints;
    final couplings = scope.couplings;
    final mates = scope.mates;
    final actuators = scope.actuators;
    final encoders = scope.encoders;
    final sensors = scope.sensors;
    final networks = scope.networks;
    final switches = scope.switches;
    final library = ctx.library;
    final flat = ctx.flat;
    final active = ctx.active;
    if (definitions == null
      || occurrences == null || joints == null) {
      throw "Nested assembly has missing members or joints";
    }
    final localDefinitions = Map<String, AssemblyComponentDefinition>();
    final emittedDefinitions = Map<String, Bool>();
    for (definition in definitions) {
      if (definition == null || !validName(definition.id) || localDefinitions.exists(definition.id))
        throw "Nested assembly has an invalid or duplicate component definition";
      if (definition.connectors == null
        || definition.connectors.length > 100) {
        throw 'Nested component "${definition.id}" has invalid connectors';
      }
      final connectorNames = Map<String, Bool>();
      for (connector in definition.connectors) {
        if (connector == null
          || connector.name == null || connector.name.trim() == ""
          || connectorNames.exists(connector.name)) {
          throw 'Nested component "${definition.id}" has an invalid or duplicate connector';
        }
        connectorNames.set(connector.name, true);
        AssemblyCodec.validateFrame(connector.frame);
      }
      localDefinitions.set(definition.id, definition);
    }
    final members = Map<String, FlatMember>();
    for (occurrence in occurrences) {
      if (occurrence == null || !validName(occurrence.id)
        || members.exists(occurrence.id)) {
        throw "Nested assembly has an invalid or duplicate occurrence";
      }
      final path = scoped(prefix, occurrence.id);
      if (++flat.visited > AssemblyDefinitionCodec.MAX_EXPANSION)
        throw 'Assembly expansion exceeds ${AssemblyDefinitionCodec.MAX_EXPANSION} occurrences at "$path"';
      final worldPose = AssemblyFrames.compose(pose, occurrence.initialPose);
      var connectors = Map<String, FlatEndpoint>();
      if (occurrence.assembly != null) {
        if (occurrence.definition != occurrence.assembly || active.exists(occurrence.assembly))
          throw 'Assembly nesting contains a cycle or invalid reference at "$path"';
        final nested = library.get(occurrence.assembly);
        if (nested == null) throw 'Assembly "$path" references a missing nested definition';
        active.set(nested.id, true);
        final children = expand({
          prefix: path,
          pose: worldPose,
          parentVisible: parentVisible && occurrence.visible != false,
          groupPrefix: includeGroup(groupPrefix, occurrence)
        }, {
          definitions: nested.definitions,
          occurrences: nested.occurrences,
          joints: nested.joints,
          couplings: nested.couplings ?? [],
          mates: nested.mates,
          actuators: nested.actuators,
          encoders: nested.encoders,
          sensors: nested.sensors,
          networks: nested.elasticNetworks,
          switches: nested.switches
        }, ctx);
        active.remove(nested.id);
        connectors = exposed(nested.exposedConnectors ?? [], children, path);
      } else {
        final component = localDefinitions.get(occurrence.definition);
        if (component == null) throw 'Assembly "$path" references a missing component definition';
        if (!emittedDefinitions.exists(component.id)) {
          final copied:AssemblyComponentDefinition = {
            id: scoped(prefix, component.id),
            connectors: component.connectors,
            robotFlangeConnector: component.robotFlangeConnector,
            collisionHulls: component.collisionHulls == null
              ? null : [for (hull in component.collisionHulls) hull.copy()]
          };
          flat.definitions.push(copied);
          emittedDefinitions.set(component.id, true);
        }
        final flatOccurrence:AssemblyComponentOccurrence = {
          id: path,
          definition: scoped(prefix, occurrence.definition),
          initialPose: worldPose,
          includePath: (occurrence.includePath == null
            || occurrence.includePath == "") ? prefix : scoped(prefix, occurrence.includePath),
          groupPath: if (occurrence.groupPath == null) null else if (occurrence.groupPath == "Ungrouped"
            && groupPrefix != "") groupPrefix else (if (groupPrefix == "") "" else groupPrefix + "/")
            + occurrence.groupPath,
          selectionKinds: occurrence.selectionKinds?.copy(),
          grounded: occurrence.grounded == true ? true : null,
          visible: !parentVisible || occurrence.visible == false ? false : null
        };
        flat.occurrences.push(flatOccurrence);
        for (connector in component.connectors) {
          connectors.set(connector.name,
            {occurrence: path, connector: connector.name});
        }
      }
      members.set(occurrence.id, {connectors: connectors});
    }
    for (joint in joints) {
      final parent = endpoint(members, joint.parent, joint.parentConnector, prefix);
      final child = endpoint(members, joint.child, joint.childConnector, prefix);
      final expanded:KinematicJoint = {
        id: scoped(prefix, joint.id),
        type: joint.type,
        role: joint.role,
        parent: parent.occurrence,
        parentConnector: parent.connector,
        child: child.occurrence,
        childConnector: child.connector,
        axis: joint.axis,
        limits: joint.limits,
        defaultValue: joint.defaultValue,
        closureTolerance: joint.closureTolerance,
        driven: joint.driven == true ? true : null,
        includePath: joint.includePath == null || joint.includePath == "" ? prefix : scoped(prefix, joint.includePath),
        passive: joint.passive == true ? true : null,
        stop: joint.stop == null ? null : {
          timeConstantSec: joint.stop.timeConstantSec,
          dampingRatio: joint.stop.dampingRatio
        },
        biasForce: joint.biasForce
      };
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
      for (coupling in couplings) {
        final expanded:AssemblyJointCoupling = {
          id: scoped(prefix, coupling.id),
          source: scoped(prefix, coupling.source),
          target: scoped(prefix, coupling.target),
          ratio: coupling.ratio,
          offset: coupling.offset,
          efficiency: coupling.efficiency,
          stiffness: coupling.stiffness,
          calibration: coupling.calibration == null ? null : BeltCalibration.BeltCalibrations.copy(coupling.calibration,
            id -> scoped(prefix, id)),
          stiffnessLaw: coupling.stiffnessLaw == null ? null : copyComplianceLaw(coupling.stiffnessLaw,
            id -> scoped(prefix, id)),
          dampingRatio: coupling.dampingRatio,
          backlash: coupling.backlash,
          drag: coupling.drag,
          assumptions: coupling.assumptions == null ? null : [for (value in coupling.assumptions) {
            quantity: value.quantity, label: value.label
          }],
          assumed: coupling.assumed != null && coupling.assumed.length > 0
            ? [for (label in coupling.assumed) label] : null
        };
        flat.couplings.push(expanded);
      }
    }
    if (actuators != null) {
      var flatActuators = flat.actuators;
      if (flatActuators == null) {
        flatActuators = [];
        flat.actuators = flatActuators;
      }
      for (actuator in actuators) {
        final encoder = actuator.encoder == null ? null : scoped(prefix, actuator.encoder);
        flatActuators.push(copyActuatorWithEncoder(actuator,
          scoped(prefix, actuator.id),
          scoped(prefix, actuator.joint),
          prefix == "" ? "" : prefix + "/",
          encoder));
      }
    }
    if (encoders != null) {
      var flatEncoders = flat.encoders;
      if (flatEncoders == null) {
        flatEncoders = [];
        flat.encoders = flatEncoders;
      }
      for (encoder in encoders) {
        flatEncoders.push(copyEncoder(encoder,
          scoped(prefix, encoder.id),
          scoped(prefix, encoder.joint)));
      }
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
        final part = switchEndpoint(members, flat, contact.part, contact.connector, prefix);
        final trigger = switchEndpoint(members, flat, contact.trigger, contact.triggerConnector, prefix);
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
          homeAfter: contact.homeAfter == null ? null : [for (id in contact.homeAfter) scoped(prefix, id)],
          limitOnceReferenced: contact.limitOnceReferenced
        });
      }
    }
    if (mates != null) {
      for (mate in mates) {
        final first = endpoint(members, mate.first, mate.firstConnector, prefix);
        final second = endpoint(members, mate.second, mate.secondConnector, prefix);
        final expanded:AssemblyMate = {
          id: scoped(prefix, mate.id),
          kind: mate.kind,
          first: first.occurrence,
          firstConnector: first.connector,
          second: second.occurrence,
          secondConnector: second.connector,
          axis: mate.axis,
          value: mate.value
        };
        var flatMates = flat.mates;
        if (flatMates == null) {
          flatMates = [];
          flat.mates = flatMates;
        }
        flatMates.push(expanded);
      }
    }
    return members;
  }

  static function exposed(items:Array<AssemblyExposedConnector>, members:Map<String, FlatMember>,
      path:String):Map<String, FlatEndpoint> {
    final result = Map<String, FlatEndpoint>();
    if (items != null) {
      for (item in items) {
        if (item == null || !validExposedName(item.name)
          || result.exists(item.name)) {
          throw 'Assembly "$path" has an invalid or duplicate exposed connector';
        }
        result.set(item.name, endpoint(members, item.occurrence, item.connector, path));
      }
    }
    return result;
  }

  /** Builder side records can name concrete paths below a nested occurrence. */
  static function switchEndpoint(members:Map<String, FlatMember>,
      flat:FlatBuilder,
      occurrence:String,
      connector:String,
      prefix:String):FlatEndpoint {
    if (members.exists(occurrence)) return endpoint(members, occurrence, connector, prefix);
    final path = scoped(prefix, occurrence);
    for (item in flat.occurrences) {
      if (item.id == path) {
        for (definition in flat.definitions) {
          if (definition.id
            == item.definition) {
            for (mount in definition.connectors) {
              if (mount.name == connector) {
                return {
                  occurrence: path,
                  connector: connector
                };
              }
            }
          }
        }
      }
    }
    throw 'Assembly "$prefix" has a missing switch connector "$occurrence.$connector"';
  }

  static function endpoint(members:Map<String, FlatMember>, occurrence:String, connector:String,
      path:String):FlatEndpoint {
    final member = members.get(occurrence);
    final result = member?.connectors?.get(connector);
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
    final own = if (occurrence.groupPath == "Ungrouped"
      && groupPrefix != "") groupPrefix else (if (groupPrefix == "") "" else groupPrefix + "/") + occurrence.groupPath;
    return occurrence.includeFolder == false ? own : own + "/" + occurrence.id;
  }

  static function validName(name:String):Bool return name != null && name != "" && !name.contains("/");

  /** Public connector labels may be paths; only occurrence and definition IDs are local segments. */
  static function validExposedName(name:String):Bool return name != null
    && name.trim() != "" && !AssemblyCodec.containsNul(name);
}

private typedef FlattenPlacement = {
  prefix:String,
  pose:AssemblyFrame,
  parentVisible:Bool,
  groupPrefix:String
}

private typedef FlattenScope = {
  definitions:Array<AssemblyComponentDefinition>,
  occurrences:Array<AssemblyComponentOccurrence>,
  joints:Array<KinematicJoint>,
  couplings:Array<AssemblyJointCoupling>,
  mates:Null<Array<AssemblyMate>>,
  ?actuators:Array<AssemblyActuator>,
  ?encoders:Array<AssemblyEncoder>,
  ?sensors:Array<AssemblySensor>,
  ?networks:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>,
  ?switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch>
}

private typedef FlattenContext = {
  library:Map<String, AssemblySubdefinition>,
  flat:FlatBuilder,
  active:Map<String, Bool>
}
