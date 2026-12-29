package materia.project;

import materia.project.SceneArtifact.SceneArtifactData;

/**
 * Taking occurrences out of a scene as one operation. A scene's assembly, its state, its parts and its project data (part
 * histories, source steps, navigation) all name occurrences, so removing one from only some of them leaves the rest
 * pointing at nothing.
 */
class SceneOccurrences {
  /**
   * `scene` without its top-level occurrences `ids`: the occurrences, the joints, mates and exposed connectors that name
   * them, their root poses and joint coordinates, their histories, source steps and navigation, and the definitions and
   * parts no remaining occurrence uses. Anything else that still names one (an actuator, a sensor, a coupling) is left for
   * the scene's validation to report.
   */
  public static function remove(scene:SceneArtifactData, ids:Array<String>):SceneArtifactData {
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Removing occurrences needs the scene's assembly";
    final gone = Map<String, Bool>();
    for (id in ids) {
      if (definition.occurrences.count(item -> item.id == id) != 1) throw 'The scene has no occurrence $id';
      gone.set(id, true);
    }
    final occurrences = [for (item in definition.occurrences) if (!gone.exists(item.id)) item];
    final joints = Map<String, Bool>();
    for (joint in definition.joints) {
      if (gone.exists(joint.parent) || gone.exists(joint.child)) {
        joints.set(joint.id,
          true);
      }
    }
    final keptJoints = [for (joint in definition.joints) if (!joints.exists(joint.id)) joint];
    final mates = definition.mates;
    final keptMates = mates == null ? null
      : [for (mate in mates) if (!gone.exists(mate.first) && !gone.exists(mate.second)) mate];
    final exposed = definition.exposedConnectors;
    final keptExposed = exposed == null ? null : [for (item in exposed) if (!gone.exists(item.occurrence)) item];
    final used = Map<String, Bool>();
    for (item in occurrences) used.set(item.definition, true);
    final assemblies = definition.assemblies;
    if (assemblies != null) {
      for (assembly in assemblies) {
        for (item in assembly.occurrences) {
          used.set(item.definition,
            true);
        }
      }
    }
    final keptDefinitions = [for (item in definition.definitions) if (used.exists(item.id)) item];
    final keptParts = [for (part in scene.parts) if (used.exists(part.id)) part];
    final nextDefinition:materia.assembly.AssemblyDefinition = {
      schemaVersion: definition.schemaVersion,
      id: definition.id,
      lengthUnit: definition.lengthUnit,
      definitions: keptDefinitions,
      occurrences: occurrences,
      joints: keptJoints,
      couplings: definition.couplings,
      assemblies: definition.assemblies,
      exposedConnectors: keptExposed,
      mates: keptMates,
      actuators: definition.actuators,
      encoders: definition.encoders,
      elasticNetworks: definition.elasticNetworks,
      sensors: definition.sensors,
      switches: definition.switches
    };
    final state = scene.assemblyState;
    final nextState:Null<materia.assembly.AssemblyDefinition.AssemblyStateRecord> = state == null ? null : {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      rootPoses: [for (root in state.rootPoses) if (!gone.exists(root.occurrence)) root],
      jointCoordinates: [for (coordinate in state.jointCoordinates) if (!joints.exists(coordinate.joint)) coordinate]
    };
    final project = scene.project;
    final nextProject:Null<materia.project.SceneArtifact.SceneArtifactProject> = project == null ? null : {
      sources: project.sources == null ? null : {
        features: [for (feature in project.sources.features) if (!gone.exists(feature.occurrence)) feature],
        members: [for (member in project.sources.members) if (!gone.exists(member.occurrence)) member]
      },
      histories: project.histories == null ? null
        : [for (history in project.histories) if (!gone.exists(history.occurrence)) history],
      navigation: project.navigation == null ? null
        : [for (item in project.navigation) if (!gone.exists(item.occurrence)) item],
      variant: project.variant,
      dynamicParts: project.dynamicParts,
      motions: project.motions
    };
    return {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: keptParts,
      assemblyDefinition: nextDefinition,
      assemblyState: nextState,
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
      project: nextProject,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
  }
}
