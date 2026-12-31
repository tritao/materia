package app;

import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.testing.RobotArmPreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process 6-axis robot arm scene fixture for app/MuJoCo tests. */
class RobotArmSceneFixture {
  public static function load():MachineScene {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions,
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
