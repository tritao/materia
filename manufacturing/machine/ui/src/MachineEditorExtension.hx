package materia.machine.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import materia.cad.ui.CadWorkbench.CuttingPlanCapability;
import materia.cam.commands.CamJobSceneRender;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import std.fs.Files;

/** Making parts: the `cnc` workbench and cutting plans for CAD parts. */
class MachineEditorExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.ui", displayName: "Machining",
      dependsOn: ["materia.cad.ui", "materia.sim.blueprint.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("cnc",
    contributed -> CncWorkbench.create(contributed))
    .withWorkbenchContribution("cad", cuttingPlans)
    .withRenderContributor(() -> StockSimulationRenderContributor())
    .withObjectValidator(StockSimulationKind.validator())
    .withSettingsContributor(MachiningCommands.defineSettings);

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [jobThumbnailItems];

  static function jobThumbnailItems(path:String):Null<Array<ShadedMeshItem>> {
    if (!path.toLowerCase().endsWith(".job.hxon")) return null;
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(_): return null;
    };
    return switch CamJobSceneRender.buildItems(path, source) {
      case Ok(result) if (result.items.length > 0): result.items;
      default: null;
    };
  }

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
