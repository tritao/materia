package materia.machine.enclosure.cover;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The cover package's component recipes and catalogue classification. */
class CoverComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, WayCoverMount.recipeType(), "Cover mounts", ComponentKind.MachinePart);
    add(registry, WayCoverSection.recipeType(), "Way covers", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all cover recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all cover recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
