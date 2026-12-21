package machinekit.vision;

import machinekit.component.ComponentRegistry;

/** The vision package's component recipes. */
class VisionComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.register(FiducialMarker.recipeType());
    registry.register(CalibrationBoard.recipeType());
    registry.register(DepthCamera.recipeType());
    registry.register(CameraBracket.recipeType());
  }
}
