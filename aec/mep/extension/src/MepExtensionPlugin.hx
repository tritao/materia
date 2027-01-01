package materia.mep.extension;

import materia.arch.BuildingExtensionCapability;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.mep.MepAuthoring;

/** Contributes MEP routing to the building plans of an `ExtensionCatalog`. */
class MepExtensionPlugin implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.mep";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "MEP routing");

  public function capabilities():Array<ExtensionCapability> return [
    BuildingExtensionCapability(MepAuthoring.extensions())
  ];
}
