package materia.bim.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import materia.bim.ui.IfcDocumentDomain.IfcFileOpener;

/** Buildings, sites, and IFC models: the `bim` workbench and their documents. */
class BimEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest return EditorExtensionManifest("materia.bim.ui",
    displayName: "BIM");

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("bim",
    contributed -> BimWorkbench.create(contributed))
    .withDefaultHxonOpener(BimDocumentOpeners.buildingOpener())
    .withDefaultHxonOpener(BimDocumentOpeners.siteOpener())
    .withDefaultFileOpener(IfcFileOpener())
    .withDocumentLifecycle(() -> BimDocumentLifecycle());

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [BimThumbnailProvider.meshItemsForPath];
}
