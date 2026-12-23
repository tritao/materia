package machinekit.hydraulic;

import machinekit.component.ComponentRegistry;

/** Hydraulic service component recipes. */
class HydraulicComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.register(HydraulicCylinder.recipeType());
    registry.register(HydraulicSupply.recipeType());
    registry.register(HydraulicValve.recipeType());
  }
}
