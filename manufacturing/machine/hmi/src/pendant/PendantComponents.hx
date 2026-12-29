package materia.machine.hmi.pendant;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The pendant package's component recipes and catalogue classification. */
class PendantComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, PendantCasePlate.recipeType(), "Panels", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all pendant recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all pendant recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
