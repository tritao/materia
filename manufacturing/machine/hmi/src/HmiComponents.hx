package materia.machine.hmi;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The HMI package's component recipes and catalogue classification. */
class HmiComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, HandWheel.recipeType(), "Operator controls", ComponentKind.Supplier);
    add(registry, EmergencyStop.recipeType(), "Operator controls", ComponentKind.Generic);
    add(registry, RotarySwitch.recipeType(), "Operator controls", ComponentKind.Generic);
    add(registry, PushButton.recipeType(), "Operator controls", ComponentKind.Generic);
    add(registry, OledModule.recipeType(), "Operator controls", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all HMI recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all HMI recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
