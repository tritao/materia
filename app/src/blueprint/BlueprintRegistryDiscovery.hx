package app.blueprint;

import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;

/** App-level built-in blueprint registration across mechanical, AEC, and cabinetry kits. */
class BlueprintRegistryDiscovery {
  /** Register all built-in mechanical (`MachineKitBlueprints`), AEC (`AecComponentRegistry`), and cabinetry (`KitchenCabinetBlueprint`) descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    final cabinet = KitchenCabinetBlueprint.descriptor();
    if (!registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    return Ok([for (descriptor in registry.list()) descriptor.id]);
  }
}
