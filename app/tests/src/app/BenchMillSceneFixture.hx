package app;

import BenchMillPreview;
import DrillTapScene;
import MillProject;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process bench-mill and VMC scene fixtures for app/MuJoCo tests. */
class BenchMillSceneFixture {
  static function loadBytes(bytes:Bytes, ?variant:String):MachineScene {
    final generated = MachineArtifacts.artifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);
    if (variant != null) generated.projectVariant = variant;
    return generated;
  }

  public static function loadBench():MachineScene return loadBytes(BenchMillPreview.mill(), "bench");

  public static function loadEnclosed():MachineScene return loadBytes(BenchMillPreview.enclosed(),
    "enclosed");

  public static function loadSmall():MachineScene return loadBytes(MillProject.small(), "small");

  public static function loadCompactVmc():MachineScene return loadBytes(MillProject.large(), "compact-vmc");

  public static function loadDrillTap():MachineScene return loadBytes(DrillTapScene.scene(), "drill-tap");
}
