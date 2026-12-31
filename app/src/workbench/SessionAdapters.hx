package app.workbench;

import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import app.persistence.SceneCodec.SensorRecordSource;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import haxeon.ui.editing.EditorDocument;
import materia.cad.parametric.Document;
import materia.cad.ui.CadSessionSlots;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.MachineArtifacts.SavedRecipeReconciler;
import materia.machine.ui.EditorExtrusionFrameSessionHost.ExtrusionFrameBindingsSlot;
import materia.machine.ui.ProcessJobCapabilities;
import materia.machine.ui.RecipeDocuments;
import materia.sim.blueprint.ui.BlueprintSessionKit;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.ui.EditorMachineDocument;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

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
  public final machine:EditorMachineDocument;
  public var simulation:SimulationProjectHost {
    get return session.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");
  }

  public function new(final session:ProjectDocumentSession) {
    contributors = SessionContributors(session);
    machine = EditorMachineDocument(session, () -> contributors.attachedPayloads());
  }

  /**
   * Binds non-disposable host inputs into `session.extensions` before `plugins.notifySessionInit(session)`
   * runs on session creation and after `ProjectSessionLifecycle.replace` clears `session.extensions`.
   */
  public function bindExtensionInputs():Void {
    CadSessionSlots.bindBlueprintCache(session, session.sharedBlueprintCache);
    CadSessionSlots.bindMaterials(session, () -> session.customMaterials);
    BlueprintSessionKit.bindHostBindings(session, {designProject: () -> session.designProject});
    ExtrusionFrameBindingsSlot.bind(session, {
      projectSaveData: destination -> session.projectSaveData(destination),
      recipeDocument: () -> session.recipeDocument,
      setRecipeDocument: recipe -> session.setRecipeDocument(recipe)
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
  public function attachGeneratedJobs(generated:MachineScene):Void
    ProcessJobCapabilities.attachGenerated((kind, capability) -> _ = contributors.attachCapability(kind, capability),
      generated);

  /** Closes the recipe of a document that is going away, after its scene. */
  public function closeRecipe(recipe:Null<Document>):Void RecipeDocuments.forgetAndClose(recipe);
}
