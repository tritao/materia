package hobber.ui;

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
      () -> WorkbenchContribution(capabilities: [MachineControlCapability(() -> HobberCupControls())]));
}
