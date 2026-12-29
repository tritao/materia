package app;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.machine.testing.RobotArmPreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process 6-axis robot arm scene fixture for app/MuJoCo tests. */
class RobotArmSceneFixture {
  public static function load():GeneratedAssemblyScene {
    final generated = ProjectArtifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(RobotArmPreviewFixture.arm());
    var found = false;
    for (record in generated.objects) {
      if (record.id == "project:workpiece") {
        record.dynamicBody = true;
        found = true;
      }
    }
    if (!found) throw 'Robot arm fixture is missing dynamic part "workpiece"';
    return generated;
  }
}
