package app.blueprint;

import componentkit.ComponentRegistry;
import componentkit.commands.BuiltinBlueprints;

/** App-level built-in blueprint registration delegating to `componentkit.commands.BuiltinBlueprints`. */
class BlueprintRegistryDiscovery {
  /** Register all built-in mechanical, AEC, and cabinetry descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String>
    return BuiltinBlueprints.registerAll(registry);
}
