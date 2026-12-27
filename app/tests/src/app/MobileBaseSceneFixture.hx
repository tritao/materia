package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import machinekit.testing.MobileBasePreviewFixture;
import projectkit.scene.PreparedSceneCaches;

/** In-process mobile base cell scene fixture for app/MuJoCo tests. */
class MobileBaseSceneFixture {
  public static function loadCell():GeneratedAssemblyScene {
    var generated = new ProjectArtifactLoader(PreparedSceneCaches.current()).load(MobileBasePreviewFixture.cell());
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
