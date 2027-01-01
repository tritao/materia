package materia.cadbridge;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.CompiledAssembly;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.spatial.Degrees;
import materia.spatial.Millimetres;

/**
 * An assembly as one simulated robot. Parts that fixed joints hold together form one rigid body and
 * share a link; parts fixed to the world share the root link. Lengths are metres.
 */
typedef AssemblySimulationModel = {
  var model:RobotModel;
  var profile:materia.robot.profile.RobotProfile;
  /** Part pairs that form designed interfaces across a moving assembly joint. */
  var jointInterfaces:Array<AssemblyJointInterface>;
  /** Each simulated part's link and its frame within that link. */
  var partLinks:Map<String, AssemblyPartLink>;
  var closureIds:Array<String>;
  var closures:Array<AssemblySimulationClosure>;
  /**
   * Each joint's assembly coordinate at the model's zero, in SI units (metres or radians): a robot joint counts from
   * where the assembly was placed, so an axis coordinate as the machine names it (a program's, a G-code's) is the model
   * coordinate plus this.
   */
  var jointPlacements:Map<String, Float>;
}

/** Candidate occurrence hulls on opposite sides of a mechanical joint. */
typedef AssemblyJointInterface = {
  var first:String;
  var second:String;
}

/** Where a part rides: link `link`, at `offset` (metres) in the link's frame. */
typedef AssemblyPartLink = {
  var link:Int;
  var offset:AssemblyFrame;
}

typedef AssemblySimulationClosure = {
  var id:String;
  /** The links the closure joins. */
  var parent:String;
  var child:String;
  var type:AssemblyJointType;
  var anchorParent:Array<Float>;
  var axisParent:Array<Float>;
}

/** A detached CAD subtree rebased at its named root, with its current pose retained separately. */
typedef AssemblySimulationSubtree = {
  var definition:AssemblyDefinition;
  var state:Null<AssemblyStateRecord>;
  var rootOccurrence:String;
  var rootPose:AssemblyFrame;
  var occurrences:Array<String>;
  var joints:Array<String>;
}

typedef AssemblySimulationFloatingModel = {
  var subtree:AssemblySimulationSubtree;
  var converted:AssemblySimulationModel;
}

/** Optional conversion controls for `AssemblySimulationBridge.toRobotModel`. */
typedef RobotModelOptions = {
  ?freeOccurrences:Array<String>,
  ?massOf:(String) -> Null<Float>,
  ?mobileBase:SceneArtifactMobileBase,
  ?ownedJoints:Array<String>,
  ?ownedSensors:Array<String>,
  ?floatingBase:Bool
}

/** Converts an assembly's tree joints and physical parts to a RobotKit model. */
class AssemblySimulationBridge {

  /**
   * Isolate a named occurrence and its tree descendants as an independently simulated CAD body.
   * The incoming attachment joint is removed, internal articulation and saved coordinates stay,
   * and geometry is rebased at the root occurrence. This keeps a removable robot tool's CAD mass,
   * collision pieces and internal joints in one floating runtime.
   */
  public static function subtree(definition:AssemblyDefinition,
      rootOccurrence:String, ?savedState:AssemblyStateRecord):AssemblySimulationSubtree {
    if (definition == null || rootOccurrence == null
      || rootOccurrence == "") {
      throw "Assembly subtree needs a definition and named root occurrence";
    }
    final flat = AssemblyDefinitionFlattener.flatten(definition);
    AssemblyDefinitionCodec.validate(flat);
    var rootFound = false;
    for (occurrence in flat.occurrences) {
      if (occurrence.id == rootOccurrence) rootFound = true;
    }
    if (!rootFound) throw 'Assembly subtree root "$rootOccurrence" does not exist';

    final flatState = savedState == null ? null : AssemblyDefinitionFlattener.flattenState(definition, savedState);
    final rest = AssemblyState(flat);
    final current = AssemblyState(flat, flatState);
    final rootRest = rest.worldPose(rootOccurrence);
    final rootPose = current.worldPose(rootOccurrence);
    final rootInverse = AssemblyFrames.inverse(rootRest);

    final occurrenceSet = Map<String, Bool>();
    occurrenceSet.set(rootOccurrence, true);
    final pending = [rootOccurrence];
    while (pending.length > 0) {
      final parent = pending.pop();
      if (parent == null) continue;
      for (joint in flat.joints) {
        if (joint.role == AssemblyJointRole.Tree
          && joint.parent == parent && !occurrenceSet.exists(joint.child)) {
          occurrenceSet.set(joint.child, true);
          pending.push(joint.child);
        }
      }
    }

    final jointSet = Map<String, Bool>();
    final selectedJoints:Array<String> = [];
    final selectedEdges:Array<materia.assembly.AssemblyDefinition.KinematicJoint> = [];
    for (joint in flat.joints) {
      final parentInside = occurrenceSet.exists(joint.parent);
      final childInside = occurrenceSet.exists(joint.child);
      if (joint.role == AssemblyJointRole.Closure && parentInside
        != childInside) {
        throw 'Assembly closure "${joint.id}" crosses detached subtree "$rootOccurrence"';
      }
      if (!parentInside || !childInside) continue;
      jointSet.set(joint.id, true);
      selectedJoints.push(joint.id);
      selectedEdges.push(joint);
    }

    final subOccurrences:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence> = [];
    for (occurrence in flat.occurrences) {
      if (occurrenceSet.exists(occurrence.id)) {
        final local = AssemblyFrames.compose(rootInverse, rest.worldPose(occurrence.id));
        subOccurrences.push({
          id: occurrence.id,
          definition: occurrence.definition,
          initialPose: local,
          grounded: occurrence.id == rootOccurrence ? false : occurrence.grounded,
          includePath: occurrence.includePath
        });
      }
    }
    final subDefinitions = [for (component in flat.definitions) if ([for (occurrence in subOccurrences)
      if (occurrence.definition == component.id) occurrence].length > 0) component];
    var subCouplings:Null<Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling>> = null;
    final flatCouplings = flat.couplings;
    if (flatCouplings != null) {
      final selectedCouplings:Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling> = [];
      for (coupling in flatCouplings) {
        final sourceInside = jointSet.exists(coupling.source);
        final targetInside = jointSet.exists(coupling.target);
        if (sourceInside
          != targetInside) {
          throw 'Assembly coupling "${coupling.id}" crosses detached subtree "$rootOccurrence"';
        }
        if (sourceInside) selectedCouplings.push(coupling);
      }
      subCouplings = selectedCouplings;
    }
    final subExposedConnectors = flat.exposedConnectors == null ? null
      : [for (entry in flat.exposedConnectors) if (occurrenceSet.exists(entry.occurrence)) entry];
    final subMates = flat.mates == null ? null : [for (mate in flat.mates) if (occurrenceSet.exists(mate.first)
      && occurrenceSet.exists(mate.second)) mate];
    final subActuators = flat.actuators == null ? null
      : [for (actuator in flat.actuators) if (jointSet.exists(actuator.joint)) actuator];
    final subEncoders = flat.encoders == null ? null
      : [for (encoder in flat.encoders) if (jointSet.exists(encoder.joint)) encoder];
    final subSensors = flat.sensors == null ? null : [for (sensor in flat.sensors) if ((sensor.joint != null
      && jointSet.exists(sensor.joint))
      || (sensor.occurrence != null && occurrenceSet.exists(sensor.occurrence))) sensor];
    var subSwitches:Null<Array<materia.assembly.AssemblyDefinition.AssemblySwitch>> = null;
    final flatSwitches = flat.switches;
    if (flatSwitches != null) {
      final selectedSwitches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [];
      for (contact in flatSwitches) {
        if (jointSet.exists(contact.joint)) {
          if (!occurrenceSet.exists(contact.part) || !occurrenceSet.exists(contact.trigger))
            throw 'Assembly switch "${contact.id}" crosses detached subtree "$rootOccurrence"';
          selectedSwitches.push(contact);
        }
      }
      subSwitches = selectedSwitches;
    }
    var subElasticNetworks:Null<Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>> = null;
    final flatElasticNetworks = flat.elasticNetworks;
    if (flatElasticNetworks != null) {
      final selectedElasticNetworks:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork> = [];
      for (network in flatElasticNetworks) {
        var inside = 0;
        var outside = 0;
        for (span in network.spans) {
          for (term in span.terms) {
            if (jointSet.exists(term.joint)) inside++;
            else outside++;
          }
        }
        if (inside > 0
          && outside > 0) {
          throw 'Assembly elastic network "${network.id}" crosses detached subtree "$rootOccurrence"';
        }
        if (inside > 0) selectedElasticNetworks.push(network);
      }
      subElasticNetworks = selectedElasticNetworks;
    }
    final sub:AssemblyDefinition = {
      schemaVersion: flat.schemaVersion,
      id: flat.id + "/tool/" + rootOccurrence,
      lengthUnit: flat.lengthUnit,
      definitions: subDefinitions,
      occurrences: subOccurrences,
      joints: selectedEdges,
      couplings: subCouplings,
      exposedConnectors: subExposedConnectors,
      mates: subMates,
      actuators: subActuators,
      encoders: subEncoders,
      sensors: subSensors,
      switches: subSwitches,
      elasticNetworks: subElasticNetworks
    };
    AssemblyDefinitionCodec.validate(sub);

    var subState:Null<AssemblyStateRecord> = null;
    if (flatState != null) {
      subState = {
        schemaVersion: sub.schemaVersion,
        definition: sub.id,
        jointCoordinates: [for (coordinate in flatState.jointCoordinates) if (jointSet.exists(coordinate.joint))
          coordinate],
        rootPoses: []
      };
    }
    return {
      definition: sub,
      state: subState,
      rootOccurrence: rootOccurrence,
      rootPose: rootPose,
      occurrences: [for (occurrence in sub.occurrences) occurrence.id],
      joints: selectedJoints
    };
  }

  /** Convert a detached CAD subtree to one floating articulated robot runtime. */
  public static function toFloatingRobotModel(definition:AssemblyDefinition,
      artifact:AssemblyPhysicalData,
      rootOccurrence:String,
      ?savedState:AssemblyStateRecord,
      ?massOf:(String) -> Null<Float>):AssemblySimulationFloatingModel {
    final isolated = subtree(definition, rootOccurrence, savedState);
    final converted = toRobotModel(isolated.definition, artifact, isolated.state,
      {massOf: massOf, floatingBase: true});
    return {subtree: isolated, converted: converted};
  }

  /**
   * End-stop room past a joint's limits when its assembly states no overtravel: 1 mm for a slide,
   * 1 degree for a rotary joint. A joint parked on its limit reads noise either side of it, and a
   * runtime that faulted exactly at the limit would stop the robot before any command.
   */
  public static final DEFAULT_PRISMATIC_OVERTRAVEL = Millimetres.of(1.0).toMetres().value;
  public static final DEFAULT_ROTARY_OVERTRAVEL = Degrees.of(1.0).toRadians().value;

  /**
   * `freeOccurrences` are parts the simulation holds or moves on its own instead of bolting them to
   * the assembly: a workpiece, or a mobile robot's surroundings; they get no link, and no joint may
   * touch them.
   *
   * Each rigid body (`AssemblyBodies`) becomes one link, framed at its root part, with the combined
   * mass properties of its parts and one collision hull per part; bodies that no joint carries join
   * the root link. Only moving joints remain joints, so a machine of many bolted parts simulates as
   * a few links and its real axes. `massOf` may override a part's mass in kilograms (a part given
   * another material); its inertia scales with it.
   *
   * With `mobileBase` the assembly is a wheeled robot: its root link is the chassis that the drive
   * rolls over the floor, framed at the robot's `origin` on the floor (the assembly origin without
   * one), and the named wheel joints drive it.
   */
  public static function toRobotModel(definition:AssemblyDefinition,
      artifact:AssemblyPhysicalData,
      ?savedState:AssemblyStateRecord,
      ?options:RobotModelOptions):AssemblySimulationModel {
    final freeOccurrences = options?.freeOccurrences;
    final massOf = options?.massOf;
    final mobileBase = options?.mobileBase;
    final ownedJoints = options?.ownedJoints;
    final ownedSensors = options?.ownedSensors;
    final floatingBase = options?.floatingBase ?? false;
    final free = Map<String, Bool>();
    if (freeOccurrences != null) {
      for (id in freeOccurrences) free.set(id, true);
    }
    final selectedSensors = Map<String, Bool>();
    if (ownedSensors != null) {
      for (id in ownedSensors) selectedSensors.set(id, true);
    }
    AssemblyDefinitionCodec.validate(definition);
    final sourceDefinition = definition;
    definition = AssemblyDefinitionFlattener.flatten(definition);
    if (artifact == null || artifact.parts == null
      || artifact.metresPerUnit <= 0) {
      throw "Assembly simulation needs a valid scene artifact";
    }
    final scale = artifact.metresPerUnit;
    for (edge in definition.joints) {
      if (free.exists(edge.parent) || free.exists(edge.child))
        throw 'Free part is joined by "${edge.id}"; a part the simulation holds or moves on its own cannot be joined';
    }
    // The placement shares this function's own copy, which nothing below edits.
    final flatState = savedState == null
      ? null : AssemblyDefinitionFlattener.flattenState(sourceDefinition, savedState);
    final placement = AssemblyState.fromModel(CompiledAssembly.takeOwnership(definition), flatState);
    // Robot membership is not dynamic-body ownership: stationary external assemblies may be joined.
    if (mobileBase != null && mobileBase.robot != null)
      definition = AssemblySimulationLowering.selectRobot(definition, mobileBase.robot);
    final rootFrame = mobileBase == null || mobileBase.origin == null
      ? AssemblyFrames.identity() : AssemblyFrame(mobileBase.origin.x / scale, mobileBase.origin.y / scale, 0.0,
      0.0, 0.0, Math.sin(mobileBase.origin.yaw / 2), Math.cos(mobileBase.origin.yaw / 2));
    final model = RobotModel(definition.id);
    model.floatingBase = floatingBase;
    final profile = materia.robot.profile.RobotProfile();

    final lowering = AssemblySimulationLowering(definition, model, placement, scale, rootFrame, free, ownedJoints);
    lowering.lowerBodies(artifact, massOf, floatingBase);
    lowering.lowerJoints();
    lowering.lowerCouplings();
    lowering.lowerElasticNetworks();
    AssemblySimulationDevices.addActuators(lowering);
    model.materializeLimits();
    AssemblySimulationDevices.addEncoders(lowering);
    AssemblySimulationDevices.addSensors(lowering, ownedSensors, selectedSensors);
    AssemblySimulationDevices.addSwitches(lowering);
    AssemblySimulationDevices.addFlangeFrames(lowering);
    if (mobileBase != null) {
      for (wheel in [mobileBase.leftWheel, mobileBase.rightWheel]) {
        if ([for (joint in model.joints) if (joint.id
          == wheel) joint].length != 1) {
          throw 'Mobile base wheel "$wheel" is not a moving joint of the assembly';
        }
      }
      profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential(mobileBase.leftWheel,
        mobileBase.rightWheel,
        mobileBase.wheelRadius,
        mobileBase.trackWidth),
        mobileBase.maxLinearSpeed,
        mobileBase.maxAngularSpeed,
        mobileBase.maxLinearAcceleration,
        mobileBase.maxAngularAcceleration,
        mobileBase.footprintLength,
        mobileBase.footprintWidth);
    }
    return {
      model: model,
      profile: profile,
      jointInterfaces: jointInterfaces(definition, model),
      partLinks: lowering.partLinks,
      closureIds: lowering.closures,
      closures: lowering.closureGeometry,
      jointPlacements: lowering.jointPlacements
    };
  }

  /** Candidate part pairs across a mechanical joint, derived from the kinematic tree.
   * `CollisionClearance` activates the smaller interface margin only for pairs within the
   * ordinary clearance at its planning reference. */
  public static function jointInterfaces(definition:AssemblyDefinition,
      model:RobotModel):Array<AssemblyJointInterface> {
    final hulls = shapes(model);
    final available = Map<String, materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>();
    for (hull in hulls) available.set(hull.shape.name, hull);
    final result:Array<AssemblyJointInterface> = [];
    final seen = Map<String, Bool>();
    final pneumatic = Map<String, Bool>();
    if (definition.actuators
      != null) {
      for (actuator in definition.actuators) {
        if (isPneumatic(actuator.cylinder)) {
          pneumatic.set(actuator.joint,
            true);
        }
      }
    }
    function add(first:String, second:String):Void {
      final a = available.get(first);
      final b = available.get(second);
      if (a == null || b == null || a.link == b.link) return;
      final parent = model.links[a.link].id;
      final child = model.links[b.link].id;
      var adjacent = false;
      for (joint in model.joints) {
        if ((joint.parent.id == parent
          && joint.child.id == child) || (joint.parent.id == child && joint.child.id == parent)) {
          adjacent = true;
        }
      }
      if (!adjacent || seen.exists(first + "\n" + second)) return;
      seen.set(first + "\n" + second, true);
      seen.set(second + "\n" + first, true);
      result.push({first: first, second: second});
    }
    for (joint in definition.joints) {
      final rotary = joint.type == AssemblyJointType.Revolute || joint.type == AssemblyJointType.Continuous;
      final pneumaticSlide = joint.type == AssemblyJointType.Prismatic && pneumatic.exists(joint.id);
      if (joint.role != AssemblyJointRole.Tree || (!rotary && !pneumaticSlide)) continue;
      add(joint.parent, joint.child);
      for (mounted in definition.joints) {
        if (mounted.type == AssemblyJointType.Fixed) {
          if (mounted.parent == joint.parent) add(mounted.child, joint.child);
          if (mounted.child == joint.parent) add(mounted.parent, joint.child);
          if (mounted.parent == joint.child) add(joint.parent, mounted.child);
          if (mounted.child == joint.child) add(joint.parent, mounted.parent);
        }
      }
      if (pneumaticSlide) {
        // A valve can be mounted to the cylinder body while its rod is mounted to
        // the moving jaw. Those two accessories are also a designed interface of
        // this slide, even though neither is an endpoint of the actuator joint.
        final parentAccessories:Array<String> = [];
        final childAccessories:Array<String> = [];
        for (mounted in definition.joints) {
          if (mounted.role == AssemblyJointRole.Tree
            && mounted.type == AssemblyJointType.Fixed) {
            if (mounted.parent == joint.parent) parentAccessories.push(mounted.child);
            else if (mounted.child == joint.parent) parentAccessories.push(mounted.parent);
            if (mounted.parent == joint.child) childAccessories.push(mounted.child);
            else if (mounted.child == joint.child) childAccessories.push(mounted.parent);
          }
        }
        for (parentAccessory in parentAccessories) {
          for (childAccessory in childAccessories) {
            add(parentAccessory,
              childAccessory);
          }
        }
      }
    }
    // Fixed mounts can be nested several levels below either joint endpoint
    // (a rack support and a motor plate around an external track, for example).
    // Include every physical pair on the two adjacent rigid links as a candidate;
    // CollisionClearance keeps the global obstacle margin for parts that are not close
    // interfaces at its reference pose.
    final hullsByLink = Map<Int, Array<materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>>();
    for (hull in hulls) {
      var linkShapes = hullsByLink.get(hull.link);
      if (linkShapes == null) {
        linkShapes = [];
        hullsByLink.set(hull.link, linkShapes);
      }
      linkShapes.push(hull);
    }
    for (joint in model.joints) {
      final parent = model.links.indexOf(joint.parent);
      final child = model.links.indexOf(joint.child);
      final parentParts = hullsByLink.get(parent);
      final childParts = hullsByLink.get(child);
      if (parentParts == null || childParts == null) continue;
      for (first in parentParts) {
        for (second in childParts) add(first.shape.name, second.shape.name);
      }
    }
    return result;
  }

  /** Link-owned collision shapes, with their runtime link indices. */
  public static function shapes(model:RobotModel):Array<materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> return [for (link in 0
    ...model.links.length) for (shape in model.links[link].collisionShapes)
    materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(link,
    shape)];

  static function isPneumatic(cylinder:Null<materia.assembly.AssemblyDefinition.AssemblyCylinderDrive>):Bool {
    if (cylinder == null) return false;
    return switch cylinder.control {
      case Pneumatic(_, _, _): true;
      case Hydraulic(_, _, _, _): false;
    };
  }
}
