package materia.machine.ui;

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

/**
 * The recipe and saved-project state of a session that no domain-free contract can name; everything else comes from the
 * session's surfaces and assembly runtime.
 */
typedef ExtrusionFrameBindings = {
  final projectSaveData:(String) -> ProjectSaveData;
  final recipeDocument:() -> Null<Document>;
  final setRecipeDocument:(Null<Document>) -> Void;
}

/** Non-disposable holder for `ExtrusionFrameBindings` read by `MachineEditorExtension.onSessionInit`. */
final class ExtrusionFrameBindingsRef {
  public function new(public final bindings:ExtrusionFrameBindings) {}
}

/** Slot of `DocumentSessionSurface.extensions` holding `ExtrusionFrameBindings`. */
class ExtrusionFrameBindingsSlot {
  public static final KEY = ExtensionKey<ExtrusionFrameBindingsRef>("machine.extrusion-frame-bindings",
    raw -> raw as? ExtrusionFrameBindingsRef);

  public static function bind(session:DocumentSessionSurface, bindings:ExtrusionFrameBindings):Void
    session.extensions.set(KEY, ExtrusionFrameBindingsRef(bindings));

  public static function of(session:DocumentSessionSurface):Null<ExtrusionFrameBindings>
    return session.extensions.get(KEY)?.bindings;
}

/** The generated extrusion frame of the open recipe, backed by the session's surfaces and `ExtrusionFrameBindings`. */
class EditorExtrusionFrameSessionHost implements ExtrusionFrameSessionSurface implements Observable {
  public function new(final session:AssemblyDocumentSurface, final bindings:ExtrusionFrameBindings) {}

  public var edits:ProjectEditCoordinator {
    get return session.edits;
  }
  public var projectReference:Null<String> {
    get return session.projectReference;
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get return bindings.recipeDocument();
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
      () -> ExtrusionFrameRecipes(() -> bindings.recipeDocument())).retain(recipe);
  }

  public function refreshRecipeSceneForEdit():Void session.refreshRecipeScene();

  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext {
    final reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    final saved = bindings.projectSaveData(session.path ?? reference + ".materia");
    final baseline = session.generatedBaseline();
    final definitionBefore = session.projectAssemblyDefinition;
    final assembly = CadAssemblyRuntimes.find(session);
    final centers = assembly?.localCenters();
    final recipeBefore = bindings.recipeDocument();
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
    final oldRecipe = bindings.recipeDocument();
    try {
      final scene = assemblyScene();
      scene.refreshGenerated(payload.data, payload.evaluated.geometryBySnapshot);
      bindings.setRecipeDocument(payload.recipe);
      session.adoptGeneratedBaseline(payload.evaluated.objects);
      final assembly = CadAssemblyRuntimes.of(session);
      assembly.configureScene(scene, payload.definition);
      assembly.installState(payload.definition, payload.state, payload.evaluated.localCentersByDefinition,
        payload.evaluated.metresPerUnit, payload.dependentJointIds, payload.evaluated.faceDescriptorsByDefinition);
      session.setProjectPhysical(payload.evaluated.physical);
      scene.refreshAssemblyProperties();
    } catch (failure:Exception) {
      bindings.setRecipeDocument(oldRecipe);
      throw failure;
    }
  }

  function assemblyScene():AssemblySceneSurface
    return session.sceneSurface as? AssemblySceneSurface ?? throw Exception("Scene is missing AssemblySceneSurface");
}
