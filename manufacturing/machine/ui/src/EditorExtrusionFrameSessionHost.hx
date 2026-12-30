package materia.machine.ui;

import app.core.project.DocumentSessionSurface;
import app.core.project.ProjectEditCoordinator;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.headless.GeneratedAssemblyScene;
import app.persistence.ProjectDeltas.ProjectSaveData;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameRecipes;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.material.MaterialDef;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;
import std.Observable;

/**
 * Narrow session bindings supplying generated extrusion-frame recipe, snapshot, and resize hooks
 * to `EditorExtrusionFrameSessionHost` without coupling `app` to `ExtrusionFrameEditing` adapters.
 */
typedef ExtrusionFrameBindings = {
  final edits:() -> ProjectEditCoordinator;
  final projectReference:() -> Null<String>;
  final projectPath:() -> Null<String>;
  final projectSaveData:(String) -> ProjectSaveData;
  final projectBaseline:() -> Null<Array<SceneObjectData>>;
  final setProjectBaseline:(Array<SceneObjectData>) -> Void;
  final recipeDocument:() -> Null<Document>;
  final setRecipeDocument:(Null<Document>) -> Void;
  final projectAssemblyDefinition:() -> Null<AssemblyDefinition>;
  final assemblyLocalCenters:() -> Null<Map<String, Array<Float>>>;
  final assemblyMetresPerUnit:() -> Float;
  final assemblyFaceDescriptors:() -> Map<String, String>;
  final assemblyRuntime:() -> Null<AssemblyState>;
  final projectPhysical:() -> Null<AssemblyPhysicalData>;
  final setProjectPhysical:(AssemblyPhysicalData) -> Void;
  final customMaterials:() -> Array<MaterialDef>;
  final generatedGeometry:() -> Map<String, GeometryData>;
  final extrusionSceneSurface:() -> ExtrusionSceneSurface;
  final refreshRecipeScene:() -> Void;
  final refreshGenerated:(Array<SceneObjectData>, Map<String, GeometryData>) -> Void;
  final configureAssembly:(AssemblyDefinition) -> Void;
  final installAssemblyRuntime:(AssemblyDefinition, AssemblyState, Map<String, Array<Float>>, Float,
    Null<Array<String>>, Null<Map<String, String>>) -> Void;
  final refreshAssemblyProperties:() -> Void;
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

/** The generated extrusion frame of the open recipe, backed by `DocumentSessionSurface` and `ExtrusionFrameBindings`. */
class EditorExtrusionFrameSessionHost implements ExtrusionFrameSessionSurface implements Observable {
  public function new(final session:DocumentSessionSurface, final bindings:ExtrusionFrameBindings) {}

  public var edits:ProjectEditCoordinator {
    get return bindings.edits();
  }
  public var projectReference:Null<String> {
    get return bindings.projectReference();
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get return bindings.recipeDocument();
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return bindings.projectAssemblyDefinition();
  }
  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get return bindings.extrusionSceneSurface();
  }

  public function extrusionAssemblyRuntime():Null<AssemblyState> return bindings.assemblyRuntime();
  public function assemblyUnitMetres():Float return bindings.assemblyMetresPerUnit();

  public function retainFrameRecipe(recipe:Document):Void {
    session.extensions.getOrCreate(ExtrusionFrameEditing.DOC_KEY,
      () -> ExtrusionFrameRecipes(() -> bindings.recipeDocument())).retain(recipe);
  }

  public function refreshRecipeSceneForEdit():Void bindings.refreshRecipeScene();

  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext {
    final reference = bindings.projectReference();
    if (reference == null) throw "Frame project has no source reference";
    final saved = bindings.projectSaveData(bindings.projectPath() ?? reference + ".materia");
    final baseline = bindings.projectBaseline();
    final definitionBefore = bindings.projectAssemblyDefinition();
    final centers = bindings.assemblyLocalCenters();
    final recipeBefore = bindings.recipeDocument();
    final runtime = bindings.assemblyRuntime();
    final physical = bindings.projectPhysical();
    if (baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    final before = GeneratedAssemblyScene {
      objects = baseline,
      geometryBySnapshot = bindings.generatedGeometry().copy(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = bindings.assemblyMetresPerUnit(),
      physical,
      recipeDocument = RecipeDocuments.encode(recipeBefore),
      faceDescriptorsByDefinition = bindings.assemblyFaceDescriptors()
    };
    return {
      saved: saved,
      before: before,
      recipeBefore: recipeBefore,
      runtime: runtime,
      materials: bindings.customMaterials()
    };
  }

  public function applyResizedFrame(payload:ResizedFramePayload):Void {
    final oldRecipe = bindings.recipeDocument();
    try {
      bindings.refreshGenerated(payload.data, payload.evaluated.geometryBySnapshot);
      bindings.setRecipeDocument(payload.recipe);
      bindings.setProjectBaseline(payload.evaluated.objects);
      bindings.configureAssembly(payload.definition);
      bindings.installAssemblyRuntime(payload.definition, payload.state, payload.evaluated.localCentersByDefinition,
        payload.evaluated.metresPerUnit, payload.dependentJointIds, payload.evaluated.faceDescriptorsByDefinition);
      bindings.setProjectPhysical(payload.evaluated.physical);
      bindings.refreshAssemblyProperties();
    } catch (failure:Exception) {
      bindings.setRecipeDocument(oldRecipe);
      throw failure;
    }
  }
}
