package materia.machine.extrusion.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.machine.extrusion.ui.EnclosureGuardPanel.EnclosureGuardSection;
import materia.machine.sim.ui.MachineCapabilities.MachineGuardCapability;

/**
 * Controls for the simulated enclosure guard. Its own extension because it needs the simulation
 * workbench, which follows the CNC workbench so that machines start before missions.
 */
class EnclosureGuardEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.ui.enclosure-guard", displayName: "Enclosure guard",
      dependsOn: ["materia.machine.ui", "materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("simulation",
      () -> WorkbenchContribution(capabilities: [MachineGuardCapability(() -> EnclosureGuardSection())]));
}
