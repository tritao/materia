package app;

import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.testing.MobileBasePreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process mobile base cell scene fixture for app/MuJoCo tests. */
class MobileBaseSceneFixture {
  public static function loadCell():MachineScene {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(MobileBasePreviewFixture.cell());
    var found = false;
    for (record in generated.objects) {
      if (record.id == "project:workpiece") {
        record.dynamicBody = true;
        found = true;
      }
    }
    if (!found) throw 'Mobile base cell fixture is missing dynamic part "workpiece"';
    return generated;
  }
}
