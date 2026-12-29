package materia.machine.pressbrake;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The press-brake package's component recipes and catalogue classification. */
class PressBrakeComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, ToolClamp.recipeType(), "Tooling", ComponentKind.Generic);
    add(registry, ToolSegment.recipeType(), "Tooling", ComponentKind.Generic);
    add(registry, GaugeFinger.recipeType(), "Backgauge", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all press-brake recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all press-brake recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
