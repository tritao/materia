package materia.machine.printing.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import materia.machine.ui.CncCapabilities.CncProcessCapability;
import materia.machine.ui.CncCapabilities.PrinterControlsCapability;
import materia.toolpath.motion.PrintSessionProvider;

/** 3D printing in the `cnc` workbench: the simulated print, and the real Klipper printer it can be sent to. */
class PrintingEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.printing.ui", displayName: "3D printing",
      dependsOn: ["materia.machine.ui", "materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("cnc", printing).withSettingsContributor(PrinterCommands.defineSettings);

  static function printing():WorkbenchContribution return WorkbenchContribution(commandIds: PrinterCommands.IDS,
    registerCommands: PrinterCommands.register,
    capabilities: [
      CncProcessCapability([PrintSessionProvider()]),
      PrinterControlsCapability(host -> PrinterPanelSection(host))
    ],
    onFrameUpdate: host -> PrinterHostState.existing(host)?.poll());
}
