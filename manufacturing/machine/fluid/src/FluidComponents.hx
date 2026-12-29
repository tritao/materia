package materia.machine.fluid;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The fluid package's component recipes. */
class FluidComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.fluid", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(FluidCylinderRod.recipeType());
    registry.include(FluidManifold.recipeType());
    classify(registry);
  }

  public static function registry():ComponentRegistry {
    final result = ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.fluid.manifold", "Manifolds and rods", ComponentKind.Generic);
    registry.classify("machinekit.fluid.cylinder-rod", "Manifolds and rods", ComponentKind.Generic);
  }
}
