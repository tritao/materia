package machinekit.assembly;

import cadkit.modeling.AssemblyState;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.project.SceneArtifact.SceneArtifactData;

/** Startup-only projection of a finished design into independently simulated
 * parts. Preserves solved world poses; never moves bodies in a live simulation.
 */
class AssemblyStaging {
  public static function freeAtCurrentPose(scene:SceneArtifactData,ids:Array<String>):Void {
    var definition=scene.assemblyDefinition,previous=scene.assemblyState;
    if (definition==null || previous==null) throw "Assembly staging needs its authored assembly and solved state";
    var flat=AssemblyDefinitionFlattener.flatten(definition),state=new AssemblyState(flat,previous);
    var freed:Map<String,Bool> = [];
    var poses:Map<String,materia.assembly.AssemblyRecord.AssemblyFrame> = [];
    for (part in flat.occurrences) poses.set(part.id,state.worldPose(part.id));
    for (id in ids) {
      if (freed.exists(id) || [for (part in flat.occurrences) if (part.id==id) part].length!=1)
        throw 'Staging needs a distinct existing occurrence "$id"';
      for (joint in flat.joints) if ((joint.parent==id || joint.child==id) && joint.type!=AssemblyJointType.Fixed)
        throw 'Cannot free "$id" while it owns moving joint "${joint.id}"';
      freed.set(id,true);
    }
    flat.joints=[for (joint in flat.joints) if (!freed.exists(joint.parent) && !freed.exists(joint.child)) joint];
    if (flat.mates!=null) flat.mates=[for (mate in flat.mates) if (!freed.exists(mate.first) && !freed.exists(mate.second)) mate];
    var execution=new AssemblyState(flat),joints:Map<String,Bool> = [];
    for (joint in flat.joints) joints.set(joint.id,true);
    for (coordinate in state.record().jointCoordinates) if (joints.exists(coordinate.joint)) execution.setJoint(coordinate.joint,coordinate.value);
    var roots=materia.assembly.AssemblyDefinitionCodec.rootOccurrences(flat);
    for (part in flat.occurrences) if (roots.exists(part.id)) execution.setRootPose(part.id,poses.get(part.id));
    scene.assemblyDefinition=flat;scene.assemblyState=execution.record();
  }
}
