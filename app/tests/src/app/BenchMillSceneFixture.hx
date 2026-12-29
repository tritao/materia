package app;

import BenchMillPreview;
import DrillTapScene;
import MillProject;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process bench-mill and VMC scene fixtures for app/MuJoCo tests. */
class BenchMillSceneFixture {
  static function loadBytes(bytes:Bytes, ?variant:String):GeneratedAssemblyScene {
    final generated = ProjectArtifactLoader(SkipExtensions, PreparedSceneCaches.current()).load(bytes);
    if (variant != null) generated.projectVariant = variant;
    return generated;
  }

  public static function loadBench():GeneratedAssemblyScene return loadBytes(BenchMillPreview.mill(), "bench");

  public static function loadEnclosed():GeneratedAssemblyScene return loadBytes(BenchMillPreview.enclosed(),
    "enclosed");

  public static function loadSmall():GeneratedAssemblyScene return loadBytes(MillProject.small(), "small");

  public static function loadCompactVmc():GeneratedAssemblyScene return loadBytes(MillProject.large(), "compact-vmc");

  public static function loadDrillTap():GeneratedAssemblyScene return loadBytes(DrillTapScene.scene(), "drill-tap");
}
