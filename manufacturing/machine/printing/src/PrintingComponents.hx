package materia.machine.printing;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The printing package's component recipes and catalogue classification. */
class PrintingComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, Extruder.recipeType(), "Hotend and extrusion", ComponentKind.Generic);
    add(registry, Hotend.recipeType(), "Hotend and extrusion", ComponentKind.Generic);
    add(registry, Nozzle.recipeType(), "Hotend and extrusion", ComponentKind.Generic);
    add(registry, HeaterCartridge.recipeType(), "Hotend and extrusion", ComponentKind.Generic);
    add(registry, Thermistor.recipeType(), "Hotend and extrusion", ComponentKind.Generic);
    add(registry, HeatedBed.recipeType(), "Bed and cooling", ComponentKind.Generic);
    add(registry, Fan.recipeType(), "Bed and cooling", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all printing recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all printing recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
