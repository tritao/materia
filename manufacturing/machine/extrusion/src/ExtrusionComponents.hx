package materia.machine.extrusion;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The extrusion package's component recipes and catalogue classification. */
class ExtrusionComponents {
  /** Scene object type of an authored library part, as scene documents store it. */
  public static inline final SCENE_KIND = "cad-extrusion-library";

  public static function register(registry:ComponentRegistry):Void {
    add(registry, ExtrusionMember.recipeType(), "Profiles and frames", ComponentKind.Generic);
    add(registry, ExtrusionAccessory.nutType(), "Brackets and fixings", ComponentKind.Generic);
    add(registry, ExtrusionAccessory.bracketType(), "Brackets and fixings", ComponentKind.Generic);
    add(registry, ExtrusionAccessory.capType(), "Covers and caps", ComponentKind.Generic);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all extrusion recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all extrusion recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
