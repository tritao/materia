package cadbridge;

import cadkit.modeling.AssemblyState;
import cadkit.modeling.CompiledAssembly;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive;
import robotkit.model.Encoder;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.model.TorqueSpeedCurve;
import robotkit.model.Transmission;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import spatialkit.Degrees;
import spatialkit.Millimetres;

/**
 * An assembly as one simulated robot. Parts that fixed joints hold together form one rigid body and
 * share a link; parts fixed to the world share the root link. Lengths are metres.
 */
typedef AssemblySimulationModel = {
  var model:RobotModel;
  var profile:robotkit.profile.RobotProfile;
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
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    AssemblyDefinitionCodec.validate(flat);
    var rootFound = false;
    for (occurrence in flat.occurrences) {
      if (occurrence.id == rootOccurrence) rootFound = true;
    }
    if (!rootFound) throw 'Assembly subtree root "$rootOccurrence" does not exist';

    var flatState = savedState == null ? null : AssemblyDefinitionFlattener.flattenState(definition, savedState);
    var rest = new AssemblyState(flat);
    var current = new AssemblyState(flat, flatState);
    var rootRest = rest.worldPose(rootOccurrence);
    var rootPose = current.worldPose(rootOccurrence);
    var rootInverse = AssemblyFrames.inverse(rootRest);

    var occurrenceSet = new Map<String, Bool>();
    occurrenceSet.set(rootOccurrence, true);
    var pending = [rootOccurrence];
    while (pending.length > 0) {
      var parent = pending.pop();
      if (parent == null) continue;
      for (joint in flat.joints) {
        if (joint.role == AssemblyJointRole.Tree
          && joint.parent == parent && !occurrenceSet.exists(joint.child)) {
          occurrenceSet.set(joint.child, true);
          pending.push(joint.child);
        }
      }
    }

    var jointSet = new Map<String, Bool>();
    var selectedJoints:Array<String> = [];
    var selectedEdges:Array<materia.assembly.AssemblyDefinition.KinematicJoint> = [];
    for (joint in flat.joints) {
      var parentInside = occurrenceSet.exists(joint.parent);
      var childInside = occurrenceSet.exists(joint.child);
      if (joint.role == AssemblyJointRole.Closure && parentInside
        != childInside) {
        throw 'Assembly closure "${joint.id}" crosses detached subtree "$rootOccurrence"';
      }
      if (!parentInside || !childInside) continue;
      jointSet.set(joint.id, true);
      selectedJoints.push(joint.id);
      selectedEdges.push(joint);
    }

    var subOccurrences:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence> = [];
    for (occurrence in flat.occurrences) {
      if (occurrenceSet.exists(occurrence.id)) {
        var local = AssemblyFrames.compose(rootInverse, rest.worldPose(occurrence.id));
        subOccurrences.push({
          id: occurrence.id,
          definition: occurrence.definition,
          initialPose: local,
          grounded: occurrence.id == rootOccurrence ? false : occurrence.grounded,
          includePath: occurrence.includePath
        });
      }
    }
    var subDefinitions = [for (component in flat.definitions) if ([for (occurrence in subOccurrences)
      if (occurrence.definition == component.id) occurrence].length > 0) component];
    var subCouplings:Null<Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling>> = null;
    var flatCouplings = flat.couplings;
    if (flatCouplings != null) {
      var selectedCouplings:Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling> = [];
      for (coupling in flatCouplings) {
        var sourceInside = jointSet.exists(coupling.source), targetInside = jointSet.exists(coupling.target);
        if (sourceInside
          != targetInside) {
          throw 'Assembly coupling "${coupling.id}" crosses detached subtree "$rootOccurrence"';
        }
        if (sourceInside) selectedCouplings.push(coupling);
      }
      subCouplings = selectedCouplings;
    }
    var subExposedConnectors = flat.exposedConnectors == null ? null
      : [for (entry in flat.exposedConnectors) if (occurrenceSet.exists(entry.occurrence)) entry];
    var subMates = flat.mates == null ? null : [for (mate in flat.mates) if (occurrenceSet.exists(mate.first)
      && occurrenceSet.exists(mate.second)) mate];
    var subActuators = flat.actuators == null ? null
      : [for (actuator in flat.actuators) if (jointSet.exists(actuator.joint)) actuator];
    var subEncoders = flat.encoders == null ? null
      : [for (encoder in flat.encoders) if (jointSet.exists(encoder.joint)) encoder];
    var subSensors = flat.sensors == null ? null : [for (sensor in flat.sensors) if ((sensor.joint != null
      && jointSet.exists(sensor.joint))
      || (sensor.occurrence != null && occurrenceSet.exists(sensor.occurrence))) sensor];
    var subSwitches:Null<Array<materia.assembly.AssemblyDefinition.AssemblySwitch>> = null;
    var flatSwitches = flat.switches;
    if (flatSwitches != null) {
      var selectedSwitches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [];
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
    var flatElasticNetworks = flat.elasticNetworks;
    if (flatElasticNetworks != null) {
      var selectedElasticNetworks:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork> = [];
      for (network in flatElasticNetworks) {
        var inside = 0, outside = 0;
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
    var sub:AssemblyDefinition = {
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
    var isolated = subtree(definition, rootOccurrence, savedState);
    var converted = toRobotModel(isolated.definition, artifact, isolated.state, null, massOf, null, null, null, true);
    return {subtree: isolated, converted: converted};
  }

  /**
   * End-stop room past a joint's limits when its assembly states no overtravel: 1 mm for a slide,
   * 1 degree for a rotary joint. A joint parked on its limit reads noise either side of it, and a
   * runtime that faulted exactly at the limit would stop the robot before any command.
   */
  public static final DEFAULT_PRISMATIC_OVERTRAVEL = Millimetres.of(1.0).toMetres().value;
  public static final DEFAULT_ROTARY_OVERTRAVEL = Degrees.of(1.0).toRadians().value;

  /** Select the robot's kinematic subgraph, retaining stationary surroundings in the source scene. */
  static function selectRobot(definition:AssemblyDefinition, root:String):AssemblyDefinition {
    var prefix = root + "/";
    var inside = new Map<String, Bool>();
    for (occurrence in definition.occurrences) {
      if (occurrence.id.startsWith(prefix)) {
        inside.set(occurrence.id,
          true);
      }
    }
    if ([for (id in inside.keys()) id].length == 0) throw 'Mobile robot "$root" has no occurrences';
    for (edge in definition.joints) {
      if (inside.exists(edge.parent)
        != inside.exists(edge.child)) {
        throw 'Joint "${edge.id}" crosses the mobile robot boundary';
      }
    }
    var selectedOccurrences = [for (occurrence in definition.occurrences) if (inside.exists(occurrence.id)) occurrence];
    var selectedJoints = [for (edge in definition.joints) if (inside.exists(edge.parent)) edge];
    var joints = new Map<String, Bool>();
    for (edge in selectedJoints) joints.set(edge.id, true);
    var selectedCouplings:Null<Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling>> = null;
    var couplings = definition.couplings;
    if (couplings != null) {
      for (coupling in couplings) {
        if (joints.exists(coupling.source)
          != joints.exists(coupling.target)) {
          throw 'Coupling "${coupling.id}" crosses the mobile robot boundary';
        }
      }
      selectedCouplings = [for (coupling in couplings) if (joints.exists(coupling.source)) coupling];
    }
    var selectedActuators = definition.actuators == null ? null
      : [for (actuator in definition.actuators) if (joints.exists(actuator.joint)) actuator];
    var selectedEncoders = definition.encoders == null ? null
      : [for (encoder in definition.encoders) if (joints.exists(encoder.joint)) encoder];
    var selectedSensors = definition.sensors == null ? null
      : [for (sensor in definition.sensors) if ((sensor.joint != null
      && joints.exists(sensor.joint)) || (sensor.occurrence != null && inside.exists(sensor.occurrence))) sensor];
    var selectedElasticNetworks:Null<Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>> = null;
    if (definition.elasticNetworks != null) {
      var selected:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork> = [];
      for (network in definition.elasticNetworks) {
        var contained = false, external = false;
        for (span in network.spans) {
          for (term in span.terms) {
            if (joints.exists(term.joint)) contained = true;
            else external = true;
          }
        }
        if (network.clearances
          != null) {
          for (clearance in network.clearances) {
            if (joints.exists(clearance.joint)) contained = true;
            else external = true;
          }
        }
        if (contained && external) throw 'Elastic network "${network.id}" crosses the mobile robot boundary';
        if (contained) selected.push(network);
      }
      selectedElasticNetworks = selected;
    }
    return {
      schemaVersion: definition.schemaVersion,
      id: definition.id,
      lengthUnit: definition.lengthUnit,
      definitions: definition.definitions,
      occurrences: selectedOccurrences,
      joints: selectedJoints,
      couplings: selectedCouplings,
      assemblies: definition.assemblies,
      exposedConnectors: definition.exposedConnectors,
      mates: definition.mates,
      actuators: selectedActuators,
      encoders: selectedEncoders,
      elasticNetworks: selectedElasticNetworks,
      sensors: selectedSensors,
      switches: definition.switches
    };
  }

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
      ?freeOccurrences:Array<String>,
      ?massOf:(String) -> Null<Float>,
      ?mobileBase:SceneArtifactMobileBase,
      ?ownedJoints:Array<String>,
      ?ownedSensors:Array<String>,
      floatingBase:Bool = false):AssemblySimulationModel {
    var free = new Map<String, Bool>();
    if (freeOccurrences != null) {
      for (id in freeOccurrences) free.set(id, true);
    }
    var selected = new Map<String, Bool>();
    if (ownedJoints != null) {
      for (id in ownedJoints) selected.set(id, true);
    }
    var selectedSensors = new Map<String, Bool>();
    if (ownedSensors != null) {
      for (id in ownedSensors) selectedSensors.set(id, true);
    }
    AssemblyDefinitionCodec.validate(definition);
    var sourceDefinition = definition;
    definition = AssemblyDefinitionFlattener.flatten(definition);
    if (artifact == null || artifact.parts == null
      || artifact.metresPerUnit <= 0) {
      throw "Assembly simulation needs a valid scene artifact";
    }
    var scale = artifact.metresPerUnit;
    var parts = new Map<String, AssemblyPhysicalPart>();
    for (part in artifact.parts) parts.set(part.id, part);
    var definitions = new Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition>();
    for (component in definition.definitions) definitions.set(component.id, component);
    for (edge in definition.joints) {
      if (free.exists(edge.parent) || free.exists(edge.child))
        throw 'Free part is joined by "${edge.id}"; a part the simulation holds or moves on its own cannot be joined';
    }
    // The placement shares this function's own copy, which nothing below edits.
    var flatState = savedState == null ? null : AssemblyDefinitionFlattener.flattenState(sourceDefinition, savedState);
    var placement = AssemblyState.fromModel(CompiledAssembly.takeOwnership(definition), flatState);
    // Robot membership is not dynamic-body ownership: stationary external assemblies may be joined.
    if (mobileBase != null && mobileBase.robot != null) definition = selectRobot(definition, mobileBase.robot);
    var rootFrame = mobileBase == null || mobileBase.origin == null
      ? AssemblyFrames.identity() : new AssemblyFrame(mobileBase.origin.x / scale, mobileBase.origin.y / scale, 0.0,
      0.0, 0.0, Math.sin(mobileBase.origin.yaw / 2), Math.cos(mobileBase.origin.yaw / 2));
    var model = new RobotModel(definition.id);
    model.floatingBase = floatingBase;
    var profile = new robotkit.profile.RobotProfile();
    var root = model.addLink(new Link("assembly-root"));
    var links = [root];
    // Mass, centre of mass (link frame, metres) and inertia (about that centre, link axes) of each
    // part, per link, combined once every part is placed.
    // A fixed world's synthetic anchor must not become ballast in a detached
    // tool. Its floating root gets its complete mass and inertia from CAD.
    var anchorMass = floatingBase ? 0.0 : 0.001;
    var anchorInertia = floatingBase ? 0.0 : 1e-6;
    var masses:Array<Array<{mass:Float, center:Array<Float>, inertia:Array<Float>}>> = [[{
      mass: anchorMass,
      center: [0.0, 0.0, 0.0],
      inertia: [anchorInertia, 0, 0, 0, anchorInertia, 0, 0, 0, anchorInertia]
    }]];
    var partLinks = new Map<String, AssemblyPartLink>();
    var offsets = new Map<String, AssemblyFrame>();
    var jointPlacements = new Map<String, Float>();
    var linkIndexOfPart = new Map<String, Int>();
    for (body in AssemblyBodies.of(definition)) {
      if (free.exists(body.id)) continue;
      var environmentAnchor = false;
      if (ownedJoints != null) {
        if (body.joint != null && !selected.exists(body.joint)) continue;
        if (body.joint == null) {
          var occurrences = new Map<String, Bool>();
          for (id in body.occurrences) occurrences.set(id, true);
          var attached = 0, foreign = 0;
          for (edge in definition.joints) {
            if (edge.role == AssemblyJointRole.Tree
              && edge.type != AssemblyJointType.Fixed && occurrences.exists(edge.parent)) {
              if (selected.exists(edge.id)) attached++;
              else foreign++;
            }
          }
          if (attached == 0) continue;
          // A stationary support shared by control domains belongs to the world.
          // Keep its frames as root anchors without duplicating its mass or hull.
          environmentAnchor = foreign > 0;
        }
      }
      var index = 0;
      var frame = rootFrame;
      if (body.joint != null) {
        index = links.length;
        links.push(model.addLink(new Link(body.id)));
        masses.push([]);
        frame = placement.worldPose(body.id);
      }
      var toLink = AssemblyFrames.inverse(frame);
      for (id in body.occurrences) {
        var occurrence = [for (item in definition.occurrences) if (item.id == id) item][0];
        var part = parts.get(occurrence.definition);
        if (part == null) throw 'Assembly occurrence "$id" has no physical part';
        if (!Math.isFinite(part.volume) || part.volume <= 0 || !Math.isFinite(part.density)
          || part.density <= 0 || part.centerOfMass == null || part.centerOfMass.length != 3
          || part.inertia == null || part.inertia.length != 9 || (part.physicalMassKg != null
          && (!Math.isFinite(part.physicalMassKg) || part.physicalMassKg < 0)) || (part.physicalInertiaKgM2 != null
          && part.physicalInertiaKgM2.length != 9)) {
          throw 'Assembly occurrence "$id" has invalid mass properties';
        }
        for (coordinate in part.centerOfMass) {
          if (!Math.isFinite(coordinate))
            throw 'Assembly occurrence "$id" has a non-finite centre of mass';
        }
        for (component in part.inertia) {
          if (!Math.isFinite(component))
            throw 'Assembly occurrence "$id" has a non-finite inertia';
        }
        if (part.physicalInertiaKgM2 != null) {
          for (component in part.physicalInertiaKgM2) {
            if (!Math.isFinite(component))
              throw 'Assembly occurrence "$id" has a non-finite physical inertia';
          }
        }
        // The part's frame in its link's frame; fixed joints keep it constant.
        var offset = AssemblyFrames.compose(toLink, placement.worldPose(id));
        offsets.set(id, offset);
        linkIndexOfPart.set(id, index);
        if (environmentAnchor) continue;
        partLinks.set(id,
          {link: index, offset: AssemblyFrames.fromTransform(AssemblyFrames.toTransform(offset, scale))});
        var center = AssemblyFrames.transformPoint(offset,
          part.centerOfMass[0],
          part.centerOfMass[1],
          part.centerOfMass[2]);
        var baseMass = part.volume * part.density * scale * scale * scale;
        var chosen = massOf == null ? null : massOf(id);
        var resolvedMass = part.physicalMassKg;
        var mass = chosen ?? (resolvedMass == null ? baseMass : resolvedMass);
        if (!Math.isFinite(mass) || mass < 0) throw 'Assembly occurrence "$id" has an invalid mass';
        // Zero-mass visual/collision pieces are accounted for by a module lump.
        var tensor:Array<Float> = mass == 0.0 ? [for (_ in 0...9) 0.0] : rotated(AssemblyPartInertia.resolve(part,
          scale,
          mass,
          [0.0, 0.0, 0.0]).tensor,
          offset,
          1.0);
        masses[index].push({mass: mass,
          center: [center.x * scale, center.y * scale, center.z * scale], inertia: tensor});
        var component = [for (entry in definition.definitions) if (entry.id == occurrence.definition) entry][0];
        for (hull in materia.assembly.AssemblyPhysical.collisionPieces(id, component, part)) {
          var vertices:Array<Float> = [];
          for (vertex in 0...(hull.length / 3).toInt()) {
            var x = hull[vertex * 3], y = hull[vertex * 3 + 1], z = hull[vertex * 3 + 2];
            var point = AssemblyFrames.transformPoint(offset, x, y, z);
            vertices.push(point.x * scale);
            vertices.push(point.y * scale);
            vertices.push(point.z * scale);
          }
          var shape = new robotkit.model.CollisionShape(collisionkit.CollisionGeometry.Convex(vertices));
          shape.name = id;
          links[index].collisionShapes.push(shape);
        }
      }
    }
    for (index in 0...links.length) combine(links[index], masses[index]);
    function linkOf(id:String):Link {
      var index = linkIndexOfPart.get(id);
      if (index == null) {
        var bodyNames = [for (body in AssemblyBodies.of(definition)) if (body.occurrences.contains(id))
          '${body.id} (joint=${body.joint})'];
        var jointsList = ownedJoints;
        var ownerJoints = jointsList?.join(",") ?? "all";
        throw 'Assembly occurrence "$id" has no simulated link (free=${free.exists(id)}, '
          + 'selected joints=$ownerJoints, rigid bodies=${bodyNames.join("; ")})';
      }
      return links[index];
    }
    function offsetOf(id:String):AssemblyFrame {
      var offset = offsets.get(id);
      if (offset == null) {
        var bodyNames = [for (body in AssemblyBodies.of(definition)) if (body.occurrences.contains(id))
          '${body.id} (joint=${body.joint})'];
        var jointsList = ownedJoints;
        var ownerJoints = jointsList?.join(",") ?? "all";
        throw 'Assembly occurrence "$id" has no simulated link offset (free=${free.exists(id)}, '
          + 'selected joints=$ownerJoints, rigid bodies=${bodyNames.join("; ")})';
      }
      return offset;
    }
    var closures:Array<String> = [];
    var closureGeometry:Array<AssemblySimulationClosure> = [];
    for (edge in definition.joints) {
      if (edge.role == AssemblyJointRole.Closure) {
        if (ownedJoints != null) {
          var parentIncluded = linkIndexOfPart.exists(edge.parent), childIncluded = linkIndexOfPart.exists(edge.child);
          if (!parentIncluded && !childIncluded) continue;
          if (!parentIncluded || !childIncluded) throw 'Assembly closure "${edge.id}" crosses controllers';
        }
        // Fixed tree mounts are already collapsed into rigid links. A redundant
        // fixed assembly closure within that link remains an authored constraint,
        // but must not become an invalid physics constraint from a body to itself.
        var parentLink = linkOf(edge.parent).id, childLink = linkOf(edge.child).id;
        if (parentLink == childLink && edge.type == AssemblyJointType.Fixed) {
          var a = AssemblyFrames.compose(offsetOf(edge.parent),
            connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
          var b = AssemblyFrames.compose(offsetOf(edge.child),
            connector(definitions.get(occurrenceDefinition(definition, edge.child)), edge.childConnector));
          var dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
          var tolerance = edge.closureTolerance ?? 1e-6 / scale;
          var rotation = 1 - Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw);
          if (Math.sqrt(dx * dx + dy * dy + dz * dz) > tolerance
            || rotation > 1e-5) {
            throw 'Inconsistent rigid assembly closure "${edge.id}"';
          }
          continue;
        }
        closures.push(edge.id);
        var frame = AssemblyFrames.compose(offsetOf(edge.parent),
          connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
        var endpoint = AssemblyFrames.transformPoint(frame, edge.axis.x, edge.axis.y, edge.axis.z);
        closureGeometry.push({
          id: edge.id,
          parent: linkOf(edge.parent).id,
          child: linkOf(edge.child).id,
          type: edge.type,
          anchorParent: [frame.x * scale, frame.y * scale, frame.z * scale],
          axisParent: [endpoint.x - frame.x, endpoint.y - frame.y, endpoint.z - frame.z]
        });
        continue;
      }
      // Fixed joints hold parts inside one body; they are not joints of the robot.
      if (edge.type == AssemblyJointType.Fixed) continue;
      if (ownedJoints != null && !selected.exists(edge.id)) continue;
      var kind:JointType = switch (edge.type) {
        case AssemblyJointType.Revolute:
          JointType.Revolute;
        case AssemblyJointType.Continuous:
          JointType.Continuous;
        case AssemblyJointType.Prismatic:
          JointType.Prismatic;
        default:
          throw 'Unsupported assembly joint type "${edge.type}"';
      };
      var joint = model.addJoint(new Joint(edge.id, kind, linkOf(edge.parent), linkOf(edge.child)));
      joint.includePath = edge.includePath ?? "";
      joint.passive = edge.passive == true;
      // A force, so the same in N (N m) whatever the length unit.
      var bias = edge.biasForce;
      if (bias != null) joint.biasForce = bias;
      var stop = edge.stop;
      if (stop != null) {
        joint.limitTimeConstant = stop.timeConstantSec;
        joint.limitDampingRatio = stop.dampingRatio;
      }
      var parentFrame = AssemblyFrames.compose(offsetOf(edge.parent),
        connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
      var initial = placement.joint(edge.id);
      setFrame(joint,
        AssemblyFrames.compose(parentFrame, AssemblyFrames.axisMotion(edge.type, edge.axis, initial)),
        true,
        scale);
      setFrame(joint,
        AssemblyFrames.compose(offsetOf(edge.child),
        connector(definitions.get(occurrenceDefinition(definition, edge.child)), edge.childConnector)),
        false,
        scale);
      joint.axis = [edge.axis.x, edge.axis.y, edge.axis.z];
      var factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
      jointPlacements.set(edge.id, initial * factor);
      joint.limits = new JointLimits(edge.limits.lower == null ? -1e9 : (edge.limits.lower - initial) * factor,
        edge.limits.upper == null ? 1e9 : (edge.limits.upper - initial) * factor,
        edge.limits.velocity == null ? null : edge.limits.velocity * factor,
        edge.limits.effort);
      if (edge.limits.assumptions != null) joint.limits.assumptions = edge.limits.assumptions.copy();
      if (edge.limits.acceleration != null) joint.limits.maxAcceleration = edge.limits.acceleration * factor;
      if (edge.limits.jerk != null) joint.limits.setJerk(edge.limits.jerk.maximum * factor, edge.limits.jerk.source);
      joint.limits.rackingTolerance = edge.limits.rackingTolerance
        == null ? 0.0 : edge.limits.rackingTolerance * factor;
      joint.limits.overtravel = edge.limits.overtravel != null ? edge.limits.overtravel * factor
        : edge.type == AssemblyJointType.Prismatic ? DEFAULT_PRISMATIC_OVERTRAVEL : DEFAULT_ROTARY_OVERTRAVEL;
    }
    // A follower summing several couplings' terms has its placement taken off once, in its first.
    var offsetTargets = new Map<String, Bool>();
    if (definition.couplings != null) {
      for (coupling in definition.couplings) {
        if (ownedJoints != null) {
          if (!selected.exists(coupling.source) && !selected.exists(coupling.target)) continue;
          if (!selected.exists(coupling.source)
            || !selected.exists(coupling.target)) {
            throw 'Assembly coupling "${coupling.id}" crosses controllers';
          }
        }
        var leader:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        var follower:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (edge in definition.joints) {
          if (edge.id == coupling.source) leader = edge;
          if (edge.id == coupling.target) follower = edge;
        }
        if (leader == null || follower == null || leader.role == AssemblyJointRole.Closure
          || follower.role == AssemblyJointRole.Closure) {
          throw 'Assembly coupling "${coupling.id}" requires tree joints';
        }
        var leaderScale = leader.type == AssemblyJointType.Prismatic ? scale : 1.0;
        var followerScale = follower.type == AssemblyJointType.Prismatic ? scale : 1.0;
        var ratio = coupling.ratio * followerScale / leaderScale;
        var placed = offsetTargets.exists(coupling.target) ? 0.0 : placement.joint(coupling.target);
        offsetTargets.set(coupling.target, true);
        var offset = (coupling.ratio * placement.joint(coupling.source) + coupling.offset - placed) * followerScale;
        var added = model.addCoupling(new JointCoupling(coupling.id, coupling.source, coupling.target, ratio, offset));
        if (coupling.calibration != null) {
          added.calibration =
            materia.assembly.BeltCalibration.BeltCalibrations.copy(coupling.calibration,
            id -> id);
        }
        if (coupling.efficiency != null) added.efficiency = coupling.efficiency;
        // Stiffness and backlash are in the leader's units, which a sliding leader measures in assembly units.
        var stiffness = coupling.stiffness, backlash = coupling.backlash, drag = coupling.drag;
        if (stiffness != null) added.stiffness = stiffness / leaderScale;
        if (coupling.stiffnessLaw != null) {
          var raw = new materia.assembly.PositionStiffness(coupling.stiffnessLaw);
          var law = raw.scaled(leaderScale, id -> {
            for (joint in definition.joints) {
              if (joint.id
                == id) {
                return joint.type == AssemblyJointType.Prismatic ? scale : 1.0;
              }
            }
            throw 'Unknown stiffness coordinate "$id"';
          }, id -> placement.joint(id));
          added.setStiffnessLaw(law, model.joints);
        }
        if (coupling.dampingRatio != null) added.dampingRatio = coupling.dampingRatio;
        if (backlash != null) added.backlash = backlash * leaderScale;
        if (drag != null) added.drag = drag * followerScale;
        if (coupling.assumptions != null) added.assumptions = coupling.assumptions.copy();
        if (coupling.assumed != null) added.assumed = [for (label in coupling.assumed) label];
      }
    }
    if (definition.elasticNetworks != null) {
      for (network in definition.elasticNetworks) {
        if (ownedJoints != null) {
          var inside = 0, outside = 0;
          for (span in network.spans) {
            for (term in span.terms) {
              if (selected.exists(term.joint)) inside++;
              else outside++;
            }
          }
          if (inside == 0) continue;
          if (outside > 0) throw 'Elastic network "${network.id}" crosses controllers';
        }
        var spans:Array<robotkit.model.ElasticNetwork.ElasticSpan> = [];
        for (span in network.spans) {
          var terms:Array<robotkit.model.ElasticNetwork.ElasticTerm> = [];
          for (term in span.terms) {
            var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
            for (candidate in definition.joints) {
              if (candidate.id == term.joint) edge = candidate;
            }
            if (edge == null) throw 'Elastic network "${network.id}" references no simulated joint';
            var coordinateScale = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
            terms.push({joint: term.joint, coefficient: term.coefficient * scale / coordinateScale});
          }
          spans.push({stiffness: span.stiffness / scale, terms: terms});
        }
        var added = new robotkit.model.ElasticNetwork(network.id, network.couplings.copy(), spans);
        if (network.assumptions != null) added.assumptions = network.assumptions.copy();
        if (network.clearances != null) {
          for (clearance in network.clearances) {
            var coordinateScale = 1.0;
            for (edge in definition.joints) {
              if (edge.id == clearance.joint
                && edge.type == AssemblyJointType.Prismatic) {
                coordinateScale = scale;
              }
            }
            added.clearances.push({joint: clearance.joint, allowance: clearance.allowance * coordinateScale});
          }
        }
        added.validate(model.joints, model.couplings);
        model.elasticNetworks.push(added);
      }
    }
    // A motor on a joint: its effort and rate in robot units, and its rotor turning with the joint.
    if (definition.actuators != null) {
      for (actuator in definition.actuators) {
        if (ownedJoints != null && !selected.exists(actuator.joint)) continue;
        var driven:Null<Joint> = null;
        for (joint in model.joints) {
          if (joint.id == actuator.joint) driven = joint;
        }
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == actuator.joint) edge = candidate;
        }
        if (driven == null || edge == null) throw 'Assembly actuator "${actuator.id}" drives no simulated joint';
        // The actuator works in assembly units from the joint's zero; the robot joint is in SI
        // units from its initial placement: joint = (actuator - initial) * factor.
        var factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
        var initial = placement.joint(actuator.joint);
        // A gearbox turns the motor `gearRatio` times for one unit of the joint: the actuator coordinate is that much more.
        var gear = actuator.gearRatio ?? 1.0;
        var added = new Actuator(actuator.id,
          actuator.maxEffort,
          actuator.maxRate,
          Transmission.SimpleTransmission(driven.id, gear / factor, -initial * factor));
        var cylinder = actuator.cylinder;
        if (cylinder != null) {
          var retracted = cylinder.extendSign > 0.0 ? driven.limits.lower : driven.limits.upper;
          var fluid = ActuatorDrive.fromCylinderSpec(cylinder, scale, retracted);
          added.drive = fluid;
          var pneumatic = fluid.pneumatic();
          if (pneumatic != null && edge.stop == null && driven.limits.overtravel > 0.0) {
            driven.limitTimeConstant = pneumatic.limitTimeConstant(driven.child.mass, driven.limits.overtravel);
            driven.limitDampingRatio = 1.0;
          }
        }
        if (actuator.processVelocity != null)
          added.processVelocity = robotkit.model.ProcessVelocityDrive.fromSpec(actuator.processVelocity);
        if (actuator.gearEfficiency != null) added.efficiency = actuator.gearEfficiency;
        if (actuator.servoEncoderPlacement != null) added.servoEncoderPlacement = actuator.servoEncoderPlacement;
        if (actuator.gearStiffness != null) added.transmissionStiffness = actuator.gearStiffness / (factor * factor);
        if (actuator.assumed != null) added.assumed = [for (label in actuator.assumed) label];
        added.microsteps = actuator.microsteps;
        added.maxStepRate = actuator.maxStepRate;
        var steps = actuator.fullStepsPerRevolution;
        if (steps != null) added.fullStepsPerRevolution = steps;
        var inertia = actuator.rotorInertia ?? 0.0;
        // The drive's speeds are in the actuator's own units, like `maxRate`.
        var curve = actuator.torqueSpeed == null ? null : TorqueSpeedCurve.unflatten(actuator.torqueSpeed);
        var holding = actuator.holdingTorque;
        var rated = actuator.ratedTorque,
          peak = actuator.peakTorque,
          ratedSpeed = actuator.ratedSpeed,
          topSpeed = actuator.maxSpeed;
        if (actuator.drive == "stepper"
          && steps != null && curve != null && holding != null) {
          added.drive = new StepperDrive(steps,
            inertia,
            holding,
            curve);
        }
        else if (actuator.drive == "servo"
          && rated != null && peak != null && ratedSpeed != null && topSpeed != null) {
          added.drive = new ServoDrive(rated,
            peak,
            ratedSpeed,
            topSpeed,
            inertia,
            actuator.encoderCounts ?? 0.0,
            curve);
        }
        if (actuator.positionLoopRate != null) added.positionLoopRate = actuator.positionLoopRate;
        if (actuator.servoStiffness != null) added.servoStiffness = actuator.servoStiffness;
        if (actuator.servoDamping != null) added.servoDamping = actuator.servoDamping;
        if (actuator.servoBandwidthHz != null) added.servoBandwidthHz = actuator.servoBandwidthHz;
        if (actuator.servoDampingRatio != null) added.servoDampingRatio = actuator.servoDampingRatio;
        // The encoder that reads the motor is its own sensor; a servo that names one does not also hold a count.
        if (actuator.encoder != null) added.encoder = actuator.encoder;
        if (actuator.assumptions != null) added.assumptions = actuator.assumptions.copy();
        model.addActuator(added);
        if (actuator.brake != null) model.brakes.push(robotkit.model.Brake.fromSpec(actuator.joint, actuator.brake));
        if (actuator.rotorInertia != null)
          // The rotor turns `gear` times as fast as the joint, so its inertia at the joint is `gear` squared times as much.
          driven.armature += edge.type == AssemblyJointType.Prismatic ? 0.0 : actuator.rotorInertia * gear * gear;
      }
    }
    model.materializeLimits();
    // Encoders: sensors on joints. Counts per millimetre on a sliding joint, per revolution on a turning one.
    if (definition.encoders != null) {
      for (encoder in definition.encoders) {
        if (ownedJoints != null && !selected.exists(encoder.joint)) continue;
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == encoder.joint) edge = candidate;
        }
        var onJoint:Null<Joint> = null;
        for (joint in model.joints) {
          if (joint.id == encoder.joint) onJoint = joint;
        }
        if (edge == null || onJoint == null) throw 'Assembly encoder "${encoder.id}" reads no simulated joint';
        model.addEncoder(Encoder.fromAssemblySpec(encoder, edge.type == AssemblyJointType.Prismatic));
      }
    }
    if (definition.sensors != null) {
      for (sensor in definition.sensors) {
        if (ownedSensors != null && !selectedSensors.exists(sensor.id)) continue;
        // Assembly presence heads are cabinet inputs backed by the simulated
        // free-object volume source. Keep that source external to RobotKit's
        // bounded native sensor pool, just like wired cell digital inputs.
        // A robot zone is the same kind of cabinet input, backed by the robots' bodies.
        // A pressure switch is a cabinet input too, backed by the simulated fluid supply it watches.
        var runtimeKind = sensor.kind
          == "presence" ? "presence_input" : sensor.kind == "robot_zone"
          ? "zone_input" : sensor.kind == "pressure_switch"
          ? "pressure_input" : sensor.kind;
        var added = model.addSensor(new Sensor(sensor.id, runtimeKind, 0.0, sensor.id));
        added.role = sensor.role;
        if (sensor.kind == "brake_released") {
          if (sensor.joint == null) throw 'Brake contact "${sensor.id}" has no motor joint';
          added.joint = sensor.joint;
        } else if (sensor.kind == "pressure_switch") {
          if (sensor.occurrence == null || sensor.windowLower == null || sensor.hysteresis == null)
            throw 'Assembly pressure switch "${sensor.id}" has no supply, setpoint or hysteresis';
          added.supply = sensor.occurrence;
          added.windowLower = sensor.windowLower;
          added.hysteresis = sensor.hysteresis;
        } else if (sensor.kind == "joint_switch" || sensor.kind == "at_speed") {
          var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
          var driven:Null<Joint> = null;
          for (candidate in definition.joints) {
            if (candidate.id == sensor.joint) edge = candidate;
          }
          for (joint in model.joints) {
            if (joint.id == sensor.joint) driven = joint;
          }
          if (edge == null || driven == null) throw 'Assembly sensor "${sensor.id}" has no simulated joint';
          var factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
          var initial = placement.joint(edge.id);
          var windowLower = requiredFloat(sensor.windowLower, 'Assembly sensor "${sensor.id}" has no lower window');
          added.joint = edge.id;
          added.windowLower = sensor.kind == "at_speed" ? windowLower : (windowLower - initial) * factor;
          added.windowUpper = sensor.windowUpper == null ? 0.0 : (sensor.windowUpper - initial) * factor;
          added.hysteresis = sensor.hysteresis
            == null ? 0.0 : sensor.hysteresis * (sensor.kind == "at_speed" ? 1.0 : factor);
        } else if (sensor.kind == "presence" || sensor.kind == "robot_zone") {
          var sensorOccurrence = sensor.occurrence;
          var sensorConnector = sensor.connector;
          if (sensorOccurrence == null
            || sensorConnector == null) {
            throw 'Assembly presence sensor "${sensor.id}" has no connector or range';
          }
          var definitionId = occurrenceDefinition(definition, sensorOccurrence);
          var local = connector(definitions.get(definitionId), sensorConnector);
          var index = linkIndexOfPart.get(sensorOccurrence);
          var mounted:AssemblyFrame;
          if (index == null) {
            // Cell-fixed sensors can belong to the controller while their mounting geometry is
            // outside its moving tree (for example, a slot sensor on a shared infeed tray). Keep
            // that frame in the robot's fixed root, but never attach a sensor to a free or foreign
            // moving body: its pose would then be unrelated to the controller that reads it.
            var bodyId:Null<String> = null;
            var bodyJoint:Null<String> = null;
            for (body in AssemblyBodies.of(definition)) {
              if (body.occurrences.contains(sensorOccurrence)) {
                bodyId = body.id;
                bodyJoint = body.joint;
              }
            }
            if (bodyId == null) throw 'Assembly presence sensor "${sensor.id}" is mounted on no rigid body';
            if (free.exists(sensorOccurrence)
              || free.exists(bodyId)) {
              throw 'Assembly presence sensor "${sensor.id}" cannot be mounted on a free body';
            }
            if (bodyJoint != null) {
              if (ownedJoints != null && !selected.exists(bodyJoint))
                throw 'Assembly presence sensor "${sensor.id}" is mounted on a moving body owned by another controller';
              throw 'Assembly presence sensor "${sensor.id}" has no simulated link for its moving body';
            }
            var worldMount = AssemblyFrames.compose(placement.worldPose(sensorOccurrence), local);
            mounted = AssemblyFrames.compose(AssemblyFrames.inverse(rootFrame), worldMount);
            index = 0;
          } else {
            mounted = AssemblyFrames.compose(offsetOf(sensorOccurrence), local);
          }
          var frame = model.addFrame(new Frame(sensor.id, links[index], "frame/" + sensor.id));
          frame.position = [mounted.x * scale, mounted.y * scale, mounted.z * scale];
          frame.rotation = [mounted.qx, mounted.qy, mounted.qz, mounted.qw];
          added.frame = frame;
          var zone = sensor.zoneBoxes;
          if (sensor.kind == "robot_zone") {
            if (zone == null) throw 'Assembly robot zone "${sensor.id}" has no boxes';
            added.zoneBoxes = [for (value in zone) value * scale];
          } else {
            added.maxRange = requiredFloat(sensor.range,
              'Assembly presence sensor "${sensor.id}" has no connector or range') * scale;
          }
        }
      }
    }
    // Switch coordinates use the same placed zero as the monitored robot joint.
    if (definition.switches != null) {
      for (contact in definition.switches) {
        var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
        for (candidate in definition.joints) {
          if (candidate.id == contact.joint) edge = candidate;
        }
        if (edge == null || edge.type
          != AssemblyJointType.Prismatic) {
          throw 'Assembly switch "${contact.id}" requires a prismatic monitored joint';
        }
        var occurrence = [for (item in definition.occurrences) if (item.id == contact.part) item][0];
        if (occurrence == null) throw 'Assembly switch "${contact.id}" has no physical part';
        var component = definitions.get(occurrence.definition);
        var mount = AssemblyFrames.compose(offsetOf(contact.part), connector(component, contact.connector));
        var frame = model.addFrame(new Frame(contact.id + " switch mount", linkOf(contact.part)));
        frame.position = [mount.x * scale, mount.y * scale, mount.z * scale];
        frame.rotation = [mount.qx, mount.qy, mount.qz, mount.qw];
        var added = new robotkit.model.JointSwitch(contact.id,
          contact.joint,
          frame.id,
          contact.role,
          contact.side,
          (contact.trip - placement.joint(contact.joint)) * scale,
          contact.hysteresis * scale,
          contact.repeatability * scale,
          contact.seed,
          contact.driveJoint,
          contact.homeAfter,
          contact.limitOnceReferenced == true);
        model.addSwitch(added);
        var sensor = new Sensor(contact.id, "trip_switch", 0.0, contact.id);
        sensor.frame = frame;
        model.addSensor(sensor);
      }
    }
    // Preserve the physical flange and its owning include after fixed parts collapse into links.
    for (occurrence in definition.occurrences) {
      if (free.exists(occurrence.id)) continue;
      // Controller-scoped robot models can contain fixed environment anchors,
      // but they must not publish frames for a flange in another controller's
      // excluded moving tree.
      if (ownedJoints != null && !offsets.exists(occurrence.id)) continue;
      var component = definitions.get(occurrence.definition);
      if (component == null) throw "Missing assembly component definition";
      var flangeConnector = component.robotFlangeConnector;
      if (flangeConnector == null) continue;
      var mount = AssemblyFrames.compose(offsetOf(occurrence.id), connector(component, flangeConnector));
      var frame = model.addFrame(new Frame(occurrence.id + " robot flange", linkOf(occurrence.id)));
      frame.position = [mount.x * scale, mount.y * scale, mount.z * scale];
      frame.rotation = [mount.qx, mount.qy, mount.qz, mount.qw];
      frame.flangeIncludePath = occurrence.includePath ?? "";
    }
    if (mobileBase != null) {
      for (wheel in [mobileBase.leftWheel, mobileBase.rightWheel]) {
        if ([for (joint in model.joints) if (joint.id
          == wheel) joint].length != 1) {
          throw 'Mobile base wheel "$wheel" is not a moving joint of the assembly';
        }
      }
      profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential(mobileBase.leftWheel,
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
      partLinks: partLinks,
      closureIds: closures,
      closures: closureGeometry,
      jointPlacements: jointPlacements
    };
  }

  /** Candidate part pairs across a mechanical joint, derived from the kinematic tree.
   * `CollisionClearance` activates the smaller interface margin only for pairs within the
   * ordinary clearance at its planning reference. */
  public static function jointInterfaces(definition:AssemblyDefinition,
      model:RobotModel):Array<AssemblyJointInterface> {
    var hulls = shapes(model);
    var available = new Map<String, robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>();
    for (hull in hulls) available.set(hull.shape.name, hull);
    var result:Array<AssemblyJointInterface> = [];
    var seen = new Map<String, Bool>();
    var pneumatic = new Map<String, Bool>();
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
      var a = available.get(first), b = available.get(second);
      if (a == null || b == null || a.link == b.link) return;
      var parent = model.links[a.link].id, child = model.links[b.link].id;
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
      var rotary = joint.type == AssemblyJointType.Revolute || joint.type == AssemblyJointType.Continuous;
      var pneumaticSlide = joint.type == AssemblyJointType.Prismatic && pneumatic.exists(joint.id);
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
        var parentAccessories:Array<String> = [], childAccessories:Array<String> = [];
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
    var hullsByLink = new Map<Int, Array<robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape>>();
    for (hull in hulls) {
      var linkShapes = hullsByLink.get(hull.link);
      if (linkShapes == null) {
        linkShapes = [];
        hullsByLink.set(hull.link, linkShapes);
      }
      linkShapes.push(hull);
    }
    for (joint in model.joints) {
      var parent = model.links.indexOf(joint.parent), child = model.links.indexOf(joint.child);
      var parentParts = hullsByLink.get(parent), childParts = hullsByLink.get(child);
      if (parentParts == null || childParts == null) continue;
      for (first in parentParts) {
        for (second in childParts) add(first.shape.name, second.shape.name);
      }
    }
    return result;
  }

  /** Link-owned collision shapes, with their runtime link indices. */
  public static function shapes(model:RobotModel):Array<robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> return [for (link in 0
    ...model.links.length) for (shape in model.links[link].collisionShapes)
    new robotkit.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(link,
    shape)];

  /** A part's unit-density inertia, scaled by `factor` and turned into its link's axes. */
  static function rotated(inertia:Array<Float>, offset:AssemblyFrame, factor:Float):Array<Float> {
    var r = AssemblyFrames.toRotationMatrix(offset);
    var result = [for (_ in 0...9) 0.0];
    for (i in 0...3) {
      for (j in 0...3) {
        var sum = 0.0;
        for (k in 0...3) {
          for (l in 0...3) sum += r[i * 3 + k] * inertia[k * 3 + l] * r[j * 3 + l];
        }
        result[i * 3 + j] = sum * factor;
      }
    }
    return result;
  }

  /** Sets a link's mass properties from its parts', with the parallel-axis theorem. */
  static function combine(link:Link, pieces:Array<{mass:Float, center:Array<Float>, inertia:Array<Float>}>):Void {
    var mass = 0.0, center = [0.0, 0.0, 0.0];
    for (piece in pieces) {
      mass += piece.mass;
      for (axis in 0...3) center[axis] += piece.mass * piece.center[axis];
    }
    if (!(mass > 0.0)) throw 'Assembly body "${link.id}" needs a positive total mass';
    for (axis in 0...3) center[axis] /= mass;
    var inertia = [for (_ in 0...9) 0.0];
    for (piece in pieces) {
      var d = [for (axis in 0...3) piece.center[axis] - center[axis]];
      var squared = d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
      for (i in 0...3) {
        for (j in 0...3) {
          inertia[i * 3 + j] += piece.inertia[i * 3 + j] + piece.mass * ((i
            == j ? squared : 0.0) - d[i] * d[j]);
        }
      }
    }
    link.mass = mass;
    link.centerOfMass = center;
    link.inertiaTensor = inertia;
  }

  static function occurrenceDefinition(definition:AssemblyDefinition, id:String):String {
    for (occurrence in definition.occurrences) {
      if (occurrence.id == id) return occurrence.definition;
    }
    throw 'Unknown assembly occurrence "$id"';
  }

  static function requiredFloat(value:Null<Float>, message:String):Float {
    if (value == null) throw message;
    return value;
  }

  static function connector(component:Null<materia.assembly.AssemblyDefinition.AssemblyComponentDefinition>,
      name:String):AssemblyFrame {
    if (component == null) throw "Missing assembly component definition";
    for (item in component.connectors) {
      if (item.name == name) return item.frame;
    }
    throw 'Missing assembly connector "$name"';
  }

  static function setFrame(joint:Joint, frame:AssemblyFrame, parent:Bool, scale:Float):Void {
    var position = [frame.x * scale, frame.y * scale, frame.z * scale];
    var rotation = [frame.qx, frame.qy, frame.qz, frame.qw];
    if (parent) {
      joint.parentFramePosition = position;
      joint.parentFrameRotation = rotation;
    } else {
      joint.childFramePosition = position;
      joint.childFrameRotation = rotation;
    }
  }

  static function isPneumatic(cylinder:Null<materia.assembly.AssemblyDefinition.AssemblyCylinderDrive>):Bool {
    if (cylinder == null) return false;
    return switch cylinder.control {
      case Pneumatic(_, _, _): true;
      case Hydraulic(_, _, _, _): false;
    };
  }
}
