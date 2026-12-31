package materia.cabinetry.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;

/** Cabinets in the building editor. CNC preview of their panels is `CabinetryCncExtension`. */
class CabinetryEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.cabinetry.ui", displayName: "Cabinetry", dependsOn: ["materia.bim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("bim",
      () -> WorkbenchContribution(capabilities: [CabinetryBimCapability()]));
}
