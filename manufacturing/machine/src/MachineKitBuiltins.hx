package materia.machine.assembly;

import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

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
    materia.machine.standard.StandardComponents.register(registry);
    materia.machine.fluid.FluidComponents.register(registry);
    materia.machine.control.power.PowerComponents.register(registry);
    materia.machine.motion.transmission.TransmissionComponents.register(registry);
    materia.machine.motion.MotionComponents.register(registry);
    AssemblyComponents.register(registry);
  }
}
