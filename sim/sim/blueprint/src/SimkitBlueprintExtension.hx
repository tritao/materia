package materia.sim.blueprint;

import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.sim.blueprint.BlueprintMjcfExport.SimkitMjcfExportCapability;

/** Contributes SimKit-backed MJCF export of blueprint assemblies to an `ExtensionCatalog`. */
class SimkitBlueprintExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.sim.blueprint";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Simulation export");

  public function capabilities():Array<ExtensionCapability> return [SimkitMjcfExportCapability()];
}
