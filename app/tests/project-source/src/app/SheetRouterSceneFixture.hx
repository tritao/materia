package app;

import SheetRouterPreview;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;

/** In-process full-sheet CNC router scene fixtures for app/MuJoCo tests. */
class SheetRouterSceneFixture {
  public static function loadRouter():GeneratedAssemblyScene
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(SheetRouterPreview.router());

  public static function loadLongRouter():GeneratedAssemblyScene
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(SheetRouterPreview.longRouter());
}
