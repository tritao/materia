package materia.machine.blueprints;

import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.machine.mechanisms.MechanismBlueprints;

/**
 * Standard registration entry point for all pure-data MachineKit blueprints in `materia-machine-core`.
 *
 * Registers every reusable building-block, mechanism, and machine blueprint into a host-owned
 * `materia.component.ComponentRegistry` with zero native CAD dependency (Host + Wasm-GC safe).
 */
class MachineKitBlueprints {
  /** Return fresh descriptors for every built-in pure-data MachineKit blueprint. */
  public static function allDescriptors():Array<ComponentDescriptor> {
    final descriptors:Array<ComponentDescriptor> = [
      ServoBlueprint.descriptor(),
      XyzStageBlueprint.descriptor(),
      GantryWelderBlueprint.descriptor(),
      ExtrusionFrameBlueprint.descriptor(),
      LinearStageBlueprint.descriptor(),
      VacuumHeadBlueprint.descriptor(),
      BeltDriveBlueprint.descriptor(),
      SpindleBlueprint.descriptor()
    ];
    for (sub in GantryWelderBlueprint.subcomponentDescriptors()) descriptors.push(sub);
    for (mechanism in MechanismBlueprints.all()) descriptors.push(mechanism);
    return descriptors;
  }

  /** Register all built-in MachineKit blueprints into `registry`. */
  public static function registerAll(registry:ComponentRegistry):Result<Void, String> {
    for (descriptor in allDescriptors()) {
      _ = try registry.register(descriptor);
    }
    return Ok();
  }
}
