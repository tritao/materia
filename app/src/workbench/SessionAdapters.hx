package app.workbench;

import app.core.project.ProjectEditCoordinator;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectMaterializer.SavedRecipeReconciler;
import app.persistence.SceneCodec.SensorRecordSource;
import app.project.ProjectAssemblyController;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import haxeon.ui.editing.EditorDocument;
import materia.assembly.AssemblyDefinition;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.cad.ui.CadSessionSlots;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.ui.ExtrusionFrameEditing;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameRecipes;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.machine.ui.ProcessJobCapabilities;
import materia.machine.ui.RecipeDocuments;
import materia.sim.blueprint.ui.AssemblyPresentationStore;
import materia.sim.blueprint.ui.BlueprintSessionKit;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.ui.EditorMachineDocument;
import materia.sim.ui.EditorSimulationProjectHost.SimulationProjectBindings;
import materia.sim.ui.EditorSimulationProjectHost.SimulationProjectBindingsSlot;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Observable;

/**
 * Per-session domain surface bindings for one `ProjectDocumentSession`.
 *
 * Non-disposable host inputs are bound via `bindExtensionInputs()` before
 * `plugins.notifySessionInit(session)` runs (both on session construction and after
 * `ProjectSessionLifecycle.replace` clears `session.extensions`), so each owning
 * `EditorExtension` registers its own per-document session surface (`bim`, `assemblies`,
 * `extrusionFrame`, `simulation`, `hobber.scenario-source`).
 */
class SessionSurfaces {
  public final contributors:SessionContributors;
  public final extrusionFrame:SessionExtrusionFrameAdapter;
  public final machine:EditorMachineDocument;
  final simulationBindings:SimulationProjectBindings;

  public var simulation:SimulationProjectHost {
    get return session.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");
  }

  public function new(final session:ProjectDocumentSession) {
    contributors = SessionContributors(session);
    extrusionFrame = SessionExtrusionFrameAdapter(session);
    machine = EditorMachineDocument(session, () -> contributors.attachedPayloads());
    simulationBindings = SimulationProjectBindings(() -> session.projectPhysical,
      () -> session.customMaterials,
      contributors.attachedContributorRecords,
      session.assemblyFaceDescriptorsFor,
      (definition, record) -> ProjectAssemblyController.assemblyStateAt(session, definition, record),
      session.assemblyPreviewCenter);
  }

  /**
   * Binds non-disposable host inputs into `session.extensions` before `plugins.notifySessionInit(session)`
   * runs on session creation and after `ProjectSessionLifecycle.replace` clears `session.extensions`.
   */
  public function bindExtensionInputs():Void {
    CadSessionSlots.bindBlueprintCache(session, session.sharedBlueprintCache);
    CadSessionSlots.bindMaterials(session, () -> session.customMaterials);
    BlueprintSessionKit.bindHostBindings(session, {cache: session.sharedBlueprintCache,
      designProject: () -> session.designProject,
      applyAssembly: (definition, state, centers, metresPerUnit, physical) -> {
        session.setProjectPhysical(physical);
        session.configureAssembly(session.scene, definition);
        session.installAssemblyRuntime(definition, state, centers, metresPerUnit);
      },
        localCenters: () -> session.assemblyLocalCentersByDefinition});
    ExtrusionFrameEditing.bindSession(session, extrusionFrame);
    SimulationProjectBindingsSlot.bind(session, simulationBindings);
    AssemblyPresentationStore.bind(session, {
      definition: () -> session.projectAssemblyDefinition,
      generated: () -> session.generatedPresentation,
      authored: () -> session.authoredPresentation,
      current: () -> session.presentation,
      setAuthored: next -> session.authoredPresentation = next,
      setCurrent: next -> session.setPresentation(next),
      applyEdit: (label, apply,
        undo) -> session.document.apply(haxeon.ui.editing.EditHistory.EditOperation(label, apply,
        undo)),
      runtimeState: () -> session.assemblyRuntime
    });
  }

  /** The state the composed extensions keep with `document`, such as its sensors. */
  public function createDocumentState(document:EditorDocument, ?records:Any, empty:Bool = false):DocumentBoundState
    return session.lifecycle.createDocumentState(document, records, empty);

  /** That state as scene files store it, or null. */
  public function documentRecords():Null<SensorRecordSource> {
    final found = session.lifecycle.documentRecords(session);
    return found == null ? null : {records: () -> found};
  }

  /** Opens `source` as a part document of the session. */
  public function openPart(absolute:Null<String>, source:String):Void {
    final owner = ProjectDocumentSession.createDocument();
    var createdScene:Null<EditorScene> = null;
    final opened = HxonPartProject.openWith(source, owner, (item, doc, meshes) -> {
      final editorScene = EditorScene([item], doc, null, GeneratedMeshes(meshes), plugins: session.plugins,
        objectKinds: session.objectKinds);
      createdScene = editorScene;
      return SceneCadAdapter.of(editorScene);
    });
    final partScene = createdScene ?? throw Exception("Expected EditorScene");
    try session.replaceDocument({
      scene: partScene,
      sensors: createDocumentState(owner, empty: true),
      file: absolute,
      ownership: null,
      document: owner,
      preserveRuntime: false
    })
    catch (failure:Exception) {
      opened.part.close();
      throw failure;
    }
  }

  public function decodeRecipe(text:Null<String>):Null<Document> return RecipeDocuments.decode(text);
  public function encodeRecipe(recipe:Null<Document>):Null<String> return RecipeDocuments.encode(recipe);
  public function recipeReconciler():SavedRecipeReconciler return RecipeDocuments.materializerReconciler();

  /** Attaches the machine jobs that a generated project carries. */
  public function attachGeneratedJobs(generated:GeneratedAssemblyScene):Void
    ProcessJobCapabilities.attachGenerated((kind, capability) -> _ = contributors.attachCapability(kind, capability),
      generated);

  /** Closes the recipe of a document that is going away, after its scene. */
  public function closeRecipe(recipe:Null<Document>):Void ExtrusionFrameEditing.forgetAndCloseRecipe(recipe);
}

/** The generated extrusion frame of the open recipe. */
class SessionExtrusionFrameAdapter implements ExtrusionFrameSessionSurface implements Observable {
  final session:ProjectDocumentSession;

  public function new(session:ProjectDocumentSession) this.session = session;

  public var edits:ProjectEditCoordinator {
    get return session.edits;
  }
  public var projectReference:Null<String> {
    get return session.projectReference;
  }
  @:borrowed public var recipeDocument:Null<Document> {
    get return session.recipeDocument;
  }
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get return session.scene.extrusion;
  }

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool
    return ExtrusionFrameEditing.applyRecipeEdit(this, label, change);
  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<ExtrusionTarget>
    return ExtrusionFrameEditing.extrusionTarget(this, sceneId);
  public function extrusionAssemblyRuntime():Null<AssemblyState> return session.assemblyRuntime;
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();
  public function retainFrameRecipe(recipe:Document):Void {
    session.extensions.getOrCreate(ExtrusionFrameEditing.DOC_KEY,
      () -> ExtrusionFrameRecipes(() -> session.recipeDocument)).retain(recipe);
  }
  public function refreshRecipeSceneForEdit():Void ProjectPersistence.refreshRecipeScene(session);

  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext {
    final reference = session.projectReference;
    if (reference == null) throw "Frame project has no source reference";
    final saved = session.projectSaveData(session.path ?? reference + ".materia");
    final baseline = session.projectBaseline;
    final definitionBefore = session.projectAssemblyDefinition;
    final centers = session.assemblyLocalCentersByDefinition;
    final recipeBefore = session.recipeDocument;
    final runtime = session.assemblyRuntime;
    final physical = session.projectPhysical;
    if (baseline == null || definitionBefore == null || centers == null || recipeBefore == null
      || runtime == null || physical == null) {
      throw "Frame project snapshot is incomplete";
    }
    final before = GeneratedAssemblyScene {
      objects = baseline,
      geometryBySnapshot = session.scene.generatedGeometry.copy(),
      assemblyDefinition = definitionBefore,
      assemblyState = runtime.record(),
      localCentersByDefinition = centers,
      metresPerUnit = session.assemblyMetresPerUnit,
      physical,
      recipeDocument = RecipeDocuments.encode(recipeBefore),
      faceDescriptorsByDefinition = session.assemblyFaceDescriptors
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
    final oldRecipe = session.recipeDocument;
    try {
      session.scene.refreshGenerated(payload.data, payload.evaluated.geometryBySnapshot);
      session.setRecipeDocument(payload.recipe);
      session.projectBaseline = payload.evaluated.objects;
      session.configureAssembly(session.scene, payload.definition);
      session.installAssemblyRuntime(payload.definition, payload.state, payload.evaluated.localCentersByDefinition,
        payload.evaluated.metresPerUnit, {
          dependentJointIds: payload.dependentJointIds,
          faceDescriptors: payload.evaluated.faceDescriptorsByDefinition
        });
      session.setProjectPhysical(payload.evaluated.physical);
      session.scene.refreshAssemblyProperties();
    } catch (failure:Exception) {
      session.setRecipeDocument(oldRecipe);
      throw failure;
    }
  }
}
