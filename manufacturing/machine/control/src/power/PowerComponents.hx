package materia.machine.control.power;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The power package's component recipes. */
class PowerComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.power", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(PowerSwitch.recipeType());
    registry.include(Vfd.recipeType());
    registry.include(BrakeResistor.recipeType());
    registry.include(Contactor.recipeType());
    registry.include(CircuitBreaker.recipeType());
    registry.include(ThreePhaseRectifier.recipeType());
    registry.include(ThreePhaseDcSupply.recipeType());
    registry.include(PowerSupply.recipeType());
    classify(registry);
  }

  public static function registry():ComponentRegistry {
    final result = ComponentRegistry();
    register(result);
    return result;
  }

  public static function registerDefault():Void register(MachineKitComponents.defaultRegistry());

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.power.vfd", "Spindle drives", ComponentKind.Generic);
    registry.classify("machinekit.power.brake-resistor", "Spindle drives", ComponentKind.Generic);
    registry.classify("machinekit.power.three-phase-rectifier", "Spindle drives", ComponentKind.Generic);
    registry.classify("machinekit.power.three-phase-dc-supply", "Drives and power", ComponentKind.Generic);
    registry.classify("machinekit.motion.power-supply", "Drives and power", ComponentKind.Generic);
    registry.classify("machinekit.power.contactor", "Switching and protection", ComponentKind.Generic);
    registry.classify("machinekit.power.circuit-breaker", "Switching and protection", ComponentKind.Generic);
    registry.classify("machinekit.power.power-switch", "Switching and protection", ComponentKind.Generic);
  }
}
