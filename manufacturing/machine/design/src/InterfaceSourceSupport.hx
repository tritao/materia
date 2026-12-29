package materia.machine.design;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.machine.component.MachineComponent;

/** One reference resolver for design diagnostics and detached tooling snapshots. */
class InterfaceSourceSupport {
  public static function precision(members:Map<String, MachineComponent>,
      partId:String,
      interfaceId:String,
      definitionId:String):materia.casting.InterfaceRequirement {
    final component = members.get(partId);
    if (component == null) throw "Unknown relationship component: " + partId;
    final interfaces = DesignInterfaces.of(component);
    if (interfaces == null) throw "Relationship component has no design interfaces: " + partId;
    final matches = interfaces.precisionRequirements().filter(requirement -> requirement.id == interfaceId);
    if (matches.length != 1) throw "Unknown relationship precision interface: " + partId + "/" + interfaceId;
    if (!matches[0].relationshipIds.contains(definitionId)) {
      throw "Source interface omits participating relationship: "
        + partId + "/" + interfaceId + ": " + definitionId;
    }
    return matches[0];
  }

  public static function axis(definition:AssemblyDefinition, id:String):KinematicJoint {
    final joints = definition.joints.filter(joint -> joint.id == id);
    if (joints.length != 1) throw "Unknown relationship machine axis: " + id;
    final kind = joints[0].type;
    if (kind != AssemblyDefinition.AssemblyJointType.Revolute
      && kind != AssemblyDefinition.AssemblyJointType.Continuous
      && kind != AssemblyDefinition.AssemblyJointType.Prismatic) {
      throw "Relationship axis needs a single directed joint: " + id;
    }
    return joints[0];
  }
}
