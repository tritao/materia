package materia.machine.fluid.pneumatic;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The pneumatic package's component recipes and catalogue classification. */
class PneumaticComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, AirSupply.recipeType(), "Air supply and valves", ComponentKind.Generic);
    add(registry, PressureRegulator.recipeType(), "Air supply and valves", ComponentKind.Generic);
    add(registry, SolenoidValve.recipeType(), "Air supply and valves", ComponentKind.Generic);
    add(registry, VacuumControlValve.recipeType(), "Air supply and valves", ComponentKind.Generic);
    add(registry, PneumaticCylinder.recipeType(), "Cylinders", ComponentKind.Generic);
    add(registry, SuctionCup.recipeType(), "Vacuum", ComponentKind.Generic);
    add(registry, VacuumGenerator.recipeType(), "Vacuum", ComponentKind.Generic);
    add(registry, VacuumPressureSensor.recipeType(), "Vacuum", ComponentKind.Generic);
    add(registry, RoutedHose.recipeType(), "Hoses and fittings", ComponentKind.Generic);
    add(registry, PushInFitting.recipeType(), "Hoses and fittings", ComponentKind.Supplier);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all pneumatic recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all pneumatic recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
