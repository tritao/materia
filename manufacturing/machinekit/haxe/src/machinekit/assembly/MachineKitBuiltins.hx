package machinekit.assembly;

import machinekit.component.ComponentRegistry;
import machinekit.component.MachineKitComponents;

/**
 * Registers all lower-layer and core `machinekit` built-in component recipes (`standard`,
 * `fluid`, `power`, `transmission`, `motion`, and `assembly`) lazily with `MachineKitComponents`
 * when `MachineAssembly` is linked.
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
  }
}
