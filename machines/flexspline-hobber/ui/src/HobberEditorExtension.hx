package hobber.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import hobber.session.HobbingSessionProvider;
import simkit.ui.MachineCapabilities.MachineControlCapability;
import simkit.ui.MachineCapabilities.ProcessReportCapability;
import simkit.ui.SessionProviderCapability;
import simkit.ui.SimulationHostService.SimulationHostServices;

/** The flexspline hobber: gear hobbing in the `cnc` workbench and cup handling among the machine controls. */
class HobberEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("hobber.ui", displayName: "Flexspline hobber",
      dependsOn: ["machinekit.ui", "simkit.ui"]);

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
