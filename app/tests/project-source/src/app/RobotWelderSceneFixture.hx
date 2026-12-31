package app;

import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.machine.testing.RobotWelderPreviewFixture;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process fixed and mobile robot welding scene fixtures for app/MuJoCo tests. */
class RobotWelderSceneFixture {
  static function loadBytes(bytes:Bytes):MachineScene
    return MachineArtifacts.artifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);

  public static function loadCell():MachineScene return loadBytes(RobotWelderPreviewFixture.cell());
  public static function loadSeam():MachineScene return loadBytes(RobotWelderPreviewFixture.seamCell());
  public static function loadPost():MachineScene return loadBytes(RobotWelderPreviewFixture.postCell());
  public static function loadWeave():MachineScene return loadBytes(RobotWelderPreviewFixture.wovenCell());
  public static function loadMultipass():MachineScene
    return loadBytes(RobotWelderPreviewFixture.multipassCell());

  public static function loadMobile():MachineScene return loadBytes(MobileWelderPreviewFixture.cell());
  public static function loadMobileMission():MachineScene
    return loadBytes(MobileWelderPreviewFixture.plannedCell());
  public static function loadMobileTracked():MachineScene
    return loadBytes(MobileWelderPreviewFixture.trackedCell());
}
