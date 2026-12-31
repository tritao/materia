package materia.bim.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneInstallSurface;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.bim.ui.IfcDocumentDomain.IfcFileOpener;
import materia.building.commands.AecCommandHandler;
import materia.building.commands.AecCommandService.aecCommands;
import materia.cad.ui.CadSessionSlots;
import materia.cad.ui.RecipeInstanceInputs;
import materia.cad.ui.RecipeInstanceInputs.RecipeInstanceInputSlots;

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

  public function onHostInit(host:WorkbenchHost):Void {
    final domainServices = host.extensions.get(HostServices.DOMAIN_SERVICES);
    if (domainServices != null) {
      final handler = AecCommandHandler();
      domainServices.registerDomain("aec", () -> aecCommands(handler));
    }
  }

  public function onSessionInit(session:DocumentSessionSurface):Void {
    session.extensions.set<RecipeInstanceInputs>(RecipeInstanceInputSlots.KEY, BimRecipeInstanceInputs());
    final target = session as? SceneInstallSurface;
    if (target == null) return;
    final cache = CadSessionSlots.blueprintCache(session);
    if (cache == null) return;
    EditorBimOpenHost(target, cache).register();
  }

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [BimThumbnailProvider.meshItemsForPath];
}
