package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import machinekit.testing.RobotArmPreviewFixture;
import projectkit.scene.PreparedSceneCaches;

/** In-process 6-axis robot arm scene fixture for app/MuJoCo tests. */
class RobotArmSceneFixture {
  public static function load():GeneratedAssemblyScene {
    var generated = new ProjectArtifactLoader(PreparedSceneCaches.current()).load(RobotArmPreviewFixture.arm());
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
