package materia.machine.extrusion.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyOccurrenceContributor;
import app.core.project.AssemblyOccurrenceContributor.AssemblyOccurrenceContributors;
import app.core.project.DocumentRecipe.DocumentRecipeDecoder;
import app.core.project.DocumentRecipe.DocumentRecipeDecoders;
import app.core.project.DocumentSessionSurface;
import app.core.ui.MountedPartSurface;
import app.core.ui.MountedPartSurface.MountedPartSurfaces;
import app.core.ui.SceneEditSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.WorkbenchContribution;
import app.persistence.ProjectSessionSource;
import materia.cad.ui.CadWorkbench.StepPropertyCapability;
import materia.machine.extrusion.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionCatalogSource;
import materia.machine.extrusion.ui.ExtrusionLibraryPanel.ExtrusionPanelHosts;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import materia.machine.extrusion.ui.MotedisCatalogPanel.MotedisCatalogSource;
import materia.machine.extrusion.ui.RecipeDocuments.MachineRecipeDecoder;

/** Extrusion frames in assemblies, their supplier hardware and the MachineKit recipes that build them. */
class ExtrusionEditorExtension implements EditorExtension {
  static final extrusionKind = ExtrusionObjectKind();

  public function new(final artifacts:ExtrusionArtifacts) {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.machine.extrusion.ui", displayName: "Extrusion frames",
      dependsOn: ["materia.cad.ui", "materia.sim.blueprint.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle return bundle.withWorkbenchContribution("cad",
    supplierProperties)
    .withWorkbenchContribution("assembly", extrusions)
    .withRenderContributor(() -> ExtrusionRenderContributor());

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
        EditorExtrusionFrameSessionHost(assembly, saves, artifacts));
    }
  }

  static function supplierProperties():WorkbenchContribution return WorkbenchContribution(capabilities: [
    StepPropertyCapability((model, prefix, result) -> CadExtrusionModel.appendSupplierProperties(model, prefix,
      "User-selected STEP; not independently verified", result))
  ]);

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
