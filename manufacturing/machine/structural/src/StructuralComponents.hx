package materia.machine.structural;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.MachineKitComponents;

/** The structural package's component recipes and catalogue classification. */
class StructuralComponents {
  static function __init__():Void MachineKitComponents.registerBuiltinProvider("machinekit.structural", register);

  public static function register(registry:ComponentRegistry):Void {
    registry.include(LevelingFoot.recipeType());
    registry.include(RectTubeMember.recipeType());
    registry.include(materia.machine.component.BlockBracket.recipeType());
    registry.include(ProfileMember.tslotRecipeType());
    registry.include(ProfileMember.drawingRecipeType());
    registry.include(SlideInSlotNut.recipeType());
    registry.include(MineralCasting.recipeType());
    registry.include(CastInsert.recipeType());
    registry.include(LinearAxis.Carriage.recipeType());
    LinearMountComponents.register(registry);
    classify(registry);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all structural recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all structural recipes are registered in `MachineKitComponents.defaultRegistry()`. */
  public static function registerDefault():ComponentRegistry {
    final result = MachineKitComponents.defaultRegistry();
    register(result);
    return result;
  }

  static function classify(registry:ComponentRegistry):Void {
    registry.classify("machinekit.structural.tslot-member", "Profiles and tubes", ComponentKind.Generic);
    registry.classify("machinekit.structural.rect-tube-member", "Profiles and tubes", ComponentKind.Generic);
    registry.classify("machinekit.structural.drawing-profile-member", "Profiles and tubes", ComponentKind.Reference);
    registry.classify("machinekit.structural.block-bracket", "Brackets and fixings", ComponentKind.Generic);
    registry.classify("machinekit.structural.slide-in-slot-nut", "Brackets and fixings", ComponentKind.Generic);
    registry.classify("machinekit.structural.leveling-foot", "Brackets and fixings", ComponentKind.Generic);
    registry.classify("machinekit.structural.mineral-casting", "Castings", ComponentKind.Generic);
    registry.classify("machinekit.structural.cast-in-steel-insert", "Castings", ComponentKind.Generic);
    registry.classify("machinekit.assembly.carriage", "Linear motion", ComponentKind.Generic);
  }
}
