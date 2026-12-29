package materia.machine.assembly;

import materia.machine.component.ComponentRegistry;

/** The assembly package's component recipes. */
class AssemblyComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.include(MotorPlate.recipeType());
    registry.include(ScrewAxisPart.recipeType());
    registry.include(Sfu20AxisPart.recipeType());
    registry.include(ScrewAxisCoupling.axisRecipeType());
    registry.include(materia.machine.component.BlockBracket.recipeType());
  }
}
