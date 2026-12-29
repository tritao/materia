package app;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.machine.testing.RobotWelderPreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process fixed and mobile robot welding scene fixtures for app/MuJoCo tests. */
class RobotWelderSceneFixture {
  static function loadBytes(bytes:Bytes):GeneratedAssemblyScene
    return ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);

  public static function loadCell():GeneratedAssemblyScene return loadBytes(RobotWelderPreviewFixture.cell());
  public static function loadSeam():GeneratedAssemblyScene return loadBytes(RobotWelderPreviewFixture.seamCell());
  public static function loadPost():GeneratedAssemblyScene return loadBytes(RobotWelderPreviewFixture.postCell());
  public static function loadWeave():GeneratedAssemblyScene return loadBytes(RobotWelderPreviewFixture.wovenCell());
  public static function loadMultipass():GeneratedAssemblyScene
    return loadBytes(RobotWelderPreviewFixture.multipassCell());

  public static function loadMobile():GeneratedAssemblyScene return loadBytes(MobileWelderPreviewFixture.cell());
  public static function loadMobileMission():GeneratedAssemblyScene
    return loadBytes(MobileWelderPreviewFixture.plannedCell());
  public static function loadMobileTracked():GeneratedAssemblyScene
    return loadBytes(MobileWelderPreviewFixture.trackedCell());
}
