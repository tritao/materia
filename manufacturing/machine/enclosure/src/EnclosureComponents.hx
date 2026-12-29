package materia.machine.enclosure;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The enclosure package's component recipes and catalogue classification. */
class EnclosureComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, EnclosurePanel.recipeType(), "Panels", ComponentKind.Generic);
    add(registry, EnclosureCutPanel.cutRecipeType(), "Panels", ComponentKind.Generic);
    add(registry, TrayClamp.recipeType(), "Fixings", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all enclosure recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all enclosure recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
