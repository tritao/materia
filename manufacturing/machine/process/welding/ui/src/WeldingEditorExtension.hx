package materia.machine.welding.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.sim.ui.SessionProviderCapability;

/** CAD contact registration of work frames in the `simulation` workbench, for the missions that find their work. */
class WeldingEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.welding.ui", displayName: "Welding",
      dependsOn: ["materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("simulation",
      () -> WorkbenchContribution(capabilities: [SessionProviderCapability([], [WeldingContributor()])]));
}
