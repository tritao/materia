package materia.framing.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.bim.ui.ArchitectureSession;

/** Light-gauge steel framing: the `lgs` workbench that every open building has of its own. */
class FramingEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.framing.ui", displayName: "Steel framing", dependsOn: ["materia.bim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withOwnerWorkbenches(owner -> owner is ArchitectureSession ? [LgsWorkbench(owner)] : [])
      .withWorkbenchContribution("bim", () -> WorkbenchContribution(capabilities: [FramingBimCapability()]));
}
