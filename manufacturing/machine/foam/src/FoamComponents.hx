package materia.machine.foam;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The hot-wire foam cutting package's component recipes and catalogue classification. */
class FoamComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, WireComb.recipeType(), "Hot wire", ComponentKind.Generic);
    add(registry, TensionSpring.recipeType(), "Hot wire", ComponentKind.Generic);
    add(registry, WireSupply.recipeType(), "Hot wire", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all foam-cutting recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all foam-cutting recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
