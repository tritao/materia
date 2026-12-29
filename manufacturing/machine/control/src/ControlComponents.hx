package materia.machine.control;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The control package's component recipes and catalogue classification. */
class ControlComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, CncController.recipeType(), "Controllers and cabinets", ComponentKind.Generic);
    add(registry, ControlCabinet.recipeType(), "Controllers and cabinets", ComponentKind.Generic);
    add(registry, PressBrakeController.recipeType(), "Controllers and cabinets", ComponentKind.Generic);
    add(registry, RobotController.recipeType(), "Controllers and cabinets", ComponentKind.Generic);
    add(registry, SafetyRelay.recipeType(), "Safety", ComponentKind.Generic);
    add(registry, DigitalSensor.recipeType(), "Sensors and inputs", ComponentKind.Generic);
    add(registry, ThermistorInput.recipeType(), "Sensors and inputs", ComponentKind.Generic);
    add(registry, BissMaster.recipeType(), "Drives and power", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all control recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all control recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
