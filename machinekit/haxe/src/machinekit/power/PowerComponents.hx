package machinekit.power;

import machinekit.component.ComponentRegistry;

/** The power package's component recipes. */
class PowerComponents {
  public static function register(registry:ComponentRegistry):Void {
    registry.register(PowerSwitch.recipeType());
  }
}
