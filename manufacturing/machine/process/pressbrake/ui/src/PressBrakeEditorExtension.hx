package materia.machine.pressbrake.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import materia.cad.ui.CadWorkbench.CuttingPlanCapability;
import materia.machine.process.pressbrake.PressBrakeContributor;
import materia.machine.process.pressbrake.PressBrakeSessionProvider;
import materia.machine.process.pressbrake.SheetStockSessionProvider;
import materia.machine.ui.CncCapabilities.CncProcessCapability;
import materia.sim.ui.SessionProviderCapability;

/**
 * Sheet metal: cutting plans for CAD parts in the `cad` workbench, the press brake and its sheet stock in the `cnc`
 * one, and their bending in the `simulation` one.
 */
class PressBrakeEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.pressbrake.ui", displayName: "Sheet metal",
      dependsOn: ["materia.cad.ui", "materia.machine.ui", "materia.machine.sim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("cad", cuttingPlans)
      .withWorkbenchContribution("cnc", () -> WorkbenchContribution(capabilities: [
        CncProcessCapability([PressBrakeSessionProvider()], [SheetStockSessionProvider()])
      ]))
      .withWorkbenchContribution("simulation", () -> WorkbenchContribution(capabilities: [
        SessionProviderCapability([], [PressBrakeContributor()])
      ]));

  static function cuttingPlans():WorkbenchContribution return WorkbenchContribution(capabilities: [
    CuttingPlanCapability(SheetWorkflowPanel.createPlan)
  ],
    panels: [
      WorkbenchPanel(DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid),
        host -> DockPanelContent.observing("cutting-plan", _ -> SheetWorkflowPanel.panel(host)),
        PanelDockPlacement(showNeighbours: ["inspector", "sensors"], menuCommandName: "cutting-plan", menuOrder: 50))
    ],
    inspectorFooterSections: host -> {
      final sheetWorkflow = SheetWorkflowPanel.inspectorSection(host);
      return sheetWorkflow == null ? [] : [{key: "sheet-workflow", view: sheetWorkflow}];
    });
}
