package materia.machine.robotics;

import materia.machine.component.ComponentKind;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineKitComponents;

/** The robotics package's component recipes and catalogue classification. */
class RoboticsComponents {
  public static function register(registry:ComponentRegistry):Void {
    add(registry, ArmJoint.recipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, GearedArmJoint.recipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, CobotJoint.moduleRecipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, ArmLink.recipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, ArmWristFork.recipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, Pedestal.recipeType(), "Arm modules", ComponentKind.Generic);
    add(registry, RobotFlange.recipeType(), "Flanges and adapters", ComponentKind.Generic);
    add(registry, EndEffectorPlate.recipeType(), "Flanges and adapters", ComponentKind.Generic);
    add(registry, FrameBar.recipeType(), "Flanges and adapters", ComponentKind.Generic);
    add(registry, FairinoDualToolAdapter.recipeType(), "Flanges and adapters", ComponentKind.Supplier);
    add(registry, ParallelGripperBody.recipeType(), "Grippers", ComponentKind.Generic);
    add(registry, ParallelGripperJaw.recipeType(), "Grippers", ComponentKind.Generic);
    add(registry, ParallelGripperFinger.recipeType(), "Grippers", ComponentKind.Generic);
    add(registry, OffsetGripperFinger.family().recipe, "Grippers", ComponentKind.Generic);
    add(registry, ToolChangerMaster.recipeType(), "Tool changers", ComponentKind.Generic);
    add(registry, ToolChangerTool.recipeType(), "Tool changers", ComponentKind.Generic);
    add(registry, ToolServiceModule.recipeType(), "Tool changers", ComponentKind.Generic);
    add(registry, BayonetChangerMaster.recipeType(), "Tool changers", ComponentKind.Supplier);
    add(registry, BayonetChangerTool.recipeType(), "Tool changers", ComponentKind.Supplier);
  }

  /** A fresh registry holding MachineKit's built-in recipes plus all robotics recipes. */
  public static function registry():ComponentRegistry {
    final result = MachineKitComponents.standard();
    register(result);
    return result;
  }

  /** Ensures all robotics recipes are registered in `MachineKitComponents.defaultRegistry()`. */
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
