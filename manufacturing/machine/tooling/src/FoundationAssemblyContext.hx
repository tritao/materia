package materia.machine.tooling;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineComponent;
import materia.machine.design.DesignInterfaces;
import materia.machine.design.InterfaceSourceSupport;
import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingInterfaceContext;
import materia.casting.CastingInterfaceContext.CastingInterfaceContexts;
import materia.casting.CastingInterfaceContext.InterfaceContextSource;
import materia.casting.InterfaceRelationship.InterfaceRelationships;

/** Explicit instance bindings preserve source ownership across assembly nesting.
 * This copies declared interface/axis facts, not casting strategies or tolerances.
 */
class FoundationAssemblyContext {
  public static function snapshot(assembly:MachineAssembly,
      bodyMember:String,
      inserts:Array<{id:String, member:String}>):CastingInterfaceContext {
    materia.casting.CastingRecordCodec.referencePath(bodyMember);
    if (inserts == null) throw "Interface context needs explicit insert bindings";
    final parts:Map<String, MachineComponent> = [];
    for (part in assembly.components()) parts.set(part.id, part.component);
    final body = parts.get(bodyMember);
    if (body == null || !(body is materia.machine.structural.MineralCasting)) {
      throw "Interface context body binding needs a source casting: "
        + bodyMember;
    }
    final local:Map<String, Bool> = [bodyMember => true];
    for (binding in inserts) {
      final part = parts.get(binding.member);
      if (part == null
        || !(part is materia.machine.structural.CastInsert)) {
        throw "Interface context insert binding needs a source insert: "
          + binding.member;
      }
      local.set(binding.member, true);
    }
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final definition = model.definition("casting-interface-context"), state = AssemblyState(definition);
    state.forwardKinematics();
    final worldToFoundation = F.inverse(state.worldPose(bodyMember));
    final sources:Map<String, InterfaceContextSource> = [];
    for (partId in local.keys()) {
      final part = parts.get(partId);
      if (part == null) continue;
      final interfaces = DesignInterfaces.of(part);
      if (interfaces != null) {
        for (requirement in interfaces.precisionRequirements()) {
          final source:InterfaceContextSource = Precision(partId,
            requirement,
            F.compose(worldToFoundation, state.worldPose(partId)));
          sources.set(CastingInterfaceContexts.sourceKey(source), source);
        }
      }
    }
    final relationships:Array<{id:String, relationship:materia.casting.InterfaceRelationship}> = [];
    final joints:Array<materia.casting.FoundationJointSources.FoundationJointOccurrence> = [];
    for (requirement in assembly.designRequirements()) {
      switch requirement {
        case FoundationConnection(id, joint):
          if (joint.lowerBody == bodyMember || joint.upperBody == bodyMember) joints.push({id: id, joint: joint});
        case InterfaceAlignment(id, relationship):
          var relevant = false;
          for (member in relationship.members) {
            if (member is ComponentInterface(part, _)) {
              if (local.exists(part)) relevant = true;
            }
          }
          if (!relevant) continue;
          final copy = InterfaceRelationships.copy([relationship])[0];
          relationships.push({id: id, relationship: copy});
          for (member in copy.members) {
            final source:InterfaceContextSource = switch member {
              case ComponentInterface(part, face):
                Precision(part,
                  InterfaceSourceSupport.precision(parts, part, face, copy.id),
                  F.compose(worldToFoundation, state.worldPose(part)));
              case MachineAxis(axis):
                final joint = InterfaceSourceSupport.axis(definition, axis);
                Axis(axis,
                  F.compose(worldToFoundation, state.worldConnector(joint.parent, joint.parentConnector)),
                  joint.axis);
            };
            sources.set(CastingInterfaceContexts.sourceKey(source), source);
          }
        default:
      }
    }
    final jointSources = materia.machine.structural.FoundationJointSourceSupport.capture(joints, parts, state,
      worldToFoundation);
    return CastingInterfaceContexts.copy({
      bodyMember: bodyMember,
      inserts: inserts,
      relationships: relationships,
      foundationJoints: joints,
      jointSources: jointSources,
      sources: [for (source in sources) source]
    });
  }
}
