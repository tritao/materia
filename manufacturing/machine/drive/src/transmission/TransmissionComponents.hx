package materia.machine.motion.transmission;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The transmission package's component recipes. */
class TransmissionComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.transmission", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(GearRack.recipeType());
    registry.include(GearRackRun.recipeType());
    registry.include(HelicalRack.recipeType());
    registry.include(HelicalPinion.recipeType());
    registry.include(PreloadedPinionMount.recipeType());
    registry.include(Sprocket.chainRecipeType());
    registry.include(Sprocket.genericRecipeType());
    registry.include(SpurGear.recipeType());
    registry.include(Rack.recipeType());
    registry.include(TimingPulley.standardRecipeType());
    registry.include(TimingPulley.customRecipeType());
    registry.include(TimingBelt.pairRecipeType());
    classify(registry);
  }

  public static function registry():ComponentRegistry {
    final result = ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.transmission.gear-rack-run", "Racks and pinions", ComponentKind.MachinePart);
    registry.classify("machinekit.transmission.gear-rack", "Gears and racks", ComponentKind.Supplier);
    registry.classify("machinekit.transmission.timing-belt", "Belts and pulleys", ComponentKind.Generic);
    registry.classify("machinekit.transmission.timing-pulley", "Belts and pulleys", ComponentKind.Generic);
    registry.classify("machinekit.transmission.custom-timing-pulley", "Belts and pulleys", ComponentKind.Generic);
    registry.classify("machinekit.transmission.spur-gear", "Gears and racks", ComponentKind.Generic);
    registry.classify("machinekit.transmission.involute-rack", "Gears and racks", ComponentKind.Generic);
    registry.classify("machinekit.transmission.helical-pinion", "Gears and racks", ComponentKind.Generic);
    registry.classify("machinekit.transmission.helical-rack", "Gears and racks", ComponentKind.Generic);
    registry.classify("machinekit.transmission.preloaded-pinion-mount", "Gears and racks", ComponentKind.Generic);
    registry.classify("machinekit.transmission.sprocket", "Chains and sprockets", ComponentKind.Generic);
    registry.classify("machinekit.transmission.generic-sprocket", "Chains and sprockets", ComponentKind.Generic);
  }
}
