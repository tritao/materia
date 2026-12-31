package materia.machine.ui;

import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import app.core.ui.SceneSurface;
import app.core.ui.SceneEditSurface;
import app.core.ui.MountedPartSurface.MountedPartSurfaces;
import app.core.ui.MountedPartSurface;
import materia.machine.ui.RecipeDocuments.MachineRecipeDecoder;
import app.persistence.ProjectSessionSource;
import app.core.project.DocumentRecipe.DocumentRecipeDecoders;
import app.core.project.DocumentRecipe.DocumentRecipeDecoder;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyOccurrenceContributor;
import app.core.project.AssemblyOccurrenceContributor.AssemblyOccurrenceContributors;
import app.core.project.DocumentSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.WorkbenchContribution;
import app.core.workbench.WorkbenchContribution.PanelDockPlacement;
import app.core.workbench.WorkbenchContribution.WorkbenchPanel;
import materia.cad.ui.CadWorkbench.CuttingPlanCapability;
import materia.cad.ui.CadWorkbench.StepPropertyCapability;
import materia.cam.commands.CamJobSceneRender;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.icons.IconName;
import materia.machine.ui.EnclosureGuardPanel.EnclosureGuardSection;
import materia.machine.ui.ExtrusionLibraryPanel.ExtrusionCatalogSource;
import materia.machine.ui.MotedisCatalogPanel.MotedisCatalogSource;
import materia.machine.sim.ui.MachineCapabilities.MachineGuardCapability;
import std.fs.Files;

/** Making parts: the `cnc` workbench, cutting plans for CAD parts, and extrusion frames in assemblies. */
class MachineEditorExtension implements EditorExtension {
  static final extrusionKind = ExtrusionObjectKind();

  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.ui", displayName: "Machining",
      dependsOn: ["materia.cad.ui", "materia.sim.blueprint.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withExtensibleWorkbench("cnc",
    contributed -> CncWorkbench.create(contributed))
    .withWorkbenchContribution("cad", cuttingPlans)
    .withWorkbenchContribution("assembly", extrusions)
    .withRenderContributor(() -> StockSimulationRenderContributor())
    .withRenderContributor(() -> ExtrusionRenderContributor())
    .withObjectValidator(StockSimulationKind.validator())
    .withSettingsContributor(MachiningCommands.defineSettings);

  /** Gives an authored scene its extrusion surface, which also places the parts mounted on extrusions. */
  public function onSceneInit(scene:SceneSurface):Void {
    final editable = scene as? SceneEditSurface;
    if (editable == null) return;
    final extrusion = EditorExtrusionScene(editable);
    scene.extensions.set<ExtrusionSceneSurface>(ExtrusionSceneSurfaces.KEY, extrusion);
    scene.extensions.set<MountedPartSurface>(MountedPartSurfaces.KEY, extrusion);
  }

  public function onSessionInit(session:DocumentSessionSurface):Void {
    session.extensions.set<AssemblyOccurrenceContributor>(AssemblyOccurrenceContributors.KEY,
      ExtrusionOccurrenceContributor(session));
    session.extensions.set<DocumentRecipeDecoder>(DocumentRecipeDecoders.KEY, MachineRecipeDecoder());
    final saves = session as? ProjectSessionSource;
    final assembly = session as? AssemblyDocumentSurface;
    if (saves != null && assembly != null) {
      session.extensions.set<ExtrusionFrameSessionSurface>(ExtrusionFrameEditing.SESSION_KEY,
        EditorExtrusionFrameSessionHost(assembly, saves));
    }
  }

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
    CuttingPlanCapability(SheetWorkflowPanel.createPlan),
    StepPropertyCapability((model, prefix, result) -> CadExtrusionModel.appendSupplierProperties(model, prefix,
      "User-selected STEP; not independently verified", result))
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

  static function extrusions():WorkbenchContribution return WorkbenchContribution(commandIds: [
    "extrusion.browse",
    "extrusion.frame-edit",
    "extrusion.mount-selected",
    "extrusion.detach",
    "motedis.browse"
  ],
    registerCommands: ExtrusionCommands.register,
    kinds: [extrusionKind],
    catalogSources: host -> {
      final panel = ExtrusionPanelHosts.of(host);
      return panel == null ? [] : [ExtrusionCatalogSource(panel), MotedisCatalogSource(panel)];
    },
      onDocumentChanged: host -> host.extensions.get(ExtrusionBrowser.HOST_KEY)?.clearDocumentContext());
}

/**
 * Controls for the simulated enclosure guard. Apart from `MachineEditorExtension` because it needs the simulation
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
