package materia.machine.extension;

import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.ComponentRegistry;
import materia.component.extensions.ExtensionManifest;
import materia.machine.blueprints.MachineKitBlueprints;

/** Contributes the MachineKit component blueprints to an `ExtensionCatalog`. */
class MechanicalBlueprintsExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.machine.blueprints";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Machine components");

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    return Ok();
  }
}
