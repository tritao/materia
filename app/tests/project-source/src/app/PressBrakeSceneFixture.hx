package app;

import BendingCellPreview;
import BendingControllers;
import BendingHandlingPreview;
import BendingStockPreview;
import PressBrakePreview;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.project.scene.PreparedSceneCaches;
import std.bytes.Bytes;

/** In-process press-brake and robotic bending-cell scene fixtures for app/MuJoCo tests. */
class PressBrakeSceneFixture {
  static function loadBytes(bytes:Bytes):MachineScene
    return MachineArtifacts.artifactLoader(SceneArtifactValidators.validation(),
      PreparedSceneCaches.current()).load(bytes);

  public static function loadPressBrake():MachineScene return loadBytes(PressBrakePreview.pressBrake());

  public static function loadControllers():MachineScene return loadBytes(BendingControllers.preview());

  public static function loadStock():MachineScene return loadBytes(BendingStockPreview.preview());

  public static function loadHandling():MachineScene return loadBytes(BendingHandlingPreview.preview());

  public static function loadCell(?job:String):MachineScene {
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
