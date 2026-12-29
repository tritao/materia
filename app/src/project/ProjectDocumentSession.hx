package app.project;

import app.core.project.SceneFileDialogs;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleContributors;
import app.core.workbench.DocumentLifecycleContributor.DocumentLifecycleSession;
import app.core.workbench.DocumentLifecycleContributor.OpenDocument;
import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectMaterializer;
import app.headless.SceneArtifactValidators;
import app.persistence.DesignFiles;
import app.persistence.DesignProject;
import app.persistence.ProjectDeltas;
import app.persistence.ProjectManifestSnapshot;
import app.persistence.ProjectSceneRecord;
import app.persistence.SceneCodec;
import app.persistence.ScenePaths;

import app.core.editor.ObjectKindRegistry;
import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.project.SceneInstallSurface;
import app.core.ui.SceneEditSurface;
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
import app.workbench.SessionAdapters.SessionSurfaces;
import materia.cad.modeling.AssemblyState;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.GeometricConnectors;
import materia.cad.parametric.GeometricConnectors.PlanarFaceDescriptor;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditorDocument;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import hobber.ui.HobbingScenarioState;
import materia.project.LiveDisplay.LiveJog;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.SceneSourceMap.SceneNavigation;
import materia.sim.ui.MachineArtifactState;
import materia.material.MaterialDef;
import materia.scene.GeometryData;
import materia.project.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.scene.HxonFileWatcher;
import materia.project.scene.SceneObjectData;
import materia.project.scene.SceneObjectValidator;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.DocumentVariant;

/** Owns the current document; unsuccessful I/O leaves it and its history intact. */
class ProjectDocumentSession implements DocumentLifecycleSession implements AssemblyDocumentSurface implements SceneInstallSurface implements Observable implements std.Disposable {
  public static inline final MAX_HISTORY_OPERATIONS:Int = 1000;
  public static inline final MAX_HISTORY_ESTIMATED_BYTES:Int = 64 * 1024 * 1024;

  /** Document session extension slot storing the shared design project context. */
  static final DESIGN_PROJECT_KEY = ExtensionKey<DesignProject>("project.design-project", raw -> raw as? DesignProject);

  public final extensions = ExtensionMap();
  public var sceneSurface:SceneSurface {
    get return scene;
  }
  public var documentOwner:Null<WorkbenchDocumentOwner> {
    get return ProjectSessionLifecycle.documentOwner(this);
  }

  public private(set) var document:EditorDocument;
  public private(set) var edits:ProjectEditCoordinator;
  public private(set) var scene:EditorScene;
  public private(set) var recipeDocument:Null<materia.cad.parametric.Document> = null;
  public private(set) var path:Null<String> = null;
  public private(set) var generation:Int = 0;
  public var scriptOwnership:Null<ScriptOwnership> {
    get return extensions.get(materia.sim.ui.ScriptOwnership.SESSION_KEY) as? ScriptOwnership;
  }
  public private(set) var projectReference:Null<String> = null;
  /** Selected configuration or study in the source project. */
  public private(set) var projectVariant:Null<String> = null;
  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public var projectFilePath:Null<String> {
    get {
      final project = designProject?.path;
      if (project != null) return project;
      final reference = projectReference;
      return reference != null && reference.endsWith(".project.hxon") ? reference : null;
    }
  }
  /** Resolved active design variant ID (e.g. `"mount-plate"`, `"calibration-cube"`), or null for the bare root. */
  public var activeVariantId:Null<String> {
    get return projectVariant;
  }
  /** Optional listener notified after `switchDesignVariant(...)` installs a new variant (or bare root). */
  public var onVariantChanged:Null<(Null<String>) -> Void> = null;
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
  /** The tools the project's robot works with, simulated on their links. */
  public private(set) var robotTools:Array<SceneArtifactRobotTool> = [];
  public private(set) var artifactExtensions:Array<SceneArtifactExtension> = [];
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
  internal function setDesignProject(value:Null<DesignProject>):Void extensions.set(DESIGN_PROJECT_KEY, value);
  internal function setLoadedMaterialsAndMotions(materials:Array<MaterialDef>, motions:Array<RobotMotionTrack>):Void {
    customMaterials = materials;
    robotMotions = motions;
  }
  internal function setVariant(value:Null<DocumentVariant>):Void variant = value;
  internal function setRecipeDocument(value:Null<materia.cad.parametric.Document>):Void recipeDocument = value;
  internal function setProjectReference(value:Null<String>):Void projectReference = value;
  internal function setProjectVariant(value:Null<String>):Void projectVariant = value;

  internal function setPresentationGeometryFingerprint(value:String):Void presentationGeometryFingerprint = value;
  internal function setNavigation(value:Null<Array<SceneNavigation>>):Void navigation = value;
  internal function setPresentation(value:Null<AssemblyPresentation>):Void presentation = value;
  internal function setProjectAssemblyDefinition(value:Null<AssemblyDefinition>):Void
    projectAssemblyDefinition = value;
  internal function setProjectAssemblyState(value:Null<AssemblyStateRecord>):Void projectAssemblyState = value;
  internal function setProjectPhysical(value:Null<AssemblyPhysicalData>):Void projectPhysical = value;
  public function reportExternalChange(notice:Null<String>):Void externalChangeNotice = notice;
  public function designProjectPath():Null<String> return designProject?.path;
  public function readVariant(absolute:String):Result<Null<DocumentVariant>, String>
    return DesignFiles.loadVariant(absolute);
  public function adoptVariant(value:Null<DocumentVariant>):Void setVariant(value);
  public function adoptSavedSource(source:Null<String>):Void savedSource = source;
  public function markSaved():Void {
    document.markSaved();
    scene.cad.markSaved();
  }

  /** The open document as the kit that owns it sees it; null for a plain scene. */
  internal function openDocument():Null<OpenDocument> return lifecycle.openDocument(this);
  /** How scene artifacts are checked: the built-in validators, then those the composed extensions add. */
  internal function artifactValidation():SceneArtifactValidation
    return SceneArtifactValidators.validation(lifecycle.artifactValidators());
  /** Built-in scene object validators followed by those contributed by `plugins`. */
  internal function sceneObjectValidators():Array<SceneObjectValidator>
    return SceneCodec.composeValidators(plugins.objectValidators());
  internal function bumpGeneration():Void generation++;

  internal function setGeneratedSimulationData(data:GeneratedSimulationData):Void {
    projectPhysical = data.physical;
    robotMotions = data.motions == null ? [] : data.motions.copy();
    mobileBase = data.mobile;
    robotTools = data.tools == null ? [] : data.tools.copy();
    signals = data.cellSignals == null ? [] : data.cellSignals.copy();
    artifactExtensions = data.artifactExtensions == null ? [] : data.artifactExtensions.copy();
    final hasArtifacts = data.work != null || (data.sensors != null && data.sensors.length > 0)
      || data.machine != null || (data.cellControllers != null && data.cellControllers.length > 0);
    if (hasArtifacts) {
      final artifacts = MachineArtifactState.of(this);
      artifacts.missions = data.work?.copy();
      artifacts.robotSensors = data.sensors == null ? [] : data.sensors.copy();
      artifacts.machineMotion = data.machine;
      artifacts.controllers = data.cellControllers == null ? [] : data.cellControllers.copy();
    } else {
      MachineArtifactState.existing(this)?.reset();
    }
    final scenario = data.machine?.hobbing?.scenario;
    if (scenario != null) {
      HobbingScenarioState.of(this).scenario = scenario;
    } else {
      final existingHobber = HobbingScenarioState.existing(this);
      if (existingHobber != null) existingHobber.scenario = null;
    }
  }

  /** Application-owned runtime cleanup invoked only after replacement data validates. */
  public var beforeReplace:Null<() -> Void> = null;

  public final plugins:EditorPluginBundle;
  /** What each domain reads and edits of this session. */
  public final surfaces:SessionSurfaces;
  internal final lifecycle:DocumentLifecycleContributors;
  final standardWorkbenches:WorkbenchRegistry;
  public final objectKinds:ObjectKindRegistry;

  public function new(internal final demoContent:Bool = true, ?plugins:EditorPluginBundle) {
    this.plugins = plugins ?? BuiltinWorkbenches.defaultBundle();
    lifecycle = this.plugins.createDocumentLifecycle();
    standardWorkbenches = this.plugins.createWorkbenches();
    objectKinds = this.plugins.createObjectKinds(standardWorkbenches);
    document = createDocument();
    edits = ProjectEditCoordinator(document);
    scene = EditorScene(demoContent ? null : [], document, plugins: this.plugins, objectKinds:);
    surfaces = SessionSurfaces(this);
    surfaces.register(surfaces.createDocumentState(document));
    this.plugins.notifySessionInit(this);
    this.plugins.notifySceneInit(scene);
  }

  /** Source name before applying the document's explicit label override. */
  public function generatedName(id:String):Null<String> return ProjectSessionLifecycle.generatedName(this, id);

  public function resetName(id:String):Bool return ProjectSessionLifecycle.resetName(this, id);

  public function newDocument():Void ProjectSessionLifecycle.newDocument(this);

  /** An untitled part, with its first sketch open for drawing. */
  public function newPart():Void ProjectSessionLifecycle.newPart(this);

  @:unobservable internal var fileWatcher:Null<HxonFileWatcher> = null;

  /** The open document's workbenches. A building brings its own, so opening one changes the registry. */
  public function workbenches():WorkbenchRegistry return ProjectSessionLifecycle.workbenches(this, standardWorkbenches);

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

  /** The text of the design file when it was last read or written here. A variant keeps the text of each layer instead. */
  internal var savedSource:Null<String>;

  /** Why the active variant file cannot hold this text of the document, or null when it can. */
  public function variantProblem(source:String):Null<String> return switch variant?.revise(source) {
    case Err(reason): reason;
    default: null;
  };

  @:unobservable public final sharedBlueprintCache:CompiledBlueprintCache = CompiledBlueprintCache(128);
  internal function openDesign(absolute:Null<String>, source:String, ?parts:Map<String, String>, ?owner:DesignProject,
      ?importBase:String):Void ProjectDocumentLoader.openDesign(this, absolute, source, parts, owner, importBase);

  /** Scene object ID for an assembly occurrence (`blueprint:<id>` for blueprint assemblies, `project:<id>` otherwise). */
  public function assemblySceneId(occurrenceId:String):String
    return ProjectSessionLifecycle.assemblySceneId(this, occurrenceId);

  /** Assembly occurrence ID owned by `sceneId`, or null when outside the active assembly namespace. */
  public function assemblyOccurrenceId(sceneId:String):Null<String>
    return ProjectSessionLifecycle.assemblyOccurrenceId(this, sceneId);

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

  public function hasScriptOwnership():Bool return scriptOwnership != null;
  public function installSceneRecords(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, viewOnly:Bool = false):Void
    ProjectSceneInstaller.installSceneRecords(this, records, meshes, absolute, viewOnly);
  public function installEmptyOverlay(absolute:Null<String>):Void
    ProjectSceneInstaller.installEmptyOverlay(this, absolute);
  public function createViewDocument():EditorDocument return createDocument();
  public function installViewScene(records:Array<SceneObjectData>, meshes:Map<String, GeometryData>,
      absolute:Null<String>, document:EditorDocument):SceneEditSurface
    return ProjectSceneInstaller.installViewScene(this, records, meshes, absolute, document);

  internal function openPart(absolute:Null<String>, source:String):Void surfaces.openPart(absolute, source);

  /** Installs a new document, scene, and sensors in place of the open ones. */
  internal function replaceDocument(replacement:SessionReplacement):Void
    ProjectSessionLifecycle.replace(this, replacement);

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

  public function beginAssemblyJointEdit(jointId:String):JointEditHandle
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

  internal function resetDocumentFields(replacement:SessionReplacement):Void {
    externalChangeNotice = null;
    variant = null;
    savedSource = null;
    document = replacement.document;
    edits = ProjectEditCoordinator(replacement.document);
    scene = replacement.scene;
    final ownership:Null<materia.sim.ui.ScriptOwnership> = replacement.ownership;
    extensions.set(materia.sim.ui.ScriptOwnership.SESSION_KEY, ownership);
    projectReference = null;
    projectVariant = null;
    scene.sourceMap = null;
    scene.cad.histories.clear();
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

  function applyAssemblyStateRecord(stateRecord:AssemblyStateRecord):Void
    ProjectAssemblyController.applyAssemblyStateRecord(this, stateRecord);

  internal function projectSaveData(destination:String):{record:ProjectSceneRecord,
    authored:Array<SceneObjectData>} return ProjectPersistence.projectSaveData(this, destination);

  static function addDeltas(result:Array<ProjectFieldOverride>, id:String, item:SceneObjectData,
      source:SceneObjectData, includePose:Bool):Void
    ProjectDeltas.addDeltas(result, id, item, source, includePose);

  static function applyDeltas(source:SceneObjectData, id:String, edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>, materials:Array<MaterialDef>,
      ?objectValidators:ReadonlyArray<SceneObjectValidator>):SceneObjectData
    return ProjectMaterializer.applyDeltas(source, id, edits, diagnostics, materials, objectValidators);

  internal static function checkedPath(value:String):String return ScenePaths.checked(value);

  public function dispose():Void {
    final activeWatcher = fileWatcher;
    fileWatcher = null;
    activeWatcher?.dispose();
    // Capture before extensions.dispose() clears slots; the slot wrapper does not dispose it.
    final ownership = scriptOwnership;
    // Disposes every vertical session state, sensors and retained frame recipes included.
    extensions.dispose();
    scene.cad.part?.close();
    sharedBlueprintCache.dispose();
    scene.dispose();
    ownership?.dispose();
    surfaces.closeRecipe(recipeDocument);
  }

  internal static function createDocument():EditorDocument return EditorDocument("project",
    EditHistory(MAX_HISTORY_OPERATIONS, MAX_HISTORY_ESTIMATED_BYTES));
}
