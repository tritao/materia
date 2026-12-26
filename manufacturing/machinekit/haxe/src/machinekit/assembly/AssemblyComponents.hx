package machinekit.assembly;

import machinekit.component.ComponentRegistry;

/** The assembly package's component recipes. */
class AssemblyComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.include(MotorPlate.recipeType());
    registry.include(ScrewAxisPart.recipeType());
    registry.include(Sfu20AxisPart.recipeType());
    registry.include(ScrewAxisCoupling.axisRecipeType());
    registry.include(machinekit.motion.MotorMount.recipeType());
    registry.include(machinekit.motion.MotorAdapterPlate.recipeType());
    registry.include(machinekit.assembly.LinearAxis.Carriage.recipeType());
  }
}
