package materia.machine.tooling;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The tooling package's component recipes and catalogue classification. */
class ToolingComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, ToolingPanel.recipeType(), "Casting tooling", ComponentKind.Generic);
    add(registry, ToolingBlock.recipeType(), "Casting tooling", ComponentKind.Generic);
    add(registry, ToolingVolume.recipeType(), "Casting tooling", ComponentKind.Generic);
    add(registry, ToolingPin.recipeType(), "Casting tooling", ComponentKind.Generic);
    add(registry, ToolingSourceCasting.recipeType(), "Casting tooling", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all tooling recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all tooling recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
