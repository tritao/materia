package app;

import BendingCellPreview;
import BendingControllers;
import BendingHandlingPreview;
import BendingStockPreview;
import PressBrakePreview;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import materia.machine.ui.SceneArtifactValidators;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process press-brake and robotic bending-cell scene fixtures for app/MuJoCo tests. */
class PressBrakeSceneFixture {
  static function loadBytes(bytes:Bytes):GeneratedAssemblyScene
    return ProjectArtifactLoader(ValidateExtensions(SceneArtifactValidators.all()),
      PreparedSceneCaches.current()).load(bytes);

  public static function loadPressBrake():GeneratedAssemblyScene return loadBytes(PressBrakePreview.pressBrake());

  public static function loadControllers():GeneratedAssemblyScene return loadBytes(BendingControllers.preview());

  public static function loadStock():GeneratedAssemblyScene return loadBytes(BendingStockPreview.preview());

  public static function loadHandling():GeneratedAssemblyScene return loadBytes(BendingHandlingPreview.preview());

  public static function loadCell(?job:String):GeneratedAssemblyScene {
    final bytes = switch (job) {
      case null | "p1": BendingCellPreview.preview();
      case "p2": BendingCellPreview.p2();
      case "p3": BendingCellPreview.p3();
      case "p4": BendingCellPreview.p4();
      case "p1-clamp-regrip": BendingCellPreview.clampRegrip();
      default: throw 'Unknown press-brake cell job "$job"';
    };
    return loadBytes(bytes);
  }
}
