package materia.cad.modeling;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.kinematics.ClosureKind;
import materia.kinematics.JointKind;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicModelBuilder;
import materia.spatial.Vec3;

/**
 * A flattened `AssemblyDefinition` compiled into a `materia-kinematics` model.
 * Occurrences become bodies (roots placed at their initial pose), tree
 * joints become joints (`parent · parentConnector · motion · childConnector⁻¹`),
 * couplings become shared DOFs, every occurrence connector becomes a frame,
 * and closure joints become closures between their two connector frames.
 * Lengths stay in the definition's unit.
 */
class AssemblyKinematics {

  function new(public final model:KinematicModel) {}

  /**
   * `definition` must already be flattened (see `AssemblyDefinitionFlattener`). With `withMates`, its mates
   * become closures too (only the mate solver wants them: they place parts, so loop solves ignore them).
   */
  public static function compile(definition:AssemblyDefinition, withMates:Bool = false):AssemblyKinematics {
    final builder = KinematicModelBuilder();
    final components = Map<String, AssemblyComponentDefinition>();
    for (component in definition.definitions) components.set(component.id, component);
    final bodies = Map<String, Int>();
    for (occurrence in definition.occurrences) bodies.set(occurrence.id, builder.addBody(occurrence.id));

    final connectorFrames = Map<String, AssemblyFrame>();
    for (occurrence in definition.occurrences) {
      final component = components.get(occurrence.definition);
      if (component == null) throw 'Missing assembly component "${occurrence.definition}"';
      final body = bodyOf(bodies, occurrence.id);
      for (connector in component.connectors) {
        builder.addFrame(connectorKey(occurrence.id, connector.name), body,
          AssemblyFrames.toTransform(connector.frame));
        connectorFrames.set(connectorKey(occurrence.id, connector.name), connector.frame);
      }
    }

    final hasParent = Map<String, Bool>();
    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        hasParent.set(joint.child, true);
        final parentFrame = connectorFrames.get(connectorKey(joint.parent, joint.parentConnector));
        final childFrame = connectorFrames.get(connectorKey(joint.child, joint.childConnector));
        if (parentFrame == null) throw 'Missing assembly connector "${joint.parent}/${joint.parentConnector}"';
        if (childFrame == null) throw 'Missing assembly connector "${joint.child}/${joint.childConnector}"';
        final kind = switch joint.type {
          case AssemblyJointType.Fixed:
            JointKind.Fixed;
          case AssemblyJointType.Prismatic:
            JointKind.Prismatic;
          case AssemblyJointType.Revolute | AssemblyJointType.Continuous:
            JointKind.Revolute;
          default:
            throw 'Unsupported assembly joint type "${joint.type}"';
        };
        final axis = joint.axis == null ? null : Vec3(joint.axis.x, joint.axis.y, joint.axis.z);
        var lower:Null<Float> = null;
        var upper:Null<Float> = null;
        if (joint.limits != null) {
          lower = joint.limits.lower;
          upper = joint.limits.upper;
        }
        builder.addJoint(joint.id,
          kind,
          bodyOf(bodies, joint.parent),
          bodyOf(bodies, joint.child),
          AssemblyFrames.toTransform(parentFrame),
          AssemblyFrames.toTransform(childFrame).inverse(), {
            axis: axis,
            lower: lower,
            upper: upper,
            defaultValue: kind == JointKind.Fixed ? 0.0 : joint.defaultValue,
            continuous: joint.type == AssemblyJointType.Continuous
          });
      }
    }
    for (occurrence in definition.occurrences) {
      if (!hasParent.exists(occurrence.id)) {
        builder.setRootPose(bodyOf(bodies,
          occurrence.id),
          AssemblyFrames.toTransform(occurrence.initialPose));
      }
    }
    if (definition.couplings != null) {
      for (coupling in definition.couplings) {
        builder.couple(coupling.target,
          coupling.source,
          coupling.ratio,
          coupling.offset);
      }
    }

    for (joint in definition.joints) {
      if (joint.role == AssemblyJointRole.Closure) {
        final kind = switch joint.type {
          case AssemblyJointType.Fixed:
            ClosureKind.Fixed;
          case AssemblyJointType.Prismatic:
            ClosureKind.Prismatic;
          case AssemblyJointType.Revolute | AssemblyJointType.Continuous:
            ClosureKind.Revolute;
          case AssemblyJointType.Spherical:
            ClosureKind.Spherical;
          case AssemblyJointType.Cylindrical:
            ClosureKind.Cylindrical;
          case AssemblyJointType.Planar:
            ClosureKind.Planar;
          default:
            throw 'Unsupported assembly closure type "${joint.type}"';
        };
        final axis = joint.axis == null ? null : Vec3(joint.axis.x, joint.axis.y, joint.axis.z);
        builder.addClosure(joint.id,
          kind,
          frameIndexIn(builder, joint.parent, joint.parentConnector),
          frameIndexIn(builder, joint.child, joint.childConnector),
          axis,
          joint.closureTolerance);
      }
    }
    if (withMates && definition.mates != null) {
      for (mate in definition.mates) {
        final kind = switch mate.kind {
          case AssemblyMateKind.Coincident:
            ClosureKind.Spherical;
          case AssemblyMateKind.Coaxial:
            ClosureKind.Cylindrical;
          case AssemblyMateKind.Planar:
            ClosureKind.Planar;
          case AssemblyMateKind.Parallel:
            ClosureKind.Parallel;
          case AssemblyMateKind.Perpendicular:
            ClosureKind.Perpendicular;
          case AssemblyMateKind.Distance:
            ClosureKind.Distance;
          case AssemblyMateKind.Angle:
            ClosureKind.Angle;
          case AssemblyMateKind.Lock:
            ClosureKind.Fixed;
          default:
            throw 'Unsupported assembly mate kind "${mate.kind}"';
        };
        builder.addClosure(mate.id,
          kind,
          frameIndexIn(builder, mate.first, mate.firstConnector),
          frameIndexIn(builder, mate.second, mate.secondConnector),
          Vec3(mate.axis.x, mate.axis.y, mate.axis.z),
          null,
          mate.value ?? 0.0);
      }
    }
    return AssemblyKinematics(builder.build());
  }

  public function body(occurrenceId:String):Int {
    final index = model.bodyIndex(occurrenceId);
    if (index < 0) throw 'Missing assembly occurrence "$occurrenceId"';
    return index;
  }

  public function connectorFrame(occurrenceId:String, connector:String):Int {
    final index = model.frameIndex(connectorKey(occurrenceId, connector));
    if (index < 0) throw 'Missing assembly connector "$occurrenceId/$connector"';
    return index;
  }

  /** Frame ID of an occurrence connector; the unit separator cannot appear in either authored name. */
  static function connectorKey(occurrence:String,
      connector:String):String return occurrence + String.fromCharCode(31) + connector;

  static function frameIndexIn(builder:KinematicModelBuilder, occurrence:String, connector:String):Int {
    final index = builder.frameIndex(connectorKey(occurrence, connector));
    if (index < 0) throw 'Missing assembly connector "$occurrence/$connector"';
    return index;
  }

  static function bodyOf(bodies:Map<String, Int>, id:String):Int {
    final body = bodies.get(id);
    if (body == null) throw 'Missing assembly occurrence "$id"';
    return body;
  }
}
