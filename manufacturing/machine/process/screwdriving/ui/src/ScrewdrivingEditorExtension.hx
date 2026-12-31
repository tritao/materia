package materia.machine.screwdriving.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.machine.sim.ui.MachineCapabilities.MissionStepLabelCapability;
import materia.process.screwdriving.session.ScrewdrivingMissionSkills;
import materia.sim.ui.SessionProviderCapability;

/** Screwdrivers as robot tools in the `simulation` workbench, with their virtual nutrunner. */
class ScrewdrivingEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.screwdriving.ui", displayName: "Screwdriving",
      dependsOn: ["materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("simulation", () -> WorkbenchContribution(capabilities: [
      SessionProviderCapability([], [ScrewdrivingContributor()]),
      MissionStepLabelCapability(ScrewdrivingMissionSkills())
    ]));
}
