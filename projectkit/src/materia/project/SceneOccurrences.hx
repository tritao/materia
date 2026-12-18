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
  public static function remove(scene:SceneArtifactData, ids:Array<String>):Void {
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Removing occurrences needs the scene's assembly";
    var gone = new Map<String, Bool>();
    for (id in ids) {
      if (definition.occurrences.filter(item -> item.id == id).length != 1) throw 'The scene has no occurrence $id';
      gone.set(id, true);
    }
    definition.occurrences = [for (item in definition.occurrences) if (!gone.exists(item.id)) item];
    var joints = new Map<String, Bool>();
    for (joint in definition.joints) if (gone.exists(joint.parent) || gone.exists(joint.child)) joints.set(joint.id,
      true);
    definition.joints = [for (joint in definition.joints) if (!joints.exists(joint.id)) joint];
    var mates = definition.mates;
    if (mates != null) definition.mates =
      [for (mate in mates) if (!gone.exists(mate.first) && !gone.exists(mate.second)) mate];
    var exposed = definition.exposedConnectors;
    if (exposed != null) definition.exposedConnectors = [for (item in exposed) if (!gone.exists(item.occurrence)) item];
    var used = new Map<String, Bool>();
    for (item in definition.occurrences) used.set(item.definition, true);
    var assemblies = definition.assemblies;
    if (assemblies != null) for (assembly in assemblies) for (item in assembly.occurrences) used.set(item.definition,
      true);
    definition.definitions = [for (item in definition.definitions) if (used.exists(item.id)) item];
    scene.parts = [for (part in scene.parts) if (used.exists(part.id)) part];
    var state = scene.assemblyState;
    if (state != null) {
      state.rootPoses = [for (root in state.rootPoses) if (!gone.exists(root.occurrence)) root];
      state.jointCoordinates =
        [for (coordinate in state.jointCoordinates) if (!joints.exists(coordinate.joint)) coordinate];
    }
    var project = scene.project;
    if (project == null) return;
    var histories = project.histories;
    if (histories != null) project.histories =
      [for (history in histories) if (!gone.exists(history.occurrence)) history];
    var sources = project.sources;
    if (sources != null) project.sources = {
      features: [for (feature in sources.features) if (!gone.exists(feature.occurrence)) feature],
      members: [for (member in sources.members) if (!gone.exists(member.occurrence)) member]
    };
    var navigation = project.navigation;
    if (navigation != null) project.navigation = [for (item in navigation) if (!gone.exists(item.occurrence)) item];
  }
}
