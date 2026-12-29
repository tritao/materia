package materia.machine.control.vision;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The vision package's component recipes and catalogue classification. */
class VisionComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, FiducialMarker.recipeType(), "Vision and calibration", ComponentKind.Generic);
    add(registry, CalibrationBoard.recipeType(), "Vision and calibration", ComponentKind.Generic);
    add(registry, DepthCamera.recipeType(), "Vision and calibration", ComponentKind.Generic);
    add(registry, CameraBracket.recipeType(), "Vision and calibration", ComponentKind.MachinePart);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all vision recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all vision recipes are registered in `MachineKitComponents.defaultRegistry()`. */
  public static function registerDefault():ComponentRegistry {
    final result = MachineKitComponents.defaultRegistry();
    register(result);
    return result;
  }

  static function add(registry:ComponentRegistry, type:ComponentType, category:String, kind:ComponentKind):Void {
    registry.include(type);
    registry.classify(type.id, category, kind);
  }
}
