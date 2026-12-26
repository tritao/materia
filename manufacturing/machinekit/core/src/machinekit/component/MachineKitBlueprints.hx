package machinekit.component;

import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import machinekit.welding.GantryWelderBlueprint;

/**
 * Standard registration entry point for all pure-data MachineKit blueprints in `machinekit-core`.
 *
 * Registers every reusable building-block and machine blueprint into a host-owned
 * `componentkit.ComponentRegistry` with zero native CAD dependency (Host + Wasm-GC safe).
 */
class MachineKitBlueprints {
  /** Return fresh descriptors for every built-in pure-data MachineKit blueprint. */
  public static function allDescriptors():Array<ComponentDescriptor> {
    return [
      ServoBlueprint.descriptor(),
      XyzStageBlueprint.descriptor(),
      GantryWelderBlueprint.descriptor(),
      ExtrusionFrameBlueprint.descriptor(),
      LinearStageBlueprint.descriptor(),
      VacuumHeadBlueprint.descriptor(),
      BeltDriveBlueprint.descriptor(),
      SpindleBlueprint.descriptor()
    ];
  }

  /** Register all built-in MachineKit blueprints into `registry`. */
  public static function registerAll(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in allDescriptors()) {
      _ = try registry.register(descriptor);
    }
    return Ok();
  }
}
