package materia.cadbridge;

import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.cadbridge.AssemblySimulationBridge.AssemblyPartLink;
import materia.cadbridge.AssemblySimulationBridge.AssemblySimulationClosure;
import materia.robot.model.Joint;
import materia.robot.model.JointCoupling;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;

/**
 * Lowers one flattened assembly into a robot model: rigid bodies to links, moving mates to joints and closures,
 * then couplings and elastic networks. It keeps where each part landed for the devices mounted on it afterwards.
 */
internal class AssemblySimulationLowering {
  public final links:Array<Link>;
  public final definitions = Map<String, materia.assembly.AssemblyDefinition.AssemblyComponentDefinition>();
  public final partLinks = Map<String, AssemblyPartLink>();
  public final offsets = Map<String, AssemblyFrame>();
  public final linkIndexOfPart = Map<String, Int>();
  public final jointPlacements = Map<String, Float>();
  /** The joints this controller owns, when `ownedJoints` scopes the model. */
  public final selected = Map<String, Bool>();
  public final closures:Array<String> = [];
  public final closureGeometry:Array<AssemblySimulationClosure> = [];

  public function new(public final definition:AssemblyDefinition, public final model:RobotModel,
      public final placement:AssemblyState, public final scale:Float, public final rootFrame:AssemblyFrame,
      public final free:Map<String, Bool>, public final ownedJoints:Null<Array<String>>) {
    if (ownedJoints != null) {
      for (id in ownedJoints) selected.set(id, true);
    }
    for (component in definition.definitions) definitions.set(component.id, component);
    links = [model.addLink(Link("assembly-root"))];
  }

  /** One link per simulated rigid body, with its parts' combined mass properties and collision hulls. */
  public function lowerBodies(artifact:AssemblyPhysicalData, massOf:Null<(String) -> Null<Float>>,
      floatingBase:Bool):Void {
    final parts = Map<String, AssemblyPhysicalPart>();
    for (part in artifact.parts) parts.set(part.id, part);
    // Mass, centre of mass (link frame, metres) and inertia (about that centre, link axes) of each
    // part, per link, combined once every part is placed.
    // A fixed world's synthetic anchor must not become ballast in a detached
    // tool. Its floating root gets its complete mass and inertia from CAD.
    final anchorMass = floatingBase ? 0.0 : 0.001;
    final anchorInertia = floatingBase ? 0.0 : 1e-6;
    final masses:Array<Array<{mass:Float, center:Array<Float>, inertia:Array<Float>}>> = [[{
      mass: anchorMass,
      center: [0.0, 0.0, 0.0],
      inertia: [anchorInertia, 0, 0, 0, anchorInertia, 0, 0, 0, anchorInertia]
    }]];
    for (body in AssemblyBodies.of(definition)) {
      if (free.exists(body.id)) continue;
      var environmentAnchor = false;
      if (ownedJoints != null) {
        if (body.joint != null && !selected.exists(body.joint)) continue;
        if (body.joint == null) {
          final occurrences = Map<String, Bool>();
          for (id in body.occurrences) occurrences.set(id, true);
          var attached = 0;
          var foreign = 0;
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
        links.push(model.addLink(Link(body.id)));
        masses.push([]);
        frame = placement.worldPose(body.id);
      }
      final toLink = AssemblyFrames.inverse(frame);
      for (id in body.occurrences) {
        final occurrence = [for (item in definition.occurrences) if (item.id == id) item][0];
        final part = parts.get(occurrence.definition);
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
        final offset = AssemblyFrames.compose(toLink, placement.worldPose(id));
        offsets.set(id, offset);
        linkIndexOfPart.set(id, index);
        if (environmentAnchor) continue;
        partLinks.set(id,
          {link: index, offset: AssemblyFrames.fromTransform(AssemblyFrames.toTransform(offset, scale))});
        final center = AssemblyFrames.transformPoint(offset,
          part.centerOfMass[0],
          part.centerOfMass[1],
          part.centerOfMass[2]);
        final baseMass = part.volume * part.density * scale * scale * scale;
        final chosen = massOf == null ? null : massOf(id);
        final resolvedMass = part.physicalMassKg;
        final mass = chosen ?? (if (resolvedMass == null) baseMass else resolvedMass);
        if (!Math.isFinite(mass) || mass < 0) throw 'Assembly occurrence "$id" has an invalid mass';
        // Zero-mass visual/collision pieces are accounted for by a module lump.
        final tensor:Array<Float> = mass == 0.0 ? [for (_ in 0...9) 0.0] : rotated(AssemblyPartInertia.resolve(part,
          scale,
          mass,
          [0.0, 0.0, 0.0]).tensor,
          offset,
          1.0);
        masses[index].push({mass: mass,
          center: [center.x * scale, center.y * scale, center.z * scale], inertia: tensor});
        final component = [for (entry in definition.definitions) if (entry.id == occurrence.definition) entry][0];
        for (hull in materia.assembly.AssemblyPhysical.collisionPieces(id, component, part)) {
          final vertices:Array<Float> = [];
          for (vertex in 0...(hull.length / 3).toInt()) {
            final x = hull[vertex * 3];
            final y = hull[vertex * 3 + 1];
            final z = hull[vertex * 3 + 2];
            final point = AssemblyFrames.transformPoint(offset, x, y, z);
            vertices.push(point.x * scale);
            vertices.push(point.y * scale);
            vertices.push(point.z * scale);
          }
          final shape = materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Convex(vertices));
          shape.name = id;
          links[index].collisionShapes.push(shape);
        }
      }
    }
    for (index in 0...links.length) combine(links[index], masses[index]);
  }

  public function linkOf(id:String):Link {
    final index = linkIndexOfPart.get(id);
    if (index == null) {
      final bodyNames = [for (body in AssemblyBodies.of(definition)) if (body.occurrences.contains(id))
        '${body.id} (joint=${body.joint})'];
      final jointsList = ownedJoints;
      final ownerJoints = jointsList?.join(",") ?? "all";
      throw 'Assembly occurrence "$id" has no simulated link (free=${free.exists(id)}, '
        + 'selected joints=$ownerJoints, rigid bodies=${bodyNames.join("; ")})';
    }
    return links[index];
  }
  public function offsetOf(id:String):AssemblyFrame {
    final offset = offsets.get(id);
    if (offset == null) {
      final bodyNames = [for (body in AssemblyBodies.of(definition)) if (body.occurrences.contains(id))
        '${body.id} (joint=${body.joint})'];
      final jointsList = ownedJoints;
      final ownerJoints = jointsList?.join(",") ?? "all";
      throw 'Assembly occurrence "$id" has no simulated link offset (free=${free.exists(id)}, '
        + 'selected joints=$ownerJoints, rigid bodies=${bodyNames.join("; ")})';
    }
    return offset;
  }

  /** Moving mates become joints; closures that survive rigid-body collapsing are kept as constraints. */
  public function lowerJoints():Void {
    for (edge in definition.joints) {
      if (edge.role == AssemblyJointRole.Closure) {
        if (ownedJoints != null) {
          final parentIncluded = linkIndexOfPart.exists(edge.parent);
          final childIncluded = linkIndexOfPart.exists(edge.child);
          if (!parentIncluded && !childIncluded) continue;
          if (!parentIncluded || !childIncluded) throw 'Assembly closure "${edge.id}" crosses controllers';
        }
        // Fixed tree mounts are already collapsed into rigid links. A redundant
        // fixed assembly closure within that link remains an authored constraint,
        // but must not become an invalid physics constraint from a body to itself.
        final parentLink = linkOf(edge.parent).id;
        final childLink = linkOf(edge.child).id;
        if (parentLink == childLink && edge.type == AssemblyJointType.Fixed) {
          final a = AssemblyFrames.compose(offsetOf(edge.parent),
            connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
          final b = AssemblyFrames.compose(offsetOf(edge.child),
            connector(definitions.get(occurrenceDefinition(definition, edge.child)), edge.childConnector));
          final dx = b.x - a.x;
          final dy = b.y - a.y;
          final dz = b.z - a.z;
          final tolerance = edge.closureTolerance ?? 1e-6 / scale;
          final rotation = 1 - Math.abs(a.qx * b.qx + a.qy * b.qy + a.qz * b.qz + a.qw * b.qw);
          if (Math.sqrt(dx * dx + dy * dy + dz * dz) > tolerance
            || rotation > 1e-5) {
            throw 'Inconsistent rigid assembly closure "${edge.id}"';
          }
          continue;
        }
        closures.push(edge.id);
        final frame = AssemblyFrames.compose(offsetOf(edge.parent),
          connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
        final endpoint = AssemblyFrames.transformPoint(frame, edge.axis.x, edge.axis.y, edge.axis.z);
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
      final kind:JointType = switch (edge.type) {
        case AssemblyJointType.Revolute:
          JointType.Revolute;
        case AssemblyJointType.Continuous:
          JointType.Continuous;
        case AssemblyJointType.Prismatic:
          JointType.Prismatic;
        default:
          throw 'Unsupported assembly joint type "${edge.type}"';
      };
      final joint = model.addJoint(Joint(edge.id, kind, linkOf(edge.parent), linkOf(edge.child)));
      joint.includePath = edge.includePath ?? "";
      joint.passive = edge.passive == true;
      // A force, so the same in N (N m) whatever the length unit.
      final bias = edge.biasForce;
      if (bias != null) joint.biasForce = bias;
      final stop = edge.stop;
      if (stop != null) {
        joint.limitTimeConstant = stop.timeConstantSec;
        joint.limitDampingRatio = stop.dampingRatio;
      }
      final parentFrame = AssemblyFrames.compose(offsetOf(edge.parent),
        connector(definitions.get(occurrenceDefinition(definition, edge.parent)), edge.parentConnector));
      final initial = placement.joint(edge.id);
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
      final factor = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
      jointPlacements.set(edge.id, initial * factor);
      joint.limits = JointLimits(edge.limits.lower == null ? -1e9 : (edge.limits.lower - initial) * factor,
        edge.limits.upper == null ? 1e9 : (edge.limits.upper - initial) * factor,
        edge.limits.velocity == null ? null : edge.limits.velocity * factor,
        edge.limits.effort);
      if (edge.limits.assumptions != null) joint.limits.assumptions = edge.limits.assumptions.copy();
      if (edge.limits.acceleration != null) joint.limits.maxAcceleration = edge.limits.acceleration * factor;
      if (edge.limits.jerk != null) joint.limits.setJerk(edge.limits.jerk.maximum * factor, edge.limits.jerk.source);
      joint.limits.rackingTolerance = edge.limits.rackingTolerance
        == null ? 0.0 : edge.limits.rackingTolerance * factor;
      joint.limits.overtravel = if (edge.limits.overtravel != null) edge.limits.overtravel * factor
        else if (edge.type == AssemblyJointType.Prismatic) AssemblySimulationBridge.DEFAULT_PRISMATIC_OVERTRAVEL
        else AssemblySimulationBridge.DEFAULT_ROTARY_OVERTRAVEL;
    }
  }

  public function lowerCouplings():Void {
    // A follower summing several couplings' terms has its placement taken off once, in its first.
    final offsetTargets = Map<String, Bool>();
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
        final leaderScale = leader.type == AssemblyJointType.Prismatic ? scale : 1.0;
        final followerScale = follower.type == AssemblyJointType.Prismatic ? scale : 1.0;
        final ratio = coupling.ratio * followerScale / leaderScale;
        final placed = offsetTargets.exists(coupling.target) ? 0.0 : placement.joint(coupling.target);
        offsetTargets.set(coupling.target, true);
        final offset = (coupling.ratio * placement.joint(coupling.source) + coupling.offset - placed) * followerScale;
        final added = model.addCoupling(JointCoupling(coupling.id, coupling.source, coupling.target, ratio, offset));
        if (coupling.calibration != null) {
          added.calibration =
            materia.assembly.BeltCalibration.BeltCalibrations.copy(coupling.calibration,
            id -> id);
        }
        if (coupling.efficiency != null) added.efficiency = coupling.efficiency;
        // Stiffness and backlash are in the leader's units, which a sliding leader measures in assembly units.
        final stiffness = coupling.stiffness;
        final backlash = coupling.backlash;
        final drag = coupling.drag;
        if (stiffness != null) added.stiffness = stiffness / leaderScale;
        if (coupling.stiffnessLaw != null) {
          final raw = materia.assembly.PositionStiffness(coupling.stiffnessLaw);
          final law = raw.scaled(leaderScale, id -> {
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
  }

  public function lowerElasticNetworks():Void {
    if (definition.elasticNetworks != null) {
      for (network in definition.elasticNetworks) {
        if (ownedJoints != null) {
          var inside = 0;
          var outside = 0;
          for (span in network.spans) {
            for (term in span.terms) {
              if (selected.exists(term.joint)) inside++;
              else outside++;
            }
          }
          if (inside == 0) continue;
          if (outside > 0) throw 'Elastic network "${network.id}" crosses controllers';
        }
        final spans:Array<materia.robot.model.ElasticNetwork.ElasticSpan> = [];
        for (span in network.spans) {
          final terms:Array<materia.robot.model.ElasticNetwork.ElasticTerm> = [];
          for (term in span.terms) {
            var edge:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
            for (candidate in definition.joints) {
              if (candidate.id == term.joint) edge = candidate;
            }
            if (edge == null) throw 'Elastic network "${network.id}" references no simulated joint';
            final coordinateScale = edge.type == AssemblyJointType.Prismatic ? scale : 1.0;
            terms.push({joint: term.joint, coefficient: term.coefficient * scale / coordinateScale});
          }
          spans.push({stiffness: span.stiffness / scale, terms: terms});
        }
        final added = materia.robot.model.ElasticNetwork(network.id, network.couplings.copy(), spans);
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
  }

  /** Select the robot's kinematic subgraph, retaining stationary surroundings in the source scene. */
  public static function selectRobot(definition:AssemblyDefinition, root:String):AssemblyDefinition {
    final prefix = root + "/";
    final inside = Map<String, Bool>();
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
    final selectedOccurrences =
      [for (occurrence in definition.occurrences) if (inside.exists(occurrence.id)) occurrence];
    final selectedJoints = [for (edge in definition.joints) if (inside.exists(edge.parent)) edge];
    final joints = Map<String, Bool>();
    for (edge in selectedJoints) joints.set(edge.id, true);
    var selectedCouplings:Null<Array<materia.assembly.AssemblyDefinition.AssemblyJointCoupling>> = null;
    final couplings = definition.couplings;
    if (couplings != null) {
      for (coupling in couplings) {
        if (joints.exists(coupling.source)
          != joints.exists(coupling.target)) {
          throw 'Coupling "${coupling.id}" crosses the mobile robot boundary';
        }
      }
      selectedCouplings = [for (coupling in couplings) if (joints.exists(coupling.source)) coupling];
    }
    final selectedActuators = definition.actuators == null ? null
      : [for (actuator in definition.actuators) if (joints.exists(actuator.joint)) actuator];
    final selectedEncoders = definition.encoders == null ? null
      : [for (encoder in definition.encoders) if (joints.exists(encoder.joint)) encoder];
    final selectedSensors = definition.sensors == null ? null
      : [for (sensor in definition.sensors) if ((sensor.joint != null
      && joints.exists(sensor.joint)) || (sensor.occurrence != null && inside.exists(sensor.occurrence))) sensor];
    var selectedElasticNetworks:Null<Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork>> = null;
    if (definition.elasticNetworks != null) {
      final selected:Array<materia.assembly.AssemblyDefinition.AssemblyElasticNetwork> = [];
      for (network in definition.elasticNetworks) {
        var contained = false;
        var external = false;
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

  /** A part's unit-density inertia, scaled by `factor` and turned into its link's axes. */
  static function rotated(inertia:Array<Float>, offset:AssemblyFrame, factor:Float):Array<Float> {
    final r = AssemblyFrames.toRotationMatrix(offset);
    final result = [for (_ in 0...9) 0.0];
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
    final inertia = [for (_ in 0...9) 0.0];
    for (piece in pieces) {
      final d = [for (axis in 0...3) piece.center[axis] - center[axis]];
      final squared = d[0] * d[0] + d[1] * d[1] + d[2] * d[2];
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

  public static function occurrenceDefinition(definition:AssemblyDefinition, id:String):String {
    for (occurrence in definition.occurrences) {
      if (occurrence.id == id) return occurrence.definition;
    }
    throw 'Unknown assembly occurrence "$id"';
  }

  public static function connector(component:Null<materia.assembly.AssemblyDefinition.AssemblyComponentDefinition>,
      name:String):AssemblyFrame {
    if (component == null) throw "Missing assembly component definition";
    for (item in component.connectors) {
      if (item.name == name) return item.frame;
    }
    throw 'Missing assembly connector "$name"';
  }

  static function setFrame(joint:Joint, frame:AssemblyFrame, parent:Bool, scale:Float):Void {
    final position = [frame.x * scale, frame.y * scale, frame.z * scale];
    final rotation = [frame.qx, frame.qy, frame.qz, frame.qw];
    if (parent) {
      joint.parentFramePosition = position;
      joint.parentFrameRotation = rotation;
    } else {
      joint.childFramePosition = position;
      joint.childFrameRotation = rotation;
    }
  }
}
