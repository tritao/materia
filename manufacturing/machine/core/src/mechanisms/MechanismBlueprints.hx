package materia.machine.mechanisms;

import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;

/**
 * Convenience catalog of all Tier-2 reusable mechanism blueprints in `materia-machine-core`.
 */
class MechanismBlueprints {
  /** Return descriptors for all 9 reusable mechanism blueprints in deterministic order. */
  public static function all():Array<ComponentDescriptor> {
    return [
      RobotArmBlueprint.descriptor(),
      MobileChassisBlueprint.descriptor(),
      EnclosureBlueprint.descriptor(),
      WorktableBlueprint.descriptor(),
      GripperBlueprint.descriptor(),
      ScrewdriverHeadBlueprint.descriptor(),
      HotwireBowBlueprint.descriptor(),
      MillHeadBlueprint.descriptor(),
      PressRamBlueprint.descriptor()
    ];
  }

  /** Register all 9 mechanism blueprints in a scoped `ComponentRegistry`. */
  public static function registerAll(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in all()) {
      _ = try registry.register(descriptor);
    }
    return Ok();
  }
}
