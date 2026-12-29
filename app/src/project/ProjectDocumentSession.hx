package app.project;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectMaterializer;
import app.persistence.DesignFiles;
import app.persistence.DesignProject;
import app.persistence.ProjectDeltas;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.ScenePaths;

import app.core.editor.ObjectKindRegistry;
import app.core.project.ProjectEditCoordinator;
import app.core.ui.SceneSurface;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import app.persistence.ProjectSceneRecord.ProjectFieldOverride;
import app.project.ProjectSessionLifecycle.GeneratedSimulationData;
import app.project.ProjectSessionLifecycle.SessionReplacement;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.scene.EditorScene;
import app.workbench.BuiltinWorkbenches;
import materia.bim.ui.ArchitectureSession;
import materia.bim.ui.BimDocumentOpeners.BimOpenHost;
import materia.bim.ui.SiteSession;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.parametric.GeometricConnectors.PlanarFaceDescriptor;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditorDocument;
import materia.machine.ui.ExtrusionFrameEditing;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameResizeContext;
import materia.machine.ui.ExtrusionFrameEditing.ExtrusionFrameSessionSurface;
import materia.machine.ui.ExtrusionFrameEditing.ResizedFramePayload;
import materia.machine.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.machine.ui.ExtrusionPlacement.ExtrusionTarget;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.project.LiveDisplay.LiveJog;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactSheet;
import materia.project.SceneSourceMap.SceneNavigation;
import materia.material.MaterialDef;
import nativekit.scene.GeometryData;
import materia.project.authoring.ComponentAssembly.AssemblyParameterState;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.scene.HxonFileWatcher;
import materia.project.scene.ProjectSceneId;
import materia.project.scene.SceneObjectData;
import materia.sim.blueprint.ui.BlueprintAssemblyController;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneInstall;
import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintSceneTarget;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.sim.blueprint.ui.FamilyDraft;
import materia.sim.blueprint.ui.ProjectSessionVariants;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributorHost;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSummary;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SessionProviderCapability.WorkbenchSessionProviders;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.DocumentVariant;

/** Owns the current document; unsuccessful I/O leaves it and its history intact. */
class ProjectDocumentSession implements DocumentSessionSurface implements BimOpenHost implements BlueprintOpenHost implements SessionContributorHost implements ExtrusionFrameSessionSurface implements MachineDocumentSurface implements SimulationProjectHost implements ProjectVariantSessionSurface implements Observable implements std.Disposable {
  public static inline final MAX_HISTORY_OPERATIONS:Int = 1000;
  public static inline final MAX_HISTORY_ESTIMATED_BYTES:Int = 64 * 1024 * 1024;

  /** Document session extension slot storing the shared design project context. */
  static final DESIGN_PROJECT_KEY = ExtensionKey<DesignProject>("project.design-project", raw -> raw as? DesignProject);

  public final extensions = ExtensionMap();
  public var sceneSurface:SceneSurface {
    get return scene;
  }
  public var documentOwner:Null<WorkbenchDocumentOwner> {
    get return architecture;
  }

  public function hasScriptOwnership():Bool return scriptOwnership != null;
  public function designProjectName():Null<String> return designProject?.name;

  public private(set) var document:EditorDocument;
  public private(set) var edits:ProjectEditCoordinator;
  public private(set) var scene:EditorScene;
  public private(set) var sensors:SensorConfiguration;
  public private(set) var recipeDocument:Null<materia.cad.parametric.Document> = null;
  internal final retainedFrameRecipes:Array<materia.cad.parametric.Document> = [];
  public private(set) var path:Null<String> = null;
  public private(set) var generation:Int = 0;
  public private(set) var scriptOwnership:Null<ScriptOwnership> = null;
  public private(set) var projectReference:Null<String> = null;
  /** Selected configuration or study in the source project. */
  public private(set) var projectVariant:Null<String> = null;
  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public var projectFilePath:Null<String> {
    get return ProjectSessionVariants.projectFilePath(designProject?.path, projectReference);
  }
  /** Resolved active design variant ID (e.g. `"mount-plate"`, `"calibration-cube"`), or null for the bare root. */
  public var activeVariantId:Null<String> {
    get return projectVariant;
  }
  /** Declarative variants declared by the open `materia.project.hxon` design project. */
  public var availableVariants:Array<ProjectVariantSummary> {
    get return ProjectDocumentLoader.availableVariants(designProject);
  }
  /** Optional listener notified after `switchDesignVariant(...)` installs a new variant (or bare root). */
  public var onVariantChanged:Null<(Null<String>) -> Void> = null;
  /** Attached overlay document paths active for the open declarative project variant. */
  public var attachedDocuments:Array<String> {
    get return ProjectSessionVariants.attachedDocumentPaths(this);
  }
  internal var initialAssemblyState:Null<AssemblyStateRecord> = null;
  /** Source definition bound to the runtime; compiled models own a separate snapshot. */
  internal var assemblyRuntimeDefinition:Null<AssemblyDefinition> = null;
  public private(set) var presentationGeometryFingerprint:String = "";
  public private(set) var navigation:Null<Array<SceneNavigation>> = null;
  public private(set) var presentation:Null<AssemblyPresentation> = null;
  internal var generatedPresentation:Null<AssemblyPresentation>;
  internal var authoredPresentation:Null<AuthoredPresentation>;
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition> = null;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord> = null;
  internal var assemblyDragPreview:Null<AssemblyStateRecord> = null;
  /**
   * The joint state the scene shows right now: the state a drag in the scene is previewing, else the recorded one.
   */
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get return assemblyDragPreview ?? projectAssemblyState;
  }

  public private(set) var projectPhysical:Null<AssemblyPhysicalData> = null;
  /** Face descriptors written by the project generator for one assembly definition. */
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String>
    return definitionId == null ? null : assemblyFaceDescriptors.get(definitionId);

  /** Measured planar faces, in the CAD coordinate frame and units of the part. */
  public function assemblyPlanarFacesFor(definitionId:String):Null<Array<PlanarFaceDescriptor>> {
    final descriptors = assemblyFaceDescriptorsFor(definitionId);
    return descriptors == null ? null : GeometricConnectors.planarFaces(descriptors);
  }

  /** Preview centre in assembly CAD units; multiply by assemblyUnitMetres() for scene metres. */
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>
    return assemblyLocalCentersByDefinition?.get(definitionId)?.copy();

  public private(set) var customMaterials:Array<MaterialDef> = [];
  public private(set) var robotMotions:Array<RobotMotionTrack> = [];
  /** The project's assembly is a wheeled robot that drives on the floor in the simulation. */
  public private(set) var mobileBase:Null<SceneArtifactMobileBase> = null;
  /** One program per robot controller, or null when the project ships none. */
  public private(set) var missions:Null<Array<SceneArtifactMission>> = null;
  /** The tools the project's robot works with, simulated on their links. */
  public private(set) var robotTools:Array<SceneArtifactRobotTool> = [];
  /** The sensors on the project's robot, simulated where their parts mount them. */
  public private(set) var robotSensors:Array<SceneArtifactRobotSensor> = [];
  public var hobbingScenario:Null<String> = null;
  public private(set) var machineMotion:Null<SceneArtifactMachineMotion> = null;
  public private(set) var controllers:Array<SceneArtifactCellController> = [];
  public private(set) var sheets:Array<SceneArtifactSheet> = [];
  public private(set) var signals:Array<SceneArtifactCellSignal> = [];
  internal var assemblyRuntime:Null<AssemblyState> = null;
  internal var assemblyFaceDescriptors:Map<String, String> = Map();
  internal var assemblyRevision:Int = 0;

  internal var assemblyLocalCentersByDefinition:Null<Map<String, Array<Float>>> = null;
  internal var assemblyMetresPerUnit:Float = 1.0;
  internal final assemblyOccurrenceIds:Map<String, Bool> = Map();
  internal final assemblyDependentJoints:Map<String, Bool> = Map();
  internal var projectBaseline:Null<Array<SceneObjectData>> = null;
  internal var staleProjectEdits:Array<String> = [];
  internal var staleProjectRecord:Null<ProjectSceneRecord> = null;
  public function staleEdits():ReadonlyArray<String> return staleProjectEdits;
  public function discardStaleEdits():Bool return ProjectSessionLifecycle.discardStaleEdits(this);
  /** Non-blocking notice when the open HXON file changed on disk while unsaved local edits exist. */
  public private(set) var externalChangeNotice:Null<String> = null;
  internal function setPath(value:Null<String>):Void path = value;
  internal function setSensors(value:SensorConfiguration):Void sensors = value;
  internal function setDesignProject(value:Null<DesignProject>):Void extensions.set(DESIGN_PROJECT_KEY, value);
  internal function setLoadedMaterialsAndMotions(materials:Array<MaterialDef>, motions:Array<RobotMotionTrack>):Void {
    customMaterials = materials;
    robotMotions = motions;
  }
  internal function setVariant(value:Null<DocumentVariant>):Void variant = value;
  internal function setRecipeDocument(value:Null<materia.cad.parametric.Document>):Void recipeDocument = value;
  internal function setProjectReference(value:Null<String>):Void projectReference = value;
  internal function setProjectVariant(value:Null<String>):Void projectVariant = value;

  public function openProjectPath():Null<String> return designProject?.path;

  @:borrowed public function blueprintCache():CompiledBlueprintCache return sharedBlueprintCache;

  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void
    ProjectSceneInstaller.installSceneRecords(this, records, meshes, absolute, viewOnly);

  public function installEmptyOverlay(absolute:Null<String>):Void
    ProjectSceneInstaller.installEmptyOverlay(this, absolute);

  public function createBlueprintDocument():EditorDocument return createDocument();

  public function installBlueprintScene(install:BlueprintSceneInstall):BlueprintSceneTarget
    return ProjectSceneInstaller.installBlueprintScene(this, install);

  public function applyBlueprintAssembly(definition:Null<AssemblyDefinition>, state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>, metresPerUnit:Float,
      physical:Null<AssemblyPhysicalData>):Void
    ProjectSceneInstaller.applyBlueprintAssembly(this, definition, state, centers, metresPerUnit, physical);

  public function assemblyLocalCenters():Null<Map<String, Array<Float>>> return assemblyLocalCentersByDefinition;

  internal function attachOverlayDocuments(specs:Array<{path:String, kind:String}>):Void
    ProjectSessionVariants.attachOverlayDocuments(this, this, specs);

  internal function setPresentationGeometryFingerprint(value:String):Void presentationGeometryFingerprint = value;
  internal function setNavigation(value:Null<Array<SceneNavigation>>):Void navigation = value;
  internal function setPresentation(value:Null<AssemblyPresentation>):Void presentation = value;
  internal function setProjectAssemblyDefinition(value:Null<AssemblyDefinition>):Void
    projectAssemblyDefinition = value;
  internal function setProjectAssemblyState(value:Null<AssemblyStateRecord>):Void projectAssemblyState = value;
  internal function setProjectPhysical(value:Null<AssemblyPhysicalData>):Void projectPhysical = value;
  internal function setExternalChangeNotice(value:Null<String>):Void externalChangeNotice = value;
  internal function bumpGeneration():Void generation++;

  internal function setGeneratedSimulationData(data:GeneratedSimulationData):Void {
    projectPhysical = data.physical;
    robotMotions = data.motions == null ? [] : data.motions.copy();
    mobileBase = data.mobile;
    missions = data.work?.copy();
    robotTools = data.tools == null ? [] : data.tools.copy();
    robotSensors = data.sensors == null ? [] : data.sensors.copy();
    machineMotion = data.machine;
    hobbingScenario = data.machine?.hobbing?.scenario;
    controllers = data.cellControllers == null ? [] : data.cellControllers.copy();
    signals = data.cellSignals == null ? [] : data.cellSignals.copy();
    sheets = data.sheetStocks == null ? [] : data.sheetStocks.copy();
  }

  /** Application-owned runtime cleanup invoked only after replacement data validates. */
  public var beforeReplace:Null<() -> Void> = null;

  @:unobservable internal var publication:Null<FamilyDraft>;

  /** Explicit host allowlists remain closed to editor additions. */
  public function familyDraft():Null<FamilyDraft> return ProjectSessionLifecycle.familyDraft(this);

  public final plugins:EditorPluginBundle;
  final standardWorkbenches:WorkbenchRegistry;
  public final objectKinds:ObjectKindRegistry;

  public function new(internal final demoContent:Bool = true, ?plugins:EditorPluginBundle) {
    this.plugins = plugins ?? BuiltinWorkbenches.defaultBundle();
    standardWorkbenches = this.plugins.createWorkbenches();
    objectKinds = this.plugins.createObjectKinds(standardWorkbenches);
    document = createDocument();
    edits = ProjectEditCoordinator(document);
    scene = EditorScene(demoContent ? null : [], document, plugins: this.plugins, objectKinds:);
    sensors = SensorConfiguration(null, document);
  }

  /** Source name before applying the document's explicit label override. */
  public function generatedName(id:String):Null<String> return ProjectSessionLifecycle.generatedName(this, id);

  public function resetName(id:String):Bool return ProjectSessionLifecycle.resetName(this, id);

  public function newDocument():Void ProjectSessionLifecycle.newDocument(this);

  /** An untitled part, with its first sketch open for drawing. */
  public function newPart():Void ProjectSessionLifecycle.newPart(this);

  @:borrowed public var architecture:Null<ArchitectureSession> {
    get return extensions.get(ArchitectureSession.DOC_KEY);
  }
  @:borrowed public var site:Null<SiteSession> {
    get return extensions.get(SiteSession.DOC_KEY);
  }
  @:unobservable internal var fileWatcher:Null<HxonFileWatcher> = null;

  /** The open document's workbenches. A building brings its own, so opening one changes the registry. */
  public function workbenches():WorkbenchRegistry return architecture?.workbenches ?? standardWorkbenches;

  // ---- Headless simulation host ----
  public function simulationScene():SimulationSceneHost return scene;
  public function assemblyStateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState
    return ProjectAssemblyController.assemblyStateAt(this, definition, record);
  public function sessionProviders() return WorkbenchSessionProviders.collect(workbenches());

  public function workbenchContext(?files:SceneFileDialogs):WorkbenchContext
    return ProjectSessionLifecycle.workbenchContext(this, files);

  public function newBuilding(name:String):Void ProjectSessionLifecycle.newBuilding(this, name);

  /** The files behind a composed document: its complete base, and the variants on top. Saving writes the last one only. */
  public private(set) var variant:Null<DocumentVariant> = null;

  /** Whether the currently open document was loaded from a `DocumentVariant` overlay file. */
  public var isVariantDocument:Bool {
    get return variant != null;
  }

  /** Path of the active variant overlay file on disk, or null when not opened from a variant. */
  public var variantSourcePath:Null<String> {
    get return variant?.active?.path;
  }

  /** Path of the complete base document beneath this variant stack, or null when not opened from a variant. */
  public var variantBasePath:Null<String> {
    get {
      final layers = variant;
      return layers == null || layers.layers.length == 0 ? null : layers.layers[0].path;
    }
  }

  /** Reads a design with the files it builds on. Null for a complete document. */
  internal static function loadVariantSafe(absolute:String):Result<Null<DocumentVariant>, String>
    return DesignFiles.loadVariant(absolute);

  /** The text of the design file when it was last read or written here. A variant keeps the text of each layer instead. */
  internal var savedSource:Null<String>;

  /** Why the active variant file cannot hold this text of the document, or null when it can. */
  public function variantProblem(source:String):Null<String> return switch variant?.revise(source) {
    case Err(reason): reason;
    default: null;
  };

  @:unobservable public final sharedBlueprintCache:CompiledBlueprintCache = CompiledBlueprintCache(128);
  @:borrowed public var blueprintAssembly:Null<BlueprintAssemblySession> {
    get return extensions.get(BlueprintAssemblySession.DOC_KEY);
  }
  internal function openDesign(absolute:Null<String>, source:String, ?parts:Map<String, String>, ?owner:DesignProject,
      ?importBase:String):Void ProjectDocumentLoader.openDesign(this, absolute, source, parts, owner, importBase);

  /** Scene object ID for an assembly occurrence (`blueprint:<id>` for blueprint assemblies, `project:<id>` otherwise). */
  public function assemblySceneId(occurrenceId:String):String
    return blueprintAssembly != null ? BlueprintScene.objectId(occurrenceId) : ProjectSceneId.of(occurrenceId);

  /** Assembly occurrence ID owned by `sceneId`, or null when outside the active assembly namespace. */
  public function assemblyOccurrenceId(sceneId:String):Null<String> {
    if (blueprintAssembly != null) {
      return sceneId.startsWith(BlueprintScene.OBJECT_PREFIX)
        ? sceneId.removePrefix(BlueprintScene.OBJECT_PREFIX) : null;
    }
    return ProjectSceneId.occurrence(sceneId);
  }

  /** Re-discover project `.part.hxon` files and retry unresolved packages in the active blueprint assembly. */
  public function retryBlueprintRegistry():Result<EvaluatedAssembly, String>
    return BlueprintAssemblyController.retryBlueprintRegistry(this);

  /** Dismiss any pending external-file-change notice without overwriting unsaved edits. */
  public function dismissExternalChangeNotice():Void externalChangeNotice = null;

  /**
   * Start (or update) a session-owned native OS `HxonFileWatcher` watching all directories for the
   * open `.hxon` document (and its imported kits, variant layers, or site buildings).
   */
  public function startFileWatch(?onWake:() -> Void):Bool
    return ProjectExternalReloadController.startFileWatch(this, onWake);

  /** Synchronize the session-owned watcher, if active, with the current document's watched directories. */
  public function syncFileWatch():Bool return ProjectExternalReloadController.syncFileWatch(this);

  /** Whether a session-owned OS file watcher is currently active. */
  public function isWatchingFiles():Bool return fileWatcher != null && fileWatcher.isWatching();

  /** Stop the session-owned OS file watcher without disposing the session. */
  public function stopFileWatch():Void {
    fileWatcher?.stop();
  }

  /** Drain and apply any queued OS file-watcher changes on the caller's tick. */
  public function pollFileWatch():Bool return ProjectExternalReloadController.pollFileWatch(this);

  /** Directories watched for live external HXON hot-reload of the currently open document. */
  public function watchedHxonDirectories():Array<String>
    return ProjectExternalReloadController.watchedHxonDirectories(this);

  /** Explicitly reload the active HXON document from disk, discarding unsaved local edits. */
  public function reloadFromDisk():Bool return ProjectExternalReloadController.reloadFromDisk(this);

  /**
   * Apply externally modified `.hxon` file events on the UI thread. Self-triggered saves are
   * suppressed by comparing disk text against the open buffer; dirty root buffers are never
   * clobbered and instead publish `externalChangeNotice`.
   */
  public function applyExternalHxonChanges(changedPaths:Array<String>, rescan:Bool = false):Bool
    return ProjectExternalReloadController.applyExternalHxonChanges(this, changedPaths, rescan);

  /** Target occurrence or variant ID for the active blueprint assembly, or null. */
  public function selectedBlueprintTarget():Null<String>
    return BlueprintAssemblyController.selectedBlueprintTarget(this);

  /** Inspect the currently selected occurrence or variant when a blueprint assembly is active. */
  public function inspectSelected():Null<Result<Array<AssemblyParameterState>, String>>
    return BlueprintAssemblyController.inspectSelected(this);

  internal function openPart(absolute:Null<String>, source:String):Void
    ProjectDocumentLoader.openPart(this, absolute, source);

  public var designProject:Null<DesignProject> {
    get return extensions.get(DESIGN_PROJECT_KEY);
  }

  /** Open the exact text checked by ProjectKit without a second, unbounded file read. */
  public function openLinked(selection:DesignProject.DesignSelection):Void
    ProjectDocumentLoader.openLinked(this, selection);

  internal function attachProject(project:DesignProject):Void {
    setDesignProject(project.links.exists(link -> project.location(link) == path) ? project : null);
  }

  /** Open a linked `.project.hxon` design project or HXON document. */
  public function openProject(file:String):Bool return tryOpenDesign(file);

  /** Open a linked `.project.hxon` design project using an optional declarative `variant` ID. */
  public function openDesignVariant(file:String, ?variantId:String):Bool
    return ProjectDocumentLoader.openDesignVariant(this, file, variantId);

  /**
   * Switch the active declarative variant of the open `materia.project.hxon` design project.
   * Passing `null` (or `"default"` when no `"default"` variant is declared) switches to the bare root
   * document with no attached overlays. Preserves the open root assembly when unchanged and leaves
   * zero OCCT handle leaks.
   */
  public function switchDesignVariant(variantId:Null<String>):Result<Void, String>
    return ProjectDocumentLoader.switchDesignVariant(this, variantId);

  public function tryOpenDesign(file:String):Bool return ProjectDocumentLoader.tryOpenDesign(this, file);

  public function open(file:String):Void ProjectDocumentLoader.open(this, file);

  /** Open a bundled example as an untitled document so Save requests a new path. */
  public function openExample(file:String):Void ProjectDocumentLoader.openExample(this, file);

  /** Transfer an unsaved document across a development module reload. */
  public function liveState():String return ProjectPersistence.liveState(this);

  public function restoreLiveState(value:String):Void ProjectPersistence.restoreLiveState(this, value);

  internal function openContent(absolute:String, text:String, ?snapshot:ProjectManifestSnapshot):Void
    ProjectDocumentLoader.openContent(this, absolute, text, snapshot);

  public function openScript(reference:String):ScriptMaterialization
    return ProjectDocumentLoader.openScript(this, reference);

  /** Open everything a project's generator made, retaining its source manifest. */
  public function openGeneratedProject(generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void
    ProjectPersistence.openGeneratedProject(this, generated, manifestPath);

  /** Open generated geometry while retaining its source manifest. */
  public function openGeneratedScene(data:Array<SceneObjectData>,
      ?options:ProjectPersistence.GeneratedSceneOptions):Void
    ProjectPersistence.openGeneratedScene(this, data, options);

  public static function projectFile(absolute:String, reference:String):String
    return ScenePaths.referenced(absolute, reference);

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<ExtrusionTarget>
    return ExtrusionFrameEditing.extrusionTarget(this, sceneId);

  internal function configureAssembly(target:EditorScene, definition:Null<AssemblyDefinition>):Void
    ProjectAssemblyController.configureAssembly(this, target, definition);

  internal function installAssemblyRuntime(definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      ?options:ProjectAssemblyController.AssemblyRuntimeOptions):Void
    ProjectAssemblyController.installAssemblyRuntime(this, definition, state, centers, metresPerUnit, options);

  /** Change a tree-joint coordinate as one undoable editor operation. */
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool
    return ProjectAssemblyController.setAssemblyJointCoordinate(this, jointId, value);

  /** Persist the displayed pose only through this explicit, undoable design edit. */
  public function saveCurrentPoseAsInitial():Bool return ProjectAssemblyController.saveCurrentPoseAsInitial(this);

  public function initialJointCoordinate(id:String, fallback:Float):Float
    return ProjectAssemblyController.initialJointCoordinate(this, id, fallback);

  public function beginAssemblyJointEdit(jointId:String):ProjectJointEdit
    return ProjectAssemblyController.beginAssemblyJointEdit(this, jointId);

  internal function previewJointEdit(before:AssemblyStateRecord,
      jointId:String, value:Float):Void ProjectAssemblyController.previewJointEdit(this, before, jointId, value);

  /** Moves joints as a live device asks (a pendant's wheel), changing the shown pose only without history. */
  public function applyLiveJogs(jogs:Array<LiveJog>):Void ProjectAssemblyController.applyLiveJogs(this, jogs);

  public function assemblyJointIsDependent(jointId:String):Bool return assemblyDependentJoints.exists(jointId);

  /** A separate kinematic state for procedure display; the live runtime is never edited. */
  public function presentationJointPoses(overrides:Map<String, Float>):Map<String, AssemblyFrame>
    return ProjectAssemblyController.presentationJointPoses(this, overrides);

  /** Authored procedures cannot claim planner evidence. Generated originals remain read-only. */
  public function savePresentationProcedure(procedure:Procedure):Void
    ProjectAssemblyController.savePresentationProcedure(this, procedure);

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public function savePresentationOffset(offset:ExplodeOffset):Void
    ProjectAssemblyController.savePresentationOffset(this, offset);

  /** Save or update an authored view as one undoable display-only edit. */
  public function savePresentationView(view:PresentationView):Void
    ProjectAssemblyController.savePresentationView(this, view);

  /** Metres in one unit of the project's assembly. */
  public function assemblyUnitMetres():Float return assemblyMetresPerUnit;
  public function presentationCenters():Null<ReadonlyMap<String, Array<Float>>> return assemblyLocalCentersByDefinition;

  /** Shows the assembly with these joints set, without recording history. */
  public function previewAssemblyJoints(values:Map<String, Float>):Void
    ProjectAssemblyController.previewAssemblyJoints(this, values);

  /** Starts an IK drag of an assembly occurrence from a world point in metres. */
  public function beginAssemblyDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>
    return ProjectAssemblyController.beginAssemblyDrag(this, sceneId, worldPoint);

  /** Whether the assembly is still the one seen now: false after any edit, undo, refresh or load. */
  internal function assemblyRevisionCheck():() -> Bool return ProjectAssemblyController.assemblyRevisionCheck(this);

  /** Drops a drag's preview and shows the recorded configuration again, without recording history. */
  internal function discardAssemblyPreview():Void ProjectAssemblyController.discardAssemblyPreview(this);

  /** Shows a drag's preview without recording history. */
  internal function previewAssemblyDrag(record:AssemblyStateRecord,
      poseOf:(String) -> AssemblyFrame):Void ProjectAssemblyController.previewAssemblyDrag(this, record, poseOf);

  internal function finishAssemblyDrag(label:String,
      before:AssemblyStateRecord,
      after:Null<AssemblyStateRecord>):Bool
    return ProjectAssemblyController.finishAssemblyDrag(this, label, before, after);

  /** Select whether a tree coordinate is driven by the user or solved from loop closures. */
  public function setAssemblyJointDependent(jointId:String, dependent:Bool):Bool
    return ProjectAssemblyController.setAssemblyJointDependent(this, jointId, dependent);

  /** Publishes a validated candidate without touching the currently running simulation. */
  public function reloadScript():ScriptMaterialization return ProjectSessionLifecycle.reloadScript(this);

  public function refreshScriptOverrides():ScriptMaterialization
    return ProjectSessionLifecycle.refreshScriptOverrides(this);

  public function save(?file:String):Void {
    ProjectPersistence.save(this, file);
    externalChangeNotice = null;
  }

  /**
   * Explicitly export the flattened resolved HXON document to `file` without overwriting the open
   * variant overlay file or any file it builds on.
   */
  public function saveAsResolved(file:String):Void ProjectPersistence.saveAsResolved(this, file);

  public function canUndo():Bool return document.canUndo;
  public function canRedo():Bool return document.canRedo;
  public function undo():Bool return document.undo();
  public function redo():Bool return document.redo();
  public function label():String return ProjectSessionLifecycle.label(this);
  public function isDirty():Bool return ProjectSessionLifecycle.isDirty(this);

  internal function replace(next:EditorScene, nextSensors:SensorConfiguration, file:Null<String>,
      nextOwnership:Null<ScriptOwnership>, nextDocument:EditorDocument, ?preserveRuntime:Bool = false):Void
    ProjectSessionLifecycle.replace(this, {
      scene: next,
      sensors: nextSensors,
      file: file,
      ownership: nextOwnership,
      document: nextDocument,
      preserveRuntime: preserveRuntime
    });

  internal function resetDocumentFields(replacement:SessionReplacement):Void {
    externalChangeNotice = null;
    publication = null;
    variant = null;
    savedSource = null;
    document = replacement.document;
    edits = ProjectEditCoordinator(replacement.document);
    scene = replacement.scene;
    sensors = replacement.sensors;
    scriptOwnership = replacement.ownership;
    projectReference = null;
    projectVariant = null;
    setAttachedRecords([]);
    scene.sourceMap = null;
    scene.histories.clear();
    navigation = null;
    presentation = null;
    generatedPresentation = null;
    authoredPresentation = null;
    presentationGeometryFingerprint = "";
    recipeDocument = null;
    projectBaseline = null;
    staleProjectEdits = [];
    staleProjectRecord = null;
    projectAssemblyDefinition = null;
    projectAssemblyState = null;
    initialAssemblyState = null;
    assemblyRuntimeDefinition = null;
    customMaterials = [];
    setGeneratedSimulationData({});
    assemblyRuntime = null;
    assemblyLocalCentersByDefinition = null;
    assemblyMetresPerUnit = 1.0;
    assemblyOccurrenceIds.clear();
    assemblyDependentJoints.clear();
    path = replacement.file;
    generation++;
  }

  public var extrusionSceneSurface:ExtrusionSceneSurface {
    get return scene;
  }

  public function extrusionAssemblyRuntime():Null<AssemblyState> return assemblyRuntime;

  public function extrusionFrameResizeContext():ExtrusionFrameResizeContext
    return ProjectSceneInstaller.extrusionFrameResizeContext(this);

  public function retainFrameRecipe(recipe:materia.cad.parametric.Document):Void {
    if (!retainedFrameRecipes.contains(recipe)) retainedFrameRecipes.push(recipe);
  }

  public function applyResizedFrame(payload:ResizedFramePayload):Void
    ProjectSceneInstaller.applyResizedFrame(this, payload);

  public function refreshRecipeSceneForEdit():Void ProjectPersistence.refreshRecipeScene(this);

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool
    return ExtrusionFrameEditing.applyRecipeEdit(this, label, change);

  function applyAssemblyStateRecord(stateRecord:AssemblyStateRecord):Void
    ProjectAssemblyController.applyAssemblyStateRecord(this, stateRecord);

  internal function projectSaveData(destination:String):{record:ProjectSceneRecord,
    authored:Array<SceneObjectData>} return ProjectPersistence.projectSaveData(this, destination);

  static function addDeltas(result:Array<ProjectFieldOverride>, id:String, item:SceneObjectData,
      source:SceneObjectData, includePose:Bool):Void
    ProjectDeltas.addDeltas(result, id, item, source, includePose);

  static function applyDeltas(source:SceneObjectData, id:String, edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>, materials:Array<MaterialDef>):SceneObjectData
    return ProjectMaterializer.applyDeltas(source, id, edits, diagnostics, materials);

  internal static function checkedPath(value:String):String return ScenePaths.checked(value);

  public function dispose():Void {
    final activeWatcher = fileWatcher;
    fileWatcher = null;
    activeWatcher?.dispose();
    extensions.dispose();
    setAttachedRecords([]);
    scene.part?.close();
    ProjectSessionLifecycle.resetBlueprintResources(this);
    sharedBlueprintCache.dispose();
    ExtrusionFrameEditing.releaseFrameRecipes(retainedFrameRecipes, recipeDocument);
    scene.dispose();
    sensors.dispose();
    scriptOwnership?.dispose();
    ExtrusionFrameEditing.forgetAndCloseRecipe(recipeDocument);
  }

  internal static function createDocument():EditorDocument return EditorDocument("project",
    EditHistory(MAX_HISTORY_OPERATIONS, MAX_HISTORY_ESTIMATED_BYTES));
}
