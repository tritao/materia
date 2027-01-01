package materia.extensions;

import materia.building.extension.AecDeliveryExtension;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.cad.blueprint.commands.ExtensionCatalog.DocumentKindExtension;
import materia.cad.blueprint.commands.SheetMetalExtension;
import materia.framing.extension.FramingExtensionPlugin;
import materia.jobs.JobDocumentCatalog;
import materia.machine.extension.MechanicalBlueprintsExtension;
import materia.mep.extension.MepExtensionPlugin;
import materia.sim.blueprint.SimkitBlueprintExtension;
import materia.sim.blueprint.StandardFastenerBlueprints.StandardFastenersExtension;

/** The list of extensions Materia ships with, composed above the domain packages that own them. */
class MateriaExtensions {
  /** `ExtensionCatalog` of the built-in job document kinds and all built-in Materia extensions. */
  public static function createBuiltin():ExtensionCatalog return ExtensionCatalog.empty()
    .withAll([
      for (entry in JobDocumentCatalog.builtinEntries()) DocumentKindExtension(entry.extensionId, entry.docKind)
    ])
    .withAll([
      SheetMetalExtension(),
      FramingExtensionPlugin(),
      MepExtensionPlugin(),
      AecDeliveryExtension(),
      MechanicalBlueprintsExtension(),
      StandardFastenersExtension(),
      SimkitBlueprintExtension()
    ]);
}
