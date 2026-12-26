package machinekit.fluid;

import machinekit.component.ComponentKind;
import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;

/** The fluid package's component recipes. */
class FluidComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.fluid", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(FluidCylinderRod.recipeType());
    registry.include(FluidManifold.recipeType());
    classify(registry);
  }

  public static function registry():ComponentRegistry {
    var result = new ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.fluid.manifold", "Manifolds and rods", ComponentKind.Generic);
    registry.classify("machinekit.fluid.cylinder-rod", "Manifolds and rods", ComponentKind.Generic);
  }
}
