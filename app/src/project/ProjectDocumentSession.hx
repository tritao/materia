package app.project;

import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;

import app.core.editor.ObjectKindProvider.WorkbenchObjectKinds;
import app.core.editor.ObjectKindRegistry;
import app.core.project.ProjectEditCoordinator;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.Workbench.WorkbenchContext;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchRegistry;
import app.project.HxonDocumentOpener.HxonDocumentOpenerRegistry;
import app.project.ProjectSceneRecord.ProjectFieldOverride;
import app.project.ProjectSessionLifecycle.GeneratedSimulationData;
import app.project.ProjectSessionLifecycle.SessionReplacement;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.recipe.ExtrusionFrameEditing;
import app.recipe.GeneratedAssemblyScene;
import app.recipe.PartInsertion;
import app.recipe.PatternDraft;
import app.recipe.ProjectRecipeController;
import app.recipe.RecipeInspector;
import app.recipe.RecipeProject;
import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import bimkit.ui.ArchitectureSession;
import bimkit.ui.SiteSession;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyMateSolver.AssemblyMateSolveResult;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.AssetStore;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.GeometricConnectors;
import cadkit.parametric.GeometricConnectors.GeometricFeatureKind;
import cadkit.parametric.GeometricConnectors.PlanarFaceDescriptor;
import componentkit.commands.DocumentKindContribution.AttachedDocumentRecord;
import componentkit.commands.ExtensionCatalog.ExtensionCapability;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditorDocument;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.authoring.AssemblyView;
import machinekit.authoring.CoaxialMate;
import machinekit.authoring.RecipeDocument;
import machinekit.extrusion.ExtrusionFrameBuilder;
import machinekit.ui.ExtrusionPlacement.ExtrusionTarget;
import machinekit.ui.JointHandles.JointHandlesHost;
import machinekit.ui.SensorConfiguration;
import machinekit.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.AssemblyPresentation.ExplodeOffset;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.project.LiveDisplay.LiveJog;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactSheet;
import materia.project.SceneSourceMap.SceneNavigation;
import materialkit.MaterialDef;
import processkit.session.RobotMotionTrack;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.presentation.PresentationEdits.AuthoredPresentation;
import projectkit.scene.HxonFileWatcher;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.SceneObjectData;
import simkit.assembly.AssemblySimModel;
import simkit.blueprint.BlueprintSimulationBridge.BlueprintGeometryCache;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintScene;
import simkit.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;
import simkit.blueprint.ui.ProjectVariantModel.ProjectVariantSummary;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.DocumentVariant;

/** Which source owns assembly edits. */
enum AssemblyAuthority {
  /** A linked HXON recipe: edits change its source. */
  LinkedAssembly(project:RecipeProject);
  /** A generated assembly: edits are mates laid over it. */
  GeneratedAssembly;
  NoAssembly;
}

/** Owns the current document; unsuccessful I/O leaves it and its history intact. */
class ProjectDocumentSession implements DocumentSessionSurface implements MachineDocumentSurface implements JointHandlesHost implements ProjectVariantSessionSurface implements Observable implements std.Disposable {
  public static inline final MAX_HISTORY_OPERATIONS:Int = 1000;
  public static inline final MAX_HISTORY_ESTIMATED_BYTES:Int = 64 * 1024 * 1024;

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
  public private(set) var recipeDocument:Null<cadkit.parametric.Document> = null;
  internal final retainedFrameRecipes:Array<cadkit.parametric.Document> = [];
  public private(set) var path:Null<String> = null;
  public private(set) var generation:Int = 0;
  public private(set) var scriptOwnership:Null<ScriptOwnership> = null;
  public private(set) var projectReference:Null<String> = null;
  /** Selected configuration or study in the source project. */
  public private(set) var projectVariant:Null<String> = null;
  /** Open `materia.project.hxon` manifest path when this session belongs to a project, or null. */
  public var projectFilePath:Null<String> {
    get return ProjectSessionVariants.projectFilePath(this);
  }
  /** Resolved active design variant ID (e.g. `"mount-plate"`, `"calibration-cube"`), or null for the bare root. */
  public var activeVariantId:Null<String> {
    get return projectVariant;
  }
  /** Declarative variants declared by the open `materia.project.hxon` design project. */
  public var availableVariants:Array<ProjectVariantSummary> {
    get return ProjectSessionVariants.availableVariants(designProject);
  }
  /** Optional listener notified after `switchDesignVariant(...)` installs a new variant (or bare root). */
  public var onVariantChanged:Null<(Null<String>) -> Void> = null;
  /** Typed overlay document records and runtime attachment capabilities active on this session. */
  public private(set) var attachedContributors:Array<AttachedDocumentRecord> = [];
  /** Attached overlay document paths active for the open declarative project variant. */
  public var attachedDocuments:Array<String> {
    get return [for (record in attachedContributors) if (record.path != "") record.path];
  }

  /**
   * Attach a typed runtime capability contributor (declarative or programmatic) to this session.
   * Replaces any existing record matching the same `kind` (case-insensitive) and `path`.
   */
  public function attachCapability(kind:String, payload:ExtensionCapability,
      path:String = ""):AttachedDocumentRecord
    return ProjectSessionVariants.attachCapability(this, kind, payload, path);

  /** Remove all attached contributor records matching `kind` (case-insensitive). Returns the number removed. */
  public function detachCapabilitiesOfKind(kind:String):Int
    return ProjectSessionVariants.detachCapabilitiesOfKind(this, kind);

  /** All attached overlay document records matching `kind` (case-insensitive). */
  public function attachedDocumentsOfKind(kind:String):Array<AttachedDocumentRecord>
    return ProjectSessionVariants.attachedDocumentsOfKind(attachedContributors, kind);

  /** All non-null runtime attachment capabilities contributed by attached overlay documents. */
  public function attachedPayloads():Array<ExtensionCapability>
    return ProjectSessionVariants.attachedPayloads(attachedContributors);

  /** First attached runtime capability extracted by `extract` (e.g. `cap -> cap as? MachiningJobAttachment`). */
  public function findAttachedPayload<T>(extract:(ExtensionCapability) -> Null<T>):Null<T>
    return ProjectSessionVariants.findAttachedPayload(attachedContributors, extract);

  /** All attached runtime capabilities extracted by `extract` (e.g. `cap -> cap as? MachiningJobAttachment`). */
  public function attachedPayloadsOf<T>(extract:(ExtensionCapability) -> Null<T>):Array<T>
    return ProjectSessionVariants.attachedPayloadsOf(attachedContributors, extract);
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
  /** Mates authored over the generated assembly, and the face connectors they name (see `ProjectAssemblyMates`). */
  public private(set) var assemblyMates:ProjectAssemblyMates = ProjectAssemblyMates.empty();
  /** The last placement by the mates: status and diagnosis; null when there are none. */
  public private(set) var assemblyMateResult:Null<AssemblyMateSolveResult> = null;
  /** Why the mates could not be laid over the rebuilt project (a face lost or ambiguous), or null. */
  public private(set) var assemblyMateProblem:Null<String> = null;
  internal var assemblyFaceDescriptors:Map<String, String> = Map();
  /** The project's own definition, before the mates overlay; `projectAssemblyDefinition` is it with the overlay laid over. */
  internal var generatedAssemblyDefinition:Null<AssemblyDefinition> = null;
  internal var mateJointCache:Null<{key:String, joint:AssemblyMateJoint}> = null;
  internal var assemblyRevision:Int = 0;
  /** Face picks survive pose updates, but not a new assembly definition or mate overlay. */
  internal var assemblyDefinitionRevision:Int = 0;

  internal function matePickCheck():() -> Bool return ProjectAssemblyMateController.matePickCheck(this);

  internal var assemblyLocalCentersByDefinition:Null<Map<String, Array<Float>>> = null;
  internal var assemblyMetresPerUnit:Float = 1.0;
  internal final assemblyOccurrenceIds:Map<String, Bool> = Map();
  internal final assemblyDependentJoints:Map<String, Bool> = Map();
  internal var projectBaseline:Null<Array<SceneObjectData>> = null;
  internal var staleProjectEdits:Array<String> = [];
  internal var staleProjectRecord:Null<ProjectSceneRecord> = null;
  /** Saved configuration that belongs to a joint overlay the generator cannot currently resolve. */
  internal var suspendedAssembly:Null<ProjectSceneRecord> = null;
  public function staleEdits():ReadonlyArray<String> return staleProjectEdits;
  public function discardStaleEdits():Bool return ProjectSessionLifecycle.discardStaleEdits(this);
  public var onPartSaved:Null<(String) -> Void> = null;
  public private(set) var assemblyRefreshError:Null<String> = null;
  /** Non-blocking notice when the open HXON file changed on disk while unsaved local edits exist. */
  public private(set) var externalChangeNotice:Null<String> = null;
  internal function setPath(value:Null<String>):Void path = value;
  internal function setSensors(value:SensorConfiguration):Void sensors = value;
  internal function setArchitecture(value:Null<ArchitectureSession>):Void
    extensions.set(ArchitectureSession.DOC_KEY, value);
  internal function setSite(value:Null<SiteSession>):Void extensions.set(SiteSession.DOC_KEY, value);
  internal function setMechanical(value:Null<RecipeProject>):Void extensions.set(RecipeProject.DOC_KEY, value);
  internal function setDesignProject(value:Null<DesignProject>):Void extensions.set(DesignProject.DOC_KEY, value);
  internal function setAssemblyRefreshError(value:Null<String>):Void assemblyRefreshError = value;
  internal function setPlacementReport(value:Null<InterferenceReport>):Void placementReport = value;
  internal function bumpInterferenceRevision():Void interferenceRevision++;
  internal function setLoadedMaterialsAndMotions(materials:Array<MaterialDef>, motions:Array<RobotMotionTrack>):Void {
    customMaterials = materials;
    robotMotions = motions;
  }
  internal function setVariant(value:Null<DocumentVariant>):Void variant = value;
  internal function setRecipeDocument(value:Null<cadkit.parametric.Document>):Void recipeDocument = value;
  internal function setProjectReference(value:Null<String>):Void projectReference = value;
  internal function setProjectVariant(value:Null<String>):Void projectVariant = value;
  internal function setAttachedContributors(records:Array<AttachedDocumentRecord>):Void
    attachedContributors = records.copy();

  internal function attachOverlayDocument(filePath:String, ?kind:String, ?source:String):AttachedDocumentRecord
    return ProjectSessionVariants.attachOverlayDocument(this, filePath, kind, source);

  internal function attachOverlayDocuments(specs:Array<{path:String, kind:String}>):Void
    ProjectSessionVariants.attachOverlayDocuments(this, specs);

  internal function setPresentationGeometryFingerprint(value:String):Void presentationGeometryFingerprint = value;
  internal function setNavigation(value:Null<Array<SceneNavigation>>):Void navigation = value;
  internal function setPresentation(value:Null<AssemblyPresentation>):Void presentation = value;
  internal function setProjectAssemblyDefinition(value:Null<AssemblyDefinition>):Void
    projectAssemblyDefinition = value;
  internal function setProjectAssemblyState(value:Null<AssemblyStateRecord>):Void projectAssemblyState = value;
  internal function setProjectPhysical(value:Null<AssemblyPhysicalData>):Void projectPhysical = value;
  internal function setBlueprintAssembly(value:Null<BlueprintAssemblySession>):Void
    extensions.set(BlueprintAssemblySession.DOC_KEY, value);
  internal function setBlueprintAssetStore(value:Null<AssetStore>):Void {
    if (blueprintAssetStore != null && blueprintAssetStore != value) blueprintAssetStore.close();
    blueprintAssetStore = value;
  }
  internal function setBlueprintGeometryCache(value:Null<BlueprintGeometryCache>):Void blueprintGeometryCache = value;
  internal function setBlueprintSimModel(value:Null<AssemblySimModel>):Void blueprintSimModel = value;
  internal function setExternalChangeNotice(value:Null<String>):Void externalChangeNotice = value;
  internal function setAssemblyMates(value:ProjectAssemblyMates):Void assemblyMates = value;
  internal function setAssemblyMateResult(value:Null<AssemblyMateSolveResult>):Void assemblyMateResult = value;
  internal function setAssemblyMateProblem(value:Null<String>):Void assemblyMateProblem = value;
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

  public function allowsProjectFamilies():Bool return recipeRegistry == null;
  @:unobservable internal var publication:Null<FamilyDraft>;

  /** Explicit host allowlists remain closed to editor additions. */
  public function familyDraft():Null<FamilyDraft> return ProjectSessionLifecycle.familyDraft(this);

  internal final recipeRegistry:Null<machinekit.component.ComponentRegistry>;

  public function new(internal final demoContent:Bool = true,
      ?recipeRegistry:machinekit.component.ComponentRegistry) {
    this.recipeRegistry = recipeRegistry;
    document = createDocument();
    edits = ProjectEditCoordinator(document);
    ObjectKindRegistry.contribute(WorkbenchObjectKinds.collect(standardWorkbenches));
    scene = EditorScene(demoContent ? null : [], document);
    sensors = SensorConfiguration(null, document);
  }

  /** Source name before applying the document's explicit label override. */
  public function generatedName(id:String):Null<String> return ProjectSessionLifecycle.generatedName(this, id);

  public function resetName(id:String):Bool return ProjectSessionLifecycle.resetName(this, id);

  public function newDocument():Void ProjectSessionLifecycle.newDocument(this);

  /** An untitled part, with its first sketch open for drawing. */
  public function newPart():Void ProjectSessionLifecycle.newPart(this);

  public var architecture:Null<ArchitectureSession> {
    get return extensions.get(ArchitectureSession.DOC_KEY);
  }
  public var site:Null<SiteSession> {
    get return extensions.get(SiteSession.DOC_KEY);
  }
  @:unobservable internal var fileWatcher:Null<HxonFileWatcher> = null;

  final standardWorkbenches = BuiltinWorkbenches.standard();

  /** The open document's workbenches. A building brings its own, so opening one changes the registry. */
  public function workbenches():WorkbenchRegistry return architecture?.workbenches ?? standardWorkbenches;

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
    return ProjectDocumentLoader.loadVariantSafe(absolute);

  /** Opens a design file or, for a variant, the document that its files make together. */
  function openLayers(absolute:String, source:String, layers:Null<DocumentVariant>,
      ?parts:Map<String, String>, ?isPart:Bool, ?owner:DesignProject):Void
    ProjectDocumentLoader.openLayers(this, absolute, source, layers, parts, isPart, owner);

  /** The text of the design file when it was last read or written here. A variant keeps the text of each layer instead. */
  internal var savedSource:Null<String>;

  /** Why the active variant file cannot hold this text of the document, or null when it can. */
  public function variantProblem(source:String):Null<String> return switch variant?.revise(source) {
    case Err(reason): reason;
    default: null;
  };

  internal function openBuilding(absolute:Null<String>, source:String, ?importBase:String):Void
    HxonDocumentOpenerRegistry.openBuilding(this, absolute, source, importBase);

  internal function openSite(absolute:Null<String>, source:String):Void
    HxonDocumentOpenerRegistry.openSite(this, absolute, source);

  public var mechanical:Null<RecipeProject> {
    get return extensions.get(RecipeProject.DOC_KEY);
  }
  @:unobservable public final sharedBlueprintCache:CompiledBlueprintCache = CompiledBlueprintCache(128);
  public var blueprintAssembly:Null<BlueprintAssemblySession> {
    get return extensions.get(BlueprintAssemblySession.DOC_KEY);
  }
  @:unobservable public private(set) var blueprintAssetStore:Null<AssetStore> = null;
  @:unobservable public private(set) var blueprintGeometryCache:Null<BlueprintGeometryCache> = null;
  public private(set) var blueprintSimModel:Null<AssemblySimModel> = null;
  @:unobservable internal var blueprintSceneRevision:Int = 0;
  @:unobservable internal var blueprintSyncedRevision:Int = -1;
  @:unobservable internal var blueprintSyncedParameterPreviewRevision:Int = -1;
  public var insertion:Null<PartInsertion>;
  public function activeInsertion():Null<PartInsertion> return insertion?.live(this) == true ? insertion : null;

  /** The unapplied pattern edit of this document, previewed in the viewport. */
  public var patternDraft:Null<PatternDraft>;
  public var recipeDraft:Null<RecipeInspector>;
  public var placementError:Null<String>;
  /** Reset optimistic inspector controls even when the same error repeats. */
  public private(set) var mateRejectionRevision:Int = 0;

  public function rejectMateEdit(id:String, reason:String):Void rejectEdit('Mate #$id · $reason');

  public function rejectEdit(message:String):Void {
    placementError = message;
    mateRejectionRevision++;
  }

  /** Transient pairs for the current placement gesture, independent of the accepted assembly check. */
  public private(set) var placementReport:Null<InterferenceReport>;

  /** Advisory result of the last interference check. It is never saved and is not part of history. */
  internal var interference:Null<{
    revision:app.recipe.RecipeProject.RecipeProjection,
    report:InterferenceReport
  }>;
  /** Changes whenever the result or its highlighted pair does. */
  public private(set) var interferenceRevision:Int = 0;

  public function canCheckInterference():Bool {
    final project = mechanical;
    return project != null && project.current.assembly != null;
  }

  /** Check the accepted revision. Runs synchronously, so only call it for an explicit user action. */
  public function checkInterference():InterferenceReport return ProjectRecipeController.checkInterference(this);

  /** Null when there is no result for the revision now shown. */
  public function interferenceReport():Null<InterferenceReport> return ProjectRecipeController.interferenceReport(this);

  /** Highlight both occurrences of a reported pair and select the first. */
  public function selectInterference(pair:InterferencePair):Bool
    return ProjectRecipeController.selectInterference(this, pair);

  /** Discard the result and its highlight after anything moves or changes. */
  public function invalidateInterference():Void ProjectRecipeController.invalidateInterference(this);

  /** Manifest ID of the open assembly. With an occurrence path it identifies an occurrence in the project. */
  public function mechanicalDocumentId():Null<String> return ProjectRecipeController.mechanicalDocumentId(this);

  /** Derived on each call; an open HXON recipe takes precedence over generated assembly data. */
  public function assemblyAuthority():AssemblyAuthority {
    final project = mechanical;
    if (project != null) return LinkedAssembly(project);
    return projectAssemblyDefinition != null && assemblyRuntime != null ? GeneratedAssembly : NoAssembly;
  }

  /** Whether linked parts can be placed: a saveable assembly that has some. */
  public function canSaveAssembly():Bool return ProjectRecipeController.canSaveAssembly(this);

  /** Whether the open recipe assembly is project-linked, so its source edits can be saved. */
  public function canSaveRecipeAssembly():Bool return ProjectRecipeController.canSaveRecipeAssembly(this);

  public function selectedJointMemberId():Null<String> {
    final project = mechanical;
    if (!canSaveAssembly() || project == null || !scene.isVisible(scene.selectedId)) return null;
    return project.current.memberOf(scene.selectedId);
  }

  public function selectedObjectCenter():Null<Array<Float>> {
    final item = scene.object(scene.selectedId);
    return item == null ? null : [item.x, item.y, item.z];
  }

  public function currentRecipeSource():Null<RecipeDocument> return mechanical?.current?.source;

  public function currentRecipeAssembly():Null<AssemblyView> return mechanical?.current?.assembly;

  public function applyJointEdit(base:RecipeDocument, proposal:Result<RecipeDocument, String>):Void {
    final project = mechanical;
    if (project == null) return;
    switch project.apply(base, proposal) {
      case Err(reason): placementError = reason;
      case Ok(_): placementError = null;
    }
  }

  /** The concentric mate of part `sceneId` that can be made a prismatic joint, or null. */
  public function prismaticCandidate(sceneId:String):Null<CoaxialMate>
    return ProjectRecipeController.prismaticCandidate(this, sceneId);

  /** Make the mate chosen on revision `base` a prismatic joint, as one undoable source edit. */
  public function makePrismatic(base:RecipeDocument, mate:CoaxialMate):Result<Bool, String>
    return ProjectRecipeController.makePrismatic(this, base, mate);

  /** The concentric mate of part `sceneId` that can be made a revolute joint, or null. */
  public function revoluteCandidate(sceneId:String):Null<CoaxialMate>
    return ProjectRecipeController.revoluteCandidate(this, sceneId);

  /** Make the mate chosen on revision `base` a revolute joint, as one undoable source edit. */
  public function makeRevolute(base:RecipeDocument, mate:CoaxialMate):Result<Bool, String>
    return ProjectRecipeController.makeRevolute(this, base, mate);

  /** Choices held by the screw inspector between rebuilds. */
  public var screwSeatChoice:Null<String>;
  public var screwLengthChoice:Null<Float>;

  /** Seat one screw on the revision `base` the choice was made from, as one undoable source edit. */
  public function placeScrew(base:RecipeDocument, plate:String, connector:String, size:String,
      length:Float):Result<Bool, String>
    return ProjectRecipeController.placeScrew(this, base, plate, connector, size, length);

  /** Put one through bolt with washers and nut on the revision `base` the seat was chosen from. */
  public function placeBoltStack(base:RecipeDocument, plate:String,
      connector:String):Result<Bool, String>
    return ProjectRecipeController.placeBoltStack(this, base, plate, connector);

  internal function openDesign(absolute:Null<String>, source:String, ?parts:Map<String, String>, ?owner:DesignProject,
      ?importBase:String):Void ProjectDocumentLoader.openDesign(this, absolute, source, parts, owner, importBase);

  internal function openBlueprintAssembly(absolute:Null<String>, source:String, ?owner:DesignProject):Void
    ProjectBlueprintController.openBlueprintAssembly(this, absolute, source, owner);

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
    return ProjectBlueprintController.retryBlueprintRegistry(this);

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
    return ProjectBlueprintController.selectedBlueprintTarget(this);

  /** Inspect the currently selected occurrence or variant when a blueprint assembly is active. */
  public function inspectSelected():Null<Result<Array<AssemblyParameterState>, String>>
    return ProjectBlueprintController.inspectSelected(this);

  internal function openMechanical(absolute:Null<String>, parsed:std.document.Document, parts:Null<Map<String, String>>,
      background:Bool = false, ?owner:DesignProject):Void
    ProjectRecipeController.openMechanical(this, absolute, parsed, parts, background, owner);

  internal function openPart(absolute:Null<String>, source:String):Void
    ProjectDocumentLoader.openPart(this, absolute, source);

  public var designProject:Null<DesignProject> {
    get return extensions.get(DesignProject.DOC_KEY);
  }

  /** Open the exact text checked by ProjectKit without a second, unbounded file read. */
  public function openLinked(selection:DesignProject.DesignSelection):Void
    ProjectDocumentLoader.openLinked(this, selection);

  /** Saved files this assembly uses that its geometry does not show yet. */
  internal var pendingRefresh:Array<String> = [];

  /** Refresh a dependent tab, or keep the file for `retryRefresh` when that is not possible now. */
  internal function refreshSavedPart(saved:String):Null<String>
    return ProjectRecipeController.refreshSavedPart(this, saved);

  /** Rebuild from pending files once nothing unsaved would be lost. */
  internal function retryRefresh(background:Bool = false):Null<String>
    return ProjectRecipeController.retryRefresh(this, background);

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
    return ProjectDocumentLoader.projectFile(absolute, reference);

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<ExtrusionTarget>
    return ProjectRecipeController.extrusionTarget(this, sceneId);

  internal function configureAssembly(target:EditorScene, definition:Null<AssemblyDefinition>):Void
    ProjectAssemblyController.configureAssembly(this, target, definition);

  internal function installAssemblyRuntime(definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      ?options:ProjectAssemblyController.AssemblyRuntimeOptions):Void
    ProjectAssemblyController.installAssemblyRuntime(this, definition, state, centers, metresPerUnit, options);

  internal static function overlayDefinition(generated:Null<AssemblyDefinition>,
      overlay:ProjectAssemblyMates,
      descriptors:Null<Map<String, String>>):{
        definition:Null<AssemblyDefinition>,
        overlay:ProjectAssemblyMates,
        problem:Null<String>
      } return ProjectAssemblyMateController.overlayDefinition(generated, overlay, descriptors);

  /** The joint the mates of part `sceneId` amount to, or null. Cached until the assembly next changes. */
  public function assemblyMateJoint(sceneId:String):Null<AssemblyMateJoint>
    return ProjectAssemblyMateController.assemblyMateJoint(this, sceneId);

  /** Replaces the mates of part `sceneId` by the joint they amount to, as one undoable edit; returns the joint's id. */
  public function convertMatesToJoint(sceneId:String):String
    return ProjectAssemblyMateController.convertMatesToJoint(this, sceneId);

  /** Mates face `firstFace` of `first` to face `secondFace` of `second`, as one undoable edit; returns the mate's id. */
  public function addAssemblyFaceMate(kind:AssemblyMateKind, first:String, firstFace:Int, second:String,
      secondFace:Int, ?value:Float):String
    return ProjectAssemblyMateController.addAssemblyFaceMate(this, {
      kind: kind,
      first: first,
      firstFace: firstFace,
      second: second,
      secondFace: secondFace,
      value: value
    });

  /** Mates two existing connectors on the components of `first` and `second`, as one undoable edit. */
  public function addAssemblyConnectorMate(kind:AssemblyMateKind, first:String, firstConnector:String, second:String,
      secondConnector:String, ?value:Float):String
    return ProjectAssemblyMateController.addAssemblyConnectorMate(this, {
      kind: kind,
      first: first,
      firstConnector: firstConnector,
      second: second,
      secondConnector: secondConnector,
      value: value
    });

  /** Removes mate `id` (and the face connectors only it named), as one undoable edit; the parts stay where they are. */
  public function removeAssemblyMate(id:String):Bool return ProjectAssemblyMateController.removeAssemblyMate(this, id);

  /** The feature face `faceIndex` of part `sceneId` offers a mate (from the project's face descriptors), or null. */
  public function assemblyFaceFeature(sceneId:String, faceIndex:Int):Null<GeometricFeatureKind>
    return ProjectAssemblyMateController.assemblyFaceFeature(this, sceneId, faceIndex);

  /** Whether faces of this project's parts can be mated (it has an assembly and described faces). */
  public function canMateFaces():Bool return ProjectAssemblyMateController.canMateFaces(this);

  /** Whether the mates still let part `sceneId` move (see `AssemblyMateSolveResult.movable`). */
  public function assemblyPartStillFree(sceneId:String):Bool
    return ProjectAssemblyMateController.assemblyPartStillFree(this, sceneId);

  /** A one-line account of the mates for the status bar, or null when there are none. */
  public function assemblyMateStatus():Null<String> return ProjectAssemblyMateController.assemblyMateStatus(this);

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
    assemblyRefreshError = null;
    externalChangeNotice = null;
    publication = null;
    variant = null;
    savedSource = null;
    pendingRefresh = [];
    recipeDraft = null;
    placementError = null;
    document = replacement.document;
    edits = ProjectEditCoordinator(replacement.document);
    scene = replacement.scene;
    sensors = replacement.sensors;
    scriptOwnership = replacement.ownership;
    projectReference = null;
    projectVariant = null;
    attachedContributors = [];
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
    suspendedAssembly = null;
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
    placementReport = null;
    insertion = null;
    generation++;
  }

  public function extrusionFrameSettings():Null<ExtrusionFrameBuilder>
    return ExtrusionFrameEditing.settings(this);

  public function extrusionFrameProblems(proposed:ExtrusionFrameBuilder):Array<String>
    return ExtrusionFrameEditing.problems(this, proposed);

  public function resizeExtrusionFrame(proposed:ExtrusionFrameBuilder):Bool
    return ExtrusionFrameEditing.resize(this, proposed);

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool
    return ProjectRecipeController.applyRecipeEdit(this, label, change);

  function applyAssemblyStateRecord(stateRecord:AssemblyStateRecord):Void
    ProjectAssemblyController.applyAssemblyStateRecord(this, stateRecord);

  internal function projectSaveData(destination:String):{record:ProjectSceneRecord,
    authored:Array<SceneObjectData>} return ProjectPersistence.projectSaveData(this, destination);

  static function addDeltas(result:Array<ProjectFieldOverride>, id:String, item:SceneObjectData,
      source:SceneObjectData, includePose:Bool):Void
    ProjectPersistence.addDeltas(result, id, item, source, includePose);

  static function applyDeltas(source:SceneObjectData, id:String, edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>, materials:Array<MaterialDef>):SceneObjectData
    return ProjectPersistence.applyDeltas(source, id, edits, diagnostics, materials);

  internal static function materializeProject(baseline:Array<SceneObjectData>, project:ProjectSceneRecord,
      authored:Array<SceneObjectData>, diagnostics:Array<String>, materials:Array<MaterialDef>):Array<SceneObjectData>
    return ProjectPersistence.materializeProject(baseline, project, authored, diagnostics, materials);

  internal static function checkedPath(value:String):String return ProjectDocumentLoader.checkedPath(value);

  public function dispose():Void ProjectSessionLifecycle.dispose(this);

  internal static function encodeRecipe(recipe:Null<cadkit.parametric.Document>):Null<String>
    return ProjectRecipeController.encodeRecipe(recipe);

  internal static function decodeRecipe(text:Null<String>):Null<cadkit.parametric.Document>
    return ProjectRecipeController.decodeRecipe(text);

  internal static function reconcileRecipe(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } return ProjectRecipeController.reconcileRecipe(freshText, savedText, diagnostics);

  internal static function createDocument():EditorDocument return EditorDocument("project",
    EditHistory(MAX_HISTORY_OPERATIONS, MAX_HISTORY_ESTIMATED_BYTES));
}
