package framingkit.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import bimkit.ui.ArchitectureSession;

/** Light-gauge steel framing: the `lgs` workbench that every open building has of its own. */
class FramingEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("framingkit.ui", displayName: "Steel framing", dependsOn: ["bimkit.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withOwnerWorkbenches(owner -> owner is ArchitectureSession ? [LgsWorkbench(owner)] : []);
}
