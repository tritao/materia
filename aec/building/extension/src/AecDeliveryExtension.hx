package materia.building.extension;

import materia.building.KitLockfile;
import materia.building.commands.AecCommandHandler;
import materia.building.commands.AecCommandService.aecCommands;
import materia.building.delivery.AecBuildingDefaults;
import materia.cad.blueprint.commands.ExtensionCatalog.ExtensionCommandDomain;
import materia.cad.blueprint.commands.ExtensionCatalog.ExtensionSessionAccess;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.ComponentRegistry;
import materia.component.extensions.ExtensionManifest;

/** Contributes the AEC kit blueprints and the `aec` delivery commands to an `ExtensionCatalog`. */
class AecDeliveryExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.building.commands";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Building delivery");

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String>
    return KitLockfile.registerDefaultBlueprints(registry, AecBuildingDefaults.domains());

  public function sessionCommandDomains(access:ExtensionSessionAccess):Array<ExtensionCommandDomain> return [
    {
      name: "aec",
      build: () -> aecCommands(AecCommandHandler(access.renderBackend))
    }
  ];
}
