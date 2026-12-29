package app.workbench;

import materia.sim.blueprint.ui.BlueprintSessionKit;
import app.core.workbench.DocumentLifecycleContributor.DocumentBoundState;
import materia.bim.ui.EditorBimOpenHost;
import materia.sim.ui.EditorMachineDocument;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectMaterializer.SavedRecipeReconciler;
import app.persistence.SceneCodec.SensorRecordSource;
import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import materia.cad.ui.HxonPartProject;
import materia.machine.ui.ProcessJobCapabilities;
import materia.machine.ui.RecipeDocuments;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameRecipes;
import haxeon.ui.editing.EditorDocument;
import app.core.project.ProjectEditCoordinator;
import app.project.ProjectAssemblyController;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.project.ProjectSceneInstaller;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.Document;
import materia.machine.ui.ExtrusionFrameEditing;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.material.MaterialDef;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorMembers;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import hobber.ui.HobbingScenarioState;
import materia.sim.ui.MachineArtifactState;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Observable;

/**
 * What each domain reads and edits of one `ProjectDocumentSession`. One object per domain for the life of the session,
 * so a domain can keep its surface and compare it.
 */
class SessionSurfaces {
  public final bim:EditorBimOpenHost;
  public final assemblies:BlueprintSessionKit;
  public final contributors:SessionContributors;
  public final extrusionFrame:SessionExtrusionFrameAdapter;
  public final machine:EditorMachineDocument;
  public final simulation:SessionSimulationAdapter;

  public function new(final session:ProjectDocumentSession) {
    contributors = SessionContributors(session);
    bim = EditorBimOpenHost(session, session.sharedBlueprintCache);
    assemblies = BlueprintSessionKit(session, session, {cache: session.sharedBlueprintCache,
      designProject: () -> session.designProject,
      applyAssembly: (definition, state, centers, metresPerUnit, physical) -> {
        session.setProjectPhysical(physical);
        session.configureAssembly(session.scene, definition);
        session.installAssemblyRuntime(definition, state, centers, metresPerUnit);
      },
        localCenters: () -> session.assemblyLocalCentersByDefinition}, contributors);
    extrusionFrame = SessionExtrusionFrameAdapter(session);
    machine = EditorMachineDocument(session, () -> contributors.attachedPayloads());
    simulation = SessionSimulationAdapter(session, contributors);
  }

  /**
   * Puts the document's bound state and the surfaces that workbenches look up into `session.extensions`, again after a
   * replaced document.
   */
  public function register(state:DocumentBoundState):Void {
    state.bind(session);
    bim.register();
    assemblies.register();
    session.extensions.set<ExtrusionFrameSessionSurface>(ExtrusionFrameEditing.SESSION_KEY, extrusionFrame);
    session.extensions.set<SimulationProjectHost>(SimulationHostServices.PROJECT, simulation);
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
      return editorScene.cad;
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

/** The project as the simulation builds and runs it. */
class SessionSimulationAdapter extends SessionContributorMembers implements SimulationProjectHost {
  public function new(final session:ProjectDocumentSession, contributors:SessionContributors) {
    super(contributors);
  }

  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get return session.projectAssemblyDefinition;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get return session.projectAssemblyState;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get return session.projectPhysical;
  }
  public var customMaterials:Array<MaterialDef> {
    get return session.customMaterials;
  }
  public var robotMotions:Array<RobotMotionTrack> {
    get return session.robotMotions;
  }
  public var mobileBase:Null<SceneArtifactMobileBase> {
    get return session.mobileBase;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get return MachineArtifactState.existing(session)?.missions;
  }
  public var robotTools:Array<SceneArtifactRobotTool> {
    get return session.robotTools;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get return MachineArtifactState.existing(session)?.robotSensors ?? [];
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get return MachineArtifactState.existing(session)?.machineMotion;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get return MachineArtifactState.existing(session)?.controllers ?? [];
  }
  public var artifactExtensions:Array<SceneArtifactExtension> {
    get return session.artifactExtensions;
  }
  public var signals:Array<SceneArtifactCellSignal> {
    get return session.signals;
  }
  public var hobbingScenario:Null<String> {
    get return HobbingScenarioState.existing(session)?.scenario;
    set(value) {
      HobbingScenarioState.of(session).scenario = value;
      return value;
    }
  }

  public function simulationScene():SimulationSceneHost return session.scene.simulated;
  public function assemblyUnitMetres():Float return session.assemblyUnitMetres();
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String>
    return session.assemblyFaceDescriptorsFor(definitionId);
  public function assemblyStateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState
    return ProjectAssemblyController.assemblyStateAt(session, definition, record);
  public function assemblySceneId(occurrenceId:String):String return session.assemblySceneId(occurrenceId);
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return session.assemblyPreviewCenter(definitionId);
  public function sessionProviders() return WorkbenchSessionProviders.collect(session.workbenches());
}
