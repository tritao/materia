package materia.machine.fluid.hydraulic;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** Hydraulic service component recipes and catalogue classification. */
class HydraulicComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, HydraulicCylinder.recipeType(), "Hydraulics", ComponentKind.Generic);
    add(registry, HydraulicSupply.recipeType(), "Hydraulics", ComponentKind.Generic);
    add(registry, HydraulicValve.recipeType(), "Hydraulics", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all hydraulic recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all hydraulic recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
