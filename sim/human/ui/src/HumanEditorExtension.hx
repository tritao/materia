package materia.human.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import materia.human.sim.WorkerObjectData.WorkerObjectDataCodec;
import materia.human.sim.WorkforceSessionProvider;
import materia.sim.runtime.SessionRuntimeGeometry;
import materia.sim.ui.SessionProviderCapability;
import materia.sim.ui.SimulationCapabilities.TelemetrySectionCapability;
import materia.sim.ui.SimulationHostService.RuntimePreviewStep;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

private class CharacterPreviewStep implements RuntimePreviewStep {
  public function new(final host:WorkbenchHost) {}

  public function advance(scene:SessionRuntimeGeometry):Bool
    return HumanLaunchContributor.advancePreview(host, scene);
}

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
    capabilities: [
      SessionProviderCapability([WorkforceSessionProvider()], [HumanSimulationContributor()]),
      TelemetrySectionCapability(() -> WorkerTelemetrySection())
    ],
    onFrameUpdate: host -> {
      final service = host.extensions.get(SimulationHostServices.HOST);
      if (service != null && service.advanceRuntimePreview(CharacterPreviewStep(host))) {
        service.requestFrame();
      }
    }))
      .withRenderContributor(() -> HumanWorkerRenderContributor())
      .withLaunchContributor(HumanLaunchContributor())
      .withObjectValidator(WorkerObjectDataCodec.validator());
}
