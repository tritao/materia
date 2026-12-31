package materia.machine.ui;

import app.persistence.ProjectSessionSource;
import app.core.editor.ProjectEditCoordinator;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblySceneSurface;
import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.persistence.ProjectDeltas.ProjectSaveData;
import materia.assembly.AssemblyDefinition;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.ui.CadAssemblyRuntime.CadAssemblyRuntimes;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameRecipes;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurfaces;
import std.Observable;

/** The generated extrusion frame of the open recipe, backed by the session's surfaces. */
class EditorExtrusionFrameSessionHost implements ExtrusionFrameSessionSurface implements Observable {
  public function new(final session:AssemblyDocumentSurface, final saves:ProjectSessionSource) {}

  public var edits:ProjectEditCoordinator {
    get return session.edits;
  }
  public var projectReference:Null<String> {
    get return session.projectReference;
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get return RecipeDocuments.of(session);
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get return session.sceneSurface.extensions.get(ExtrusionSceneSurfaces.KEY)
      ?? throw Exception("Scene is missing ExtrusionSceneSurface");
  }

  public function extrusionAssemblyRuntime():Null<AssemblyState>
    return CadAssemblyRuntimes.find(session)?.kinematicState();
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();

  public function retainFrameRecipe(recipe:Document):Void {
    session.extensions.getOrCreate(ExtrusionFrameEditing.DOC_KEY,
      () -> ExtrusionFrameRecipes(() -> RecipeDocuments.of(session))).retain(recipe);
  }

  public function refreshRecipeSceneForEdit():Void session.refreshRecipeScene();

  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext {
    final reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    final saved = saves.projectSaveData(session.path ?? reference + ".materia");
    final baseline = session.generatedBaseline();
    final definitionBefore = session.projectAssemblyDefinition;
    final assembly = CadAssemblyRuntimes.find(session);
    final centers = assembly?.localCenters();
    final recipeBefore = RecipeDocuments.of(session);
    final runtime = assembly?.kinematicState();
    final physical = session.projectPhysical;
    if (assembly == null || baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    final before = MachineScene {
      objects = baseline,
      geometryBySnapshot = assemblyScene().generatedSceneGeometry(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = session.assemblyUnitMetres(),
      physical,
      recipeDocument = RecipeDocuments.encode(recipeBefore),
      faceDescriptorsByDefinition = assembly.faceDescriptorMap()
    };
    return {
      saved: saved,
      before: before,
      recipeBefore: recipeBefore,
      runtime: runtime,
      materials: session.customMaterials
    };
  }

  public function applyResizedFrame(payload:ResizedFramePayload):Void {
    final oldRecipe = RecipeDocuments.of(session);
    try {
      final scene = assemblyScene();
      scene.refreshGenerated(payload.data, payload.evaluated.geometryBySnapshot);
      session.setDocumentRecipe(RecipeDocuments.wrap(payload.recipe));
      session.adoptGeneratedBaseline(payload.evaluated.objects);
      final assembly = CadAssemblyRuntimes.of(session);
      assembly.configureScene(scene, payload.definition);
      assembly.installState(payload.definition, payload.state, payload.evaluated.localCentersByDefinition,
        payload.evaluated.metresPerUnit, payload.dependentJointIds, payload.evaluated.faceDescriptorsByDefinition);
      session.setProjectPhysical(payload.evaluated.physical);
      scene.refreshAssemblyProperties();
    } catch (failure:Exception) {
      session.setDocumentRecipe(RecipeDocuments.wrap(oldRecipe));
      throw failure;
    }
  }

  function assemblyScene():AssemblySceneSurface
    return session.sceneSurface as? AssemblySceneSurface ?? throw Exception("Scene is missing AssemblySceneSurface");
}
