package app;

import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.testing.GantryPickerFixture;
import materia.machine.testing.GantryPickerPreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process Cartesian gantry picker scene fixture for app/MuJoCo and belt-display tests. */
class GantryPickerSceneFixture {
  public static function load(yaw:Bool = false):MachineScene {
    final bytes = yaw ? GantryPickerPreviewFixture.yawPicker() : GantryPickerPreviewFixture.picker();
    final generated = MachineArtifacts.artifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);
    for (index in 0...GantryPickerFixture.BOX_COUNT) {
      final expected = "project:box" + index;
      var found = false;
      for (record in generated.objects) {
        if (record.id == expected) {
          record.dynamicBody = true;
          found = true;
        }
      }
      if (!found) throw 'Gantry picker fixture is missing dynamic part "box$index"';
    }
    return generated;
  }
}
