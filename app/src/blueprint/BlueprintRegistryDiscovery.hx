package app.blueprint;

import componentkit.ComponentRegistry;
import materia.extensions.MateriaExtensions;

/** App-level built-in blueprint registration delegating to `materia.extensions.MateriaExtensions`. */
class BlueprintRegistryDiscovery {
  /** Register all built-in mechanical, AEC, and cabinetry descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String>
    return MateriaExtensions.builtin().registerBlueprints(registry);
}
