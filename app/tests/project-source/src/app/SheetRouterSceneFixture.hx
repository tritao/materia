package app;

import SheetRouterPreview;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process full-sheet CNC router scene fixtures for app/MuJoCo tests. */
class SheetRouterSceneFixture {
  public static function loadRouter():MachineScene
    return MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(SheetRouterPreview.router());

  public static function loadLongRouter():MachineScene
    return MachineArtifacts.artifactLoader(SkipExtensions,
      PreparedSceneCaches.current()).load(SheetRouterPreview.longRouter());
}
