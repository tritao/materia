package materia.sim.blueprint.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.WorkbenchContribution;
import haxeon.ui.widgets.Keyed;
import materia.cad.ui.CadWorkbench.PartInspectorCapability;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;

/** Blueprint assemblies: the `assembly` workbench, its documents, and publishing a part as a family. */
class AssemblyEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.blueprint.ui", displayName: "Assembly", dependsOn: ["materia.cad.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("assembly",
    contributed -> AssemblyWorkbench.create(contributed))
    .withWorkbenchContribution("cad",
    () -> WorkbenchContribution(capabilities: [PartInspectorCapability((host, _part, enabled, context) -> {
      final family = host.extensions.get(BlueprintHostServices.HOST)?.familyDraft();
      return family == null ? [] : [Keyed("family", FamilyPublishPanel.build(family, enabled, context))];
    })]))
      .withExtensionOpenersProvider(() -> BlueprintDocumentOpeners.documentKindOpeners())
      .withDefaultHxonOpener(BlueprintDocumentOpeners.assemblyOpener())
      .withDocumentLifecycle(() -> BlueprintDocumentLifecycle())
      .withViewportInputHandler(() -> BlueprintViewportInputHandler());

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider>
    return [AssemblyThumbnailProvider.meshItemsForPath];
}
