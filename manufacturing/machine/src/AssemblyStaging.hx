package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.cad.modeling.AssemblyState;
import materia.project.SceneArtifact.SceneArtifactData;

/**
 * Startup-only projection of a finished design into independently simulated
 * parts. Preserves solved world poses; never moves bodies in a live simulation.
 */
class AssemblyStaging {
  public static function freeAtCurrentPose(scene:SceneArtifactData,
      ids:Array<String>,
      preserveChildren:Bool = false):SceneArtifactData {
    final definition = scene.assemblyDefinition;
    final previous = scene.assemblyState;
    if (definition == null || previous == null) throw "Assembly staging needs its authored assembly and solved state";
    var flat = AssemblyDefinitionFlattener.flatten(definition);
    final state = AssemblyState(flat, previous);
    final freed:Map<String, Bool> = [];
    final poses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = [];
    for (part in flat.occurrences) poses.set(part.id, state.worldPose(part.id));
    for (id in ids) {
      if (freed.exists(id) || [for (part in flat.occurrences) if (part.id == id) part].length != 1)
        throw 'Staging needs a distinct existing occurrence "$id"';
      for (joint in flat.joints) {
        if ((joint.parent == id || joint.child == id)
          && joint.type != AssemblyJointType.Fixed) {
          throw 'Cannot free "$id" while it owns moving joint "${joint.id}"';
        }
      }
      freed.set(id, true);
    }
    // A populated subassembly may be freed from its parent while retaining
    // its fixed children. The original independent-part mode still severs
    // both sides, as needed when staging loose screws/modules.
    final nextJoints = [for (joint in flat.joints)
      if (!freed.exists(joint.child) && (preserveChildren || !freed.exists(joint.parent))) joint];
    final existingMates = flat.mates;
    final nextMates = existingMates == null ? null : [for (mate in existingMates)
      if ((!freed.exists(mate.first) && !freed.exists(mate.second))
      || (preserveChildren && [for (joint in nextJoints)
      if ((joint.parent == mate.first && joint.child == mate.second)
      || (joint.parent == mate.second && joint.child == mate.first)) joint].length > 0)) mate];
    flat = {
      schemaVersion: flat.schemaVersion,
      id: flat.id,
      lengthUnit: flat.lengthUnit,
      definitions: flat.definitions,
      occurrences: flat.occurrences,
      joints: nextJoints,
      couplings: flat.couplings,
      assemblies: flat.assemblies,
      exposedConnectors: flat.exposedConnectors,
      mates: nextMates,
      actuators: flat.actuators,
      encoders: flat.encoders,
      elasticNetworks: flat.elasticNetworks,
      sensors: flat.sensors,
      switches: flat.switches
    };
    final execution = AssemblyState(flat);
    final joints:Map<String, Bool> = [];
    for (joint in flat.joints) joints.set(joint.id, true);
    for (coordinate in state.record().jointCoordinates) {
      if (joints.exists(coordinate.joint))
        execution.setJoint(coordinate.joint, coordinate.value);
    }
    final roots = materia.assembly.AssemblyDefinitionCodec.rootOccurrences(flat);
    for (part in flat.occurrences) {
      if (roots.exists(part.id)) {
        final pose = poses.get(part.id);
        if (pose != null) execution.setRootPose(part.id, pose);
      }
    }
    return {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: flat,
      assemblyState: execution.record(),
      presentation: scene.presentation,
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
  }
}
