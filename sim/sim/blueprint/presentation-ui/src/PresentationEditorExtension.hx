package materia.sim.blueprint.presentation.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.DocumentSessionSurface;
import app.core.project.PresentationSessionHost;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;

/** Exploded views and presentation authoring for assembly documents. */
class PresentationEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.sim.blueprint.presentation.ui", displayName: "Presentation",
      dependsOn: ["materia.sim.blueprint.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withViewportPresentation(() -> AssemblyPresentationHost());

  public function onSessionInit(session:DocumentSessionSurface):Void {
    final doc = session as? AssemblyDocumentSurface;
    if (doc == null) return;
    // Created once per cleared slot map: this holds the document's presentation state.
    _ = session.extensions.getOrCreate(PresentationSessionHosts.KEY,
      () -> (AssemblyPresentationStore(doc):PresentationSessionHost));
  }
}
