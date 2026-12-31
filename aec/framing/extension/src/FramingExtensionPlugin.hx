package materia.framing.extension;

import materia.arch.BuildingExtensionCapability;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import materia.component.extensions.ExtensionCapability;
import materia.component.extensions.ExtensionManifest;
import materia.framing.authoring.FramingAuthoring;

/** Contributes structural framing to the building plans of an `ExtensionCatalog`. */
class FramingExtensionPlugin implements MateriaExtension {
  public function new() {}

  public function id():String return "materia.framing.authoring";

  public function manifest():ExtensionManifest return ExtensionManifest(id(), displayName: "Structural framing");

  public function capabilities():Array<ExtensionCapability> return [
    BuildingExtensionCapability(FramingAuthoring.extensions())
  ];
}
