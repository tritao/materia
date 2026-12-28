package humankit.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import humankit.sim.WorkforceSessionProvider;
import simkit.ui.SessionProviderCapability;

/** Human workers in scenes and in the `simulation` workbench. */
class HumanEditorExtension implements EditorExtension {
  static final workerKind = HumanWorkerKind();

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("humankit.ui", displayName: "Workers", dependsOn: ["simkit.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withWorkbenchContribution("simulation",
    () -> WorkbenchContribution(commandIds: [
      "scene.create-worker",
      "scene.worker-add-step",
      "scene.worker-remove-step",
      "scene.worker-step-up",
      "scene.worker-step-down"
    ],
    registerCommands: HumanWorkerCommands.register,
    kinds: [workerKind],
    capabilities: [SessionProviderCapability([WorkforceSessionProvider()])]))
    .withRenderContributor(() -> HumanWorkerRenderContributor())
    .withLaunchContributor(HumanLaunchContributor());
}
