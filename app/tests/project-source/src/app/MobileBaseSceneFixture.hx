package app;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.machine.testing.MobileBasePreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process mobile base cell scene fixture for app/MuJoCo tests. */
class MobileBaseSceneFixture {
  public static function loadCell():GeneratedAssemblyScene {
    final generated = ProjectArtifactLoader(SkipExtensions,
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
