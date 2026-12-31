package materia.cad.blueprint.commands;

import materia.component.ComponentRegistry;

/** Single-source registration of Materia's built-in mechanical, AEC, and cabinetry blueprints. */
class BuiltinBlueprints {
  /** Register all blueprint descriptors contributed by `catalog` into `registry`. */
  public static function registerAll(registry:ComponentRegistry,
      catalog:ExtensionCatalog):Result<Array<String>, String>
    return catalog.registerBlueprints(registry);
}
