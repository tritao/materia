package materia.machine.milling.routing;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** Assumed router hardware recipes and catalogue classification; supplier verification belongs to procurement. */
class RoutingComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, AtcSpindle.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, ToolHolder.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, Collet.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, ToolRack.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, ToolFork.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, ToolLengthSetter.recipeType(), "Spindle and tool change", ComponentKind.Generic);
    add(registry, VacuumTable.recipeType(), "Vacuum workholding", ComponentKind.Generic);
    add(registry, VacuumZoneValve.recipeType(), "Vacuum workholding", ComponentKind.Generic);
    add(registry, VacuumBlower.recipeType(), "Vacuum workholding", ComponentKind.Generic);
    add(registry, Spoilboard.recipeType(), "Vacuum workholding", ComponentKind.Generic);
    add(registry, DustShoe.recipeType(), "Dust collection", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all routing recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all routing recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
