package app;

import app.blueprint.GeneratedAssemblyScene;
import app.project.ProjectArtifactLoader;
import machinekit.testing.MobileWelderPreviewFixture;
import machinekit.testing.RobotWelderPreviewFixture;
import projectkit.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process fixed and mobile robot welding scene fixtures for app/MuJoCo tests. */
class RobotWelderSceneFixture {
  static function loadBytes(bytes:Bytes):GeneratedAssemblyScene
    return new ProjectArtifactLoader(PreparedSceneCaches.current()).load(bytes);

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
