package componentkit.commands;

import componentkit.ComponentRegistry;

/** Single-source registration of Materia's built-in mechanical, AEC, and cabinetry blueprints. */
class BuiltinBlueprints {
  /** Register all built-in mechanical, AEC, and cabinetry descriptors via `ExtensionCatalog.builtin()`. */
  public static function registerAll(registry:ComponentRegistry):Result<Array<String>, String>
    return ExtensionCatalog.builtin().registerBlueprints(registry);
}
