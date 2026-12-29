package materia.human.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.human.sim.WorkforceSessionProvider;
import materia.sim.ui.SessionProviderCapability;

/** Human workers in scenes and in the `simulation` workbench. */
class HumanEditorExtension implements EditorExtension {
  static final workerKind = HumanWorkerKind();

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.human.ui", displayName: "Workers", dependsOn: ["materia.sim.ui"]);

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
