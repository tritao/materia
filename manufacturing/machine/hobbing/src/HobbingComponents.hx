package materia.machine.hobbing;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The hobbing package's component recipes and catalogue classification. */
class HobbingComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, Hob.recipeType(), "Cutting tools", ComponentKind.Generic);
    add(registry, HobArbor.recipeType(), "Cutting tools", ComponentKind.Reference);
    add(registry, ExpandingMandrel.recipeType(), "Workholding", ComponentKind.Reference);
    add(registry, MandrelSleeve.recipeType(), "Workholding", ComponentKind.MachinePart);
    add(registry, RotaryClamp.recipeType(), "Workholding", ComponentKind.Reference);
    add(registry, SpindleHousing.recipeType(), "Spindle and supports", ComponentKind.Reference);
    add(registry, HobSpindlePart.recipeType(), "Spindle and supports", ComponentKind.Reference);
    add(registry, OutboardBearingPart.recipeType(), "Spindle and supports", ComponentKind.MachinePart);
    add(registry, OutboardSupport.recipeType(), "Spindle and supports", ComponentKind.Reference);
    add(registry, FloatingRadialBearing.recipeType(), "Spindle and supports", ComponentKind.MachinePart);
    add(registry, TableHousing.recipeType(), "Rotary table", ComponentKind.Reference);
    add(registry, TablePlaten.recipeType(), "Rotary table", ComponentKind.Reference);
    add(registry, HobberBracket.recipeType(), "Structure", ComponentKind.MachinePart);
    add(registry, SwivelHousing.recipeType(), "Structure", ComponentKind.Reference);
    add(registry, FlexsplineCupBlank.recipeType(), "Workpieces", ComponentKind.MachinePart);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all hobbing recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all hobbing recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
