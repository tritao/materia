package materia.machine.foam.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.machine.process.foam.WireCutContributor;
import materia.machine.process.foam.WireCutSessionProvider;
import materia.machine.ui.CncCapabilities.CncProcessCapability;
import materia.sim.ui.SessionProviderCapability;

/** Hot-wire foam cutting: its programs in the `cnc` workbench and its wire and stock in the `simulation` one. */
class FoamEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.foam.ui", displayName: "Hot-wire cutting",
      dependsOn: ["materia.machine.ui", "materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("cnc",
      () -> WorkbenchContribution(capabilities: [CncProcessCapability([WireCutSessionProvider()])]))
      .withWorkbenchContribution("simulation", () -> WorkbenchContribution(capabilities: [
        SessionProviderCapability([], [WireCutContributor(carrier -> (carrier as? WireCutJobCapability)?.job)])
      ]));
}
