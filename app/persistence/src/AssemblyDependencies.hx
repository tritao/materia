package app.persistence;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;

/** Checks the tree joints a project treats as dependent coordinates of its closed loops. */
class AssemblyDependencies {
  public static function validate(definition:Null<AssemblyDefinition>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds == null) throw "Assembly dependent-joint list is required";
    if (dependentJointIds.length == 0) return;
    if (definition == null) throw "Assembly dependent joints need a matching assembly definition";
    validateJoints(definition.joints, dependentJointIds);
  }

  static function validateJoints(available:Array<KinematicJoint>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds.length == 0) return;
    if (dependentJointIds.length > available.length)
      throw "Assembly dependent joints need a matching assembly definition";
    final joints = Map<String, KinematicJoint>();
    var hasClosure = false;
    for (joint in available) {
      joints.set(joint.id, joint);
      if (joint.role == AssemblyJointRole.Closure) hasClosure = true;
    }
    if (!hasClosure) throw "Assembly dependent joints require at least one closure";
    final seen = Map<String, Bool>();
    for (id in dependentJointIds) {
      final joint = joints.get(id);
      if (joint == null
        || seen.exists(id) || joint.role != AssemblyJointRole.Tree
        || !AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
        throw 'Assembly dependent joint "$id" is missing, duplicated, or not a movable tree joint';
      }
      seen.set(id, true);
    }
  }
}
