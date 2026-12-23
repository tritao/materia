package machinekit.foam;

import machinekit.component.ComponentRegistry;

/** The hot-wire foam cutting package's component recipes. */
class FoamComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.register(WireComb.recipeType());
    registry.register(TensionSpring.recipeType());
    registry.register(WireSupply.recipeType());
  }
}
