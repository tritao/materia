package hobber.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.DocumentLifecycleContributor;
import app.core.workbench.DocumentLifecycleContributor.GeneratedArtifactPayload;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import hobber.session.HobbingSessionProvider;
import materia.sim.ui.MachineCapabilities.MachineControlCapability;
import materia.sim.ui.MachineCapabilities.ProcessReportCapability;
import materia.sim.ui.SessionProviderCapability;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** The flexspline hobber: gear hobbing in the `cnc` workbench and cup handling among the machine controls. */
class HobberEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("hobber.ui", displayName: "Flexspline hobber",
      dependsOn: ["materia.machine.ui", "materia.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withWorkbenchContribution("cnc",
    () -> WorkbenchContribution(capabilities: [
      SessionProviderCapability([HobbingSessionProvider()]),
      ProcessReportCapability(() -> HobbingProcessReport())
    ],
    viewportHeader: (host, availableWidth) -> {
      final machine = host.extensions.get(SimulationHostServices.HOST);
      return machine == null ? null
        : HobberScenePanel.build(host, machine.simulation, machine.machineDocument, availableWidth);
    }))
      .withWorkbenchContribution("simulation",
      () -> WorkbenchContribution(capabilities: [MachineControlCapability(() -> HobberCupControls())]))
      .withDocumentLifecycle(() -> HobberDocumentLifecycle());
}

/** Hydrates and resets per-document flexspline-hobber scenario state via `DocumentLifecycleContributor`. */
class HobberDocumentLifecycle implements DocumentLifecycleContributor {
  public static inline final SCENARIO_METADATA_KEY:String = "hobbing.scenario";

  public function new() {}

  public function onArtifactInstalled(session:DocumentSessionSurface, payload:GeneratedArtifactPayload):Void {
    final scenario = payload.machineMotion?.hobbing?.scenario;
    if (scenario != null) {
      HobbingScenarioState.of(session).scenario = scenario;
    } else {
      final existing = HobbingScenarioState.existing(session);
      if (existing != null) existing.scenario = null;
    }
  }

  public function onDocumentReset(session:DocumentSessionSurface):Void {
    final existing = HobbingScenarioState.existing(session);
    if (existing != null) existing.scenario = null;
  }

  public function prefersInspectionCamera(session:DocumentSessionSurface):Bool
    return HobbingScenarioState.existing(session)?.scenario != null;

  public function sessionMetadata(session:DocumentSessionSurface, key:String):Null<String>
    return key == SCENARIO_METADATA_KEY ? HobbingScenarioState.existing(session)?.scenario : null;

  public function setSessionMetadata(session:DocumentSessionSurface, key:String, value:Null<String>):Bool {
    if (key != SCENARIO_METADATA_KEY) return false;
    if (value != null) {
      HobbingScenarioState.of(session).scenario = value;
    } else {
      final existing = HobbingScenarioState.existing(session);
      if (existing != null) existing.scenario = null;
    }
    return true;
  }
}
