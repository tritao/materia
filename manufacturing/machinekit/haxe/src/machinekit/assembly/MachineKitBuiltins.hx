package machinekit.assembly;

import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;

/**
 * Registers all core `machinekit` built-in component recipes (including `standard`, `fluid`,
 * `power`, `transmission`, `motion`, `structural`, and `assembly`) lazily with
 * `MachineKitComponents` when `MachineAssembly` is linked.
 */
class MachineKitBuiltins {
  public static function ensureRegistered():Void {
    MachineKitComponents.registerBuiltinProvider("machinekit.builtins", register);
  }

  public static function register(registry:ComponentRegistry):Void {
    machinekit.standard.StandardComponents.register(registry);
    machinekit.fluid.FluidComponents.register(registry);
    machinekit.power.PowerComponents.register(registry);
    machinekit.transmission.TransmissionComponents.register(registry);
    machinekit.motion.MotionComponents.register(registry);
    AssemblyComponents.register(registry);
    registry.include(machinekit.structural.LevelingFoot.recipeType());
    registry.include(machinekit.structural.RectTubeMember.recipeType());
    registry.include(machinekit.structural.BlockBracket.recipeType());
    registry.include(machinekit.structural.ProfileMember.tslotRecipeType());
    registry.include(machinekit.structural.ProfileMember.drawingRecipeType());
    registry.include(machinekit.structural.SlideInSlotNut.recipeType());
    registry.include(machinekit.structural.MineralCasting.recipeType());
    registry.include(machinekit.structural.CastInsert.recipeType());
    machinekit.structural.LinearMountComponents.register(registry);
  }
}
