package app.project;

import app.bim.ArchitectureSession;
import app.bim.SiteSession;
import app.blueprint.BlueprintAssemblySession;
import app.blueprint.BlueprintScene;
import app.blueprint.GeneratedAssemblyScene;
import app.blueprint.PartInsertion;
import app.blueprint.ProjectBlueprintController;
import app.blueprint.RecipeInspector;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.cad.FamilyDraft;
import app.cad.HxonPartProject;
import app.cad.PatternDraft;
import app.editor.ObjectKindRegistry;
import app.project.ProjectSceneRecord.ProjectFieldOverride;
import app.project.ScriptOwnership.ScriptMaterialization;
import app.simulation.SensorConfiguration;
import app.ui.EditorScene;
import app.workbench.BuiltinWorkbenches;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.WorkbenchRegistry;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyMateSolver.AssemblyMateSolveResult;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.GeometricConnectors.PlanarFaceDescriptor;
import cadkit.parametric.InstanceElement;
import componentkit.commands.BlueprintSimulationBridge.BlueprintGeometryCache;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.document.MachineKitRecipes;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materialkit.MaterialDef;
import nativekit.scene.GeometryData;
import processkit.foam.WireCutJob;
import processkit.session.RobotMotionTrack;
import projectkit.presentation.PresentationEdits.AuthoredPresentation;
import projectkit.scene.HxonFileWatcher;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.SceneObjectData;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.document.DocumentVariant;
import toolpathkit.motion.CncJob;

/** Which source owns assembly edits. */
enum AssemblyAuthority {
  /** A linked HXON recipe: edits change its source. */
  LinkedAssembly(project:RecipeProject);
  /** A generated assembly: edits are mates laid over it. */
  GeneratedAssembly;
  NoAssembly;
}

/** Owns the current document; unsuccessful I/O leaves it and its history intact. */
class ProjectDocumentSession implements Observable implements std.Disposable {
  public static inline final MAX_HISTORY_OPERATIONS:Int = 1000;
  public static inline final MAX_HISTORY_ESTIMATED_BYTES:Int = 64 * 1024 * 1024;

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
  internal var initialAssemblyState:Null<AssemblyStateRecord> = null;
  /** Source definition bound to the runtime; compiled models own a separate snapshot. */
  internal var assemblyRuntimeDefinition:Null<AssemblyDefinition> = null;
  public private(set) var presentationGeometryFingerprint:String = "";
  public private(set) var navigation:Null<Array<materia.project.SceneSourceMap.SceneNavigation>> = null;
  public private(set) var presentation:Null<AssemblyPresentation> = null;
  internal var generatedPresentation:Null<AssemblyPresentation>;
  internal var authoredPresentation:Null<AuthoredPresentation>;
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition> = null;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord> = null;
  internal var assemblyDragPreview:Null<AssemblyStateRecord> = null;
  /**
   * The joint state the scene shows right now: the state a drag in the scene is previewing, else the recorded one. The recorded
   * state changes only when a drag is released, so whatever follows the joints live (the machine controls, a simulated display)
   * reads this.
   */
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get {
      return assemblyDragPreview ?? projectAssemblyState;
    }
  }

  public private(set) var projectPhysical:Null<AssemblyPhysicalData> = null;
  /** Face descriptors written by the project generator for one assembly definition. */
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String> return definitionId == null
    ? null : assemblyFaceDescriptors.get(definitionId);

  /** Measured planar faces, in the CAD coordinate frame and units of the part. */
  public function assemblyPlanarFacesFor(definitionId:String):Null<Array<PlanarFaceDescriptor>> {
    final descriptors = assemblyFaceDescriptorsFor(definitionId);
    return descriptors == null ? null : cadkit.parametric.GeometricConnectors.planarFaces(descriptors);
  }

  /** Preview centre in assembly CAD units; multiply by assemblyUnitMetres() for scene metres. */
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>> {
    final centers = assemblyLocalCentersByDefinition;
    final value = centers?.get(definitionId);
    return value?.copy();
  }
  public private(set) var customMaterials:Array<MaterialDef> = [];
  public private(set) var robotMotions:Array<RobotMotionTrack> = [];
  /** The project's machining job, run on its machine in the simulation. */
  public private(set) var cncJob:Null<CncJob> = null;
  /** The project's assembly is a wheeled robot that drives on the floor in the simulation. */
  public private(set) var mobileBase:Null<SceneArtifactMobileBase> = null;
  /** One program per robot controller, or null when the project ships none. */
  public private(set) var missions:Null<Array<SceneArtifactMission>> = null;
  /** The tools the project's robot works with, simulated on their links. */
  public private(set) var robotTools:Array<SceneArtifactRobotTool> = [];
  /** The sensors on the project's robot, simulated where their parts mount them. */
  public private(set) var robotSensors:Array<SceneArtifactRobotSensor> = [];
  public var hobbingScenario:Null<String> = null;
  public private(set) var machineMotion:Null<materia.project.SceneArtifact.SceneArtifactMachineMotion> = null;
  public private(set) var controllers:Array<materia.project.SceneArtifact.SceneArtifactCellController> = [];
  public private(set) var sheets:Array<materia.project.SceneArtifactSheet> = [];
  public private(set) var signals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal> = [];
  /** The project's print job, run on its printer in the simulation. */
  public private(set) var printJob:Null<materia.project.SceneArtifact.SceneArtifactPrinting> = null;
  /** The project's wire-cutting job, run on its hot-wire cutter in the simulation. */
  public private(set) var wireJob:Null<WireCutJob> = null;
  internal var assemblyRuntime:Null<AssemblyState> = null;
  /** Mates authored over the generated assembly, and the face connectors they name (see `ProjectAssemblyMates`). */
  public private(set) var assemblyMates:ProjectAssemblyMates = ProjectAssemblyMates.empty();
  /** The last placement by the mates: status and diagnosis; null when there are none. */
  public private(set) var assemblyMateResult:Null<AssemblyMateSolveResult> = null;
  /** Why the mates could not be laid over the rebuilt project (a face lost or ambiguous), or null. */
  public private(set) var assemblyMateProblem:Null<String> = null;
  internal var assemblyFaceDescriptors:Map<String, String> = new Map();
  /** The project's own definition, before the mates overlay; `projectAssemblyDefinition` is it with the overlay laid over. */
  internal var generatedAssemblyDefinition:Null<AssemblyDefinition> = null;
  internal var mateJointCache:Null<{key:String, joint:AssemblyMateJoint}> = null;
  internal var assemblyRevision:Int = 0;
  /** Face picks survive pose updates, but not a new assembly definition or mate overlay. */
  internal var assemblyDefinitionRevision:Int = 0;

  @:allow(app.blueprint.MatePickTool) function matePickCheck():() -> Bool {
    final loaded = generation, revision = assemblyDefinitionRevision;
    final projection = mechanical?.current;
    return () -> generation == loaded && assemblyDefinitionRevision == revision && mechanical?.current == projection
      && (projection == null || !projection.isClosed());
  }

  internal var assemblyLocalCentersByDefinition:Null<Map<String, Array<Float>>> = null;
  internal var assemblyMetresPerUnit:Float = 1.0;
  internal final assemblyOccurrenceIds:Map<String, Bool> = new Map();
  internal final assemblyDependentJoints:Map<String, Bool> = new Map();
  internal var projectBaseline:Null<Array<SceneObjectData>> = null;
  final demoContent:Bool;
  internal var staleProjectEdits:Array<String> = [];
  internal var staleProjectRecord:Null<ProjectSceneRecord> = null;
  /** Saved configuration that belongs to a joint overlay the generator cannot currently resolve. */
  internal var suspendedAssembly:Null<ProjectSceneRecord> = null;
  public function staleEdits():ReadonlyArray<String> return staleProjectEdits;
  public function discardStaleEdits():Bool {
    if (staleProjectEdits.length == 0) return false;
    final old = staleProjectEdits.copy();
    final oldRecord = staleProjectRecord;
    return document.apply(new EditOperation("Discard stale project edits", () -> {
      staleProjectEdits = [];
      staleProjectRecord = null;
    }, () -> {
      staleProjectEdits = old;
      staleProjectRecord = oldRecord;
    }));
  }
  public var onPartSaved:Null<(String) -> Void> = null;
  public private(set) var assemblyRefreshError:Null<String> = null;
  /** Non-blocking notice when the open HXON file changed on disk while unsaved local edits exist. */
  public private(set) var externalChangeNotice:Null<String> = null;
  internal function setPath(value:Null<String>):Void path = value;
  internal function setVariant(value:Null<DocumentVariant>):Void variant = value;
  internal function setRecipeDocument(value:Null<cadkit.parametric.Document>):Void recipeDocument = value;
  internal function setProjectReference(value:Null<String>):Void projectReference = value;
  internal function setProjectVariant(value:Null<String>):Void projectVariant = value;
  internal function setPresentationGeometryFingerprint(value:String):Void presentationGeometryFingerprint = value;
  internal function setNavigation(value:Null<Array<materia.project.SceneSourceMap.SceneNavigation>>):Void
    navigation = value;
  internal function setPresentation(value:Null<AssemblyPresentation>):Void presentation = value;
  internal function setProjectAssemblyDefinition(value:Null<AssemblyDefinition>):Void
    projectAssemblyDefinition = value;
  internal function setProjectAssemblyState(value:Null<AssemblyStateRecord>):Void projectAssemblyState = value;
  internal function setProjectPhysical(value:Null<AssemblyPhysicalData>):Void projectPhysical = value;
  internal function setBlueprintAssembly(value:Null<BlueprintAssemblySession>):Void blueprintAssembly = value;
  internal function setBlueprintGeometryCache(value:Null<BlueprintGeometryCache>):Void blueprintGeometryCache = value;
  internal function setBlueprintSimModel(value:Null<simkit.assembly.AssemblySimModel>):Void blueprintSimModel = value;
  internal function setExternalChangeNotice(value:Null<String>):Void externalChangeNotice = value;
  internal function setAssemblyMates(value:ProjectAssemblyMates):Void assemblyMates = value;
  internal function setAssemblyMateResult(value:Null<AssemblyMateSolveResult>):Void assemblyMateResult = value;
  internal function setAssemblyMateProblem(value:Null<String>):Void assemblyMateProblem = value;
  internal function bumpGeneration():Void generation++;

  internal function setGeneratedSimulationData(physical:Null<AssemblyPhysicalData>,
      motions:Null<Array<RobotMotionTrack>>,
      cnc:Null<CncJob>,
      mobile:Null<SceneArtifactMobileBase>,
      work:Null<Array<SceneArtifactMission>>,
      tools:Null<Array<SceneArtifactRobotTool>>,
      sensors:Null<Array<SceneArtifactRobotSensor>>,
      machine:Null<materia.project.SceneArtifact.SceneArtifactMachineMotion>,
      cellControllers:Null<Array<materia.project.SceneArtifact.SceneArtifactCellController>>,
      cellSignals:Null<Array<materia.project.SceneArtifact.SceneArtifactCellSignal>>,
      sheetStocks:Null<Array<materia.project.SceneArtifactSheet>>,
      print:Null<materia.project.SceneArtifact.SceneArtifactPrinting>,
      wire:Null<WireCutJob>):Void {
    projectPhysical = physical;
    robotMotions = motions == null ? [] : motions.copy();
    cncJob = cnc;
    mobileBase = mobile;
    missions = work?.copy();
    robotTools = tools == null ? [] : tools.copy();
    robotSensors = sensors == null ? [] : sensors.copy();
    machineMotion = machine;
    hobbingScenario = machine == null || machine.hobbing == null ? null : machine.hobbing.scenario;
    controllers = cellControllers == null ? [] : cellControllers.copy();
    signals = cellSignals == null ? [] : cellSignals.copy();
    sheets = sheetStocks == null ? [] : sheetStocks.copy();
    printJob = print;
    wireJob = wire;
  }

  /** Application-owned runtime cleanup invoked only after replacement data validates. */
  public var beforeReplace:Null<() -> Void> = null;

  public function allowsProjectFamilies():Bool return recipeRegistry == null;
  @:unobservable var publication:Null<FamilyDraft>;

  /** Explicit host allowlists remain closed to editor additions. */
  public function familyDraft():Null<FamilyDraft> {
    final project = designProject;
    final part = scene.part?.current?.partDocument;
    if (recipeRegistry != null || project == null || part == null) return null;
    final link = project.links.find(item -> item.kind == Part && project.location(item) == path);
    if (link == null) return null;
    if (publication == null || !publication.matches(project, link.id, part.source))
      publication = new FamilyDraft(this, project, link.id, part);
    return publication;
  }

  final recipeRegistry:Null<machinekit.component.ComponentRegistry>;

  public function new(demoContent:Bool = true,
      ?recipeRegistry:machinekit.component.ComponentRegistry) {
    this.recipeRegistry = recipeRegistry;
    this.demoContent = demoContent;
    document = createDocument();
    edits = new ProjectEditCoordinator(document);
    ObjectKindRegistry.contribute(standardWorkbenches.collectObjectKindProviders());
    scene = new EditorScene(demoContent ? null : [], document);
    sensors = new SensorConfiguration(null, document);
  }

  /** Source name before applying the document's explicit label override. */
  public function generatedName(id:String):Null<String> {
    if (projectBaseline != null) {
      for (record in projectBaseline) {
        if (record.id == id) return record.label;
      }
    }
    return null;
  }

  public function resetName(id:String):Bool {
    var name = generatedName(id);
    if (name == null || scene.object(id) == null) return false;
    // Saving omits this override; rebuilding can then supply a new source name.
    scene.setName(id, name);
    return true;
  }

  public function newDocument():Void {
    final nextDocument = createDocument();
    replace(new EditorScene(demoContent ? null : [], nextDocument),
      new SensorConfiguration(null, nextDocument),
      null,
      null,
      nextDocument);
  }

  /** An untitled part, with its first sketch open for drawing. */
  public function newPart():Void {
    openPart(null, HxonPartProject.EMPTY_SOURCE);
    scene.part?.beginProfile("XY");
  }

  public private(set) var architecture:Null<ArchitectureSession>;
  public private(set) var site:Null<SiteSession> = null;
  @:unobservable internal var fileWatcher:Null<HxonFileWatcher> = null;

  final standardWorkbenches = BuiltinWorkbenches.standard();

  /** The open document's workbenches. A building brings its own, so opening one changes the registry. */
  public function workbenches():WorkbenchRegistry return architecture?.workbenches ?? standardWorkbenches;

  public function workbenchContext(?files:SceneFileDialogs):WorkbenchContext {
    final editing = architecture;
    if (editing != null) return editing.workbenchContext(files);
    return new WorkbenchContext(mechanical != null || blueprintAssembly != null ? Assembly
      : scene.hasActiveSketchEdit() ? Sketch : Cad, scene, null, files);
  }

  public function newBuilding(name:String):Void {
    openBuilding(null, DesignProject.buildingTemplate(name));
    // A new building starts with the basic tools; the ribbon's All tools button shows the rest.
    final created = architecture;
    if (created != null) created.simpleMode = true;
  }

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
  internal static function loadVariantSafe(absolute:String):Result<Null<DocumentVariant>, String> {
    return DocumentVariant.load(absolute, path -> std.fs.Files.readText(path).mapErr(error -> {
      final reason = 'Could not read $path: ${error.describe()}';
      if (path == absolute) return reason;
      #if wasm
      // The page has no access to the files beside a picked one.
      return reason + ". Drop " + std.fs.Path.of(path).name() + " together with this variant, or open their folder";
      #else
      return reason;
      #end
    }));
  }

  /** Reads a design with the files it builds on. Null for a complete document. */
  static function loadVariant(absolute:String):Null<DocumentVariant> {
    return switch loadVariantSafe(absolute) {
      case Ok(found): found;
      case Err(reason): throw new Exception(reason);
    };
  }

  /** Opens a design file or, for a variant, the document that its files make together. */
  function openLayers(absolute:String, source:String, layers:Null<DocumentVariant>,
      ?parts:Map<String, String>, ?isPart:Bool, ?owner:DesignProject):Void {
    final importBase = layers != null && layers.layers.length > 0 ? layers.layers[0].path : absolute;
    try {
      if (isPart ?? absolute.endsWith(".part.hxon")) openPart(absolute, source);
      else openDesign(absolute, source, parts, owner, importBase);
    } catch (failure:Exception) {
      if (layers == null) throw failure;
      throw new Exception(layers.explain(failure.message));
    }
    variant = layers;
    savedSource = layers == null ? source : null;
    _ = syncFileWatch();
  }

  /** The text of the design file when it was last read or written here. A variant keeps the text of each layer instead. */
  internal var savedSource:Null<String>;

  /** Why the active variant file cannot hold this text of the document, or null when it can. */
  public function variantProblem(source:String):Null<String> return switch variant?.revise(source) {
    case Err(reason): reason;
    default: null;
  };

  function openBuilding(absolute:Null<String>, source:String, ?importBase:String):Void {
    final editing = new ArchitectureSession(this, source, importBase ?? absolute, sharedBlueprintCache);
    final owner = createDocument();
    var next:Null<EditorScene> = null;
    var sensors:SensorConfiguration;
    try {
      final data = editing.geometry.prepare(editing.live, editing.live.building,
        services: editing.shownServices());
      next = new EditorScene(data.records, owner, null, data.meshes);
      sensors = new SensorConfiguration(null, owner);
    } catch (error:Exception) {
      next?.dispose();
      editing.dispose();
      throw error;
    }
    try replace(next, sensors, absolute, null, owner) catch (error:Exception) {
      editing.dispose();
      throw error;
    }
    architecture = editing;
  }

  function openSite(absolute:Null<String>, source:String):Void {
    final siteSession = new SiteSession(source, absolute, sharedBlueprintCache);
    final owner = createDocument();
    var next:Null<EditorScene> = null;
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      final prepared = siteSession.prepareScene();
      next = new EditorScene(prepared.records, owner, null, prepared.meshes, viewOnly: true);
      nextSensors = new SensorConfiguration(null, owner);
      handedOff = true;
      replace(next, nextSensors, absolute, null, owner);
      site = siteSession;
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      siteSession.dispose();
      throw error;
    }
  }

  public private(set) var mechanical:Null<RecipeProject>;
  @:unobservable public final sharedBlueprintCache:CompiledBlueprintCache = new CompiledBlueprintCache(128);
  public private(set) var blueprintAssembly:Null<BlueprintAssemblySession> = null;
  @:unobservable public private(set) var blueprintGeometryCache:Null<BlueprintGeometryCache> = null;
  public private(set) var blueprintSimModel:Null<simkit.assembly.AssemblySimModel> = null;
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
  @:allow(app.blueprint.RecipeHandles) public private(set) var placementReport:Null<InterferenceReport>;

  /** Advisory result of the last interference check. It is never saved and is not part of history. */
  var interference:Null<{revision:app.blueprint.RecipeProject.RecipeProjection, report:InterferenceReport}>;
  /** Changes whenever the result or its highlighted pair does. */
  public private(set) var interferenceRevision:Int = 0;

  public function canCheckInterference():Bool return mechanical != null && mechanical.current.assembly != null;

  /** Check the accepted revision. Runs synchronously, so only call it for an explicit user action. */
  public function checkInterference():InterferenceReport {
    final project = mechanical ?? throw new Exception("No assembly to check");
    final current = project.current;
    final view = current.assembly ?? throw new Exception("No assembly to check");
    invalidateInterference();
    final report = InterferenceCheck.run([for (entry in view.occurrences()) {
      id: entry.occurrenceId,
      borrow: () -> current.occurrenceInstance(entry.path).shape()
    }], view.engagementAllowance);
    interference = {revision: current, report: report};
    interferenceRevision++;
    return report;
  }

  /** Null when there is no result for the revision now shown. */
  public function interferenceReport():Null<InterferenceReport> {
    final held = interference;
    final project = mechanical;
    return held == null || project == null || held.revision != project.current ? null : held.report;
  }

  /** Highlight both occurrences of a reported pair and select the first. */
  public function selectInterference(pair:InterferencePair):Bool {
    final report = interferenceReport();
    if (report == null || !report.interfering.contains(pair)) return false;
    final ids = [RecipeScene.objectId(pair.a), RecipeScene.objectId(pair.b)];
    scene.select(ids[0]);
    scene.highlightObjects(ids);
    interferenceRevision++;
    return true;
  }

  /** Discard the result and its highlight after anything moves or changes. */
  public function invalidateInterference():Void {
    if (interference == null) return;
    interference = null;
    scene.highlightObjects(null);
    interferenceRevision++;
  }

  /** Manifest ID of the open assembly. With an occurrence path it identifies an occurrence in the project. */
  public function mechanicalDocumentId():Null<String> {
    final project = designProject;
    if (mechanical == null || project == null || path == null) return null;
    for (link in project.links) {
      if (project.location(link) == path) return link.id;
    }
    return null;
  }

  /** Derived on each call; an open HXON recipe takes precedence over generated assembly data. */
  public function assemblyAuthority():AssemblyAuthority {
    final project = mechanical;
    if (project != null) return LinkedAssembly(project);
    return projectAssemblyDefinition != null && assemblyRuntime != null ? GeneratedAssembly : NoAssembly;
  }

  /** Whether linked parts can be placed: a saveable assembly that has some. */
  public function canSaveAssembly():Bool {
    final project = mechanical;
    return project != null && canSaveRecipeAssembly() && project.current.source.hasLinkedParts();
  }

  /** Whether the open recipe assembly is project-linked, so its source edits can be saved. */
  public function canSaveRecipeAssembly():Bool {
    final project = mechanical;
    return project != null && project.current.source.document.roots[0].kind == "assembly" && designProject != null
      && path != null;
  }

  /** The concentric mate of part `sceneId` that can be made a prismatic joint, or null. */
  public function prismaticCandidate(sceneId:String):Null<machinekit.authoring.CoaxialMate> {
    final project = mechanical;
    if (project == null || !canSaveAssembly()) return null;
    final source = project.current.source;
    final member = project.current.memberOf(sceneId);
    return source.coaxialMates().find(mate -> mate.child == member && source.prismaticRefusal(mate) == null);
  }

  /** Make the mate chosen on revision `base` a prismatic joint, as one undoable source edit. */
  public function makePrismatic(base:machinekit.authoring.RecipeDocument,
      mate:machinekit.authoring.CoaxialMate):Result<Bool, String> {
    final project = mechanical;
    if (project == null || !canSaveAssembly()) return Err("Joints can be made only in a project-linked assembly");
    if (project.current.source != base) return Err("Stale joint conversion");
    return project.apply(base, base.makePrismatic(mate));
  }

  /** The concentric mate of part `sceneId` that can be made a revolute joint, or null. */
  public function revoluteCandidate(sceneId:String):Null<machinekit.authoring.CoaxialMate> {
    final project = mechanical;
    if (project == null || !canSaveAssembly()) return null;
    final source = project.current.source;
    final member = project.current.memberOf(sceneId);
    return source.coaxialMates().find(mate -> mate.child == member && source.revoluteRefusal(mate) == null);
  }

  /** Make the mate chosen on revision `base` a revolute joint, as one undoable source edit. */
  public function makeRevolute(base:machinekit.authoring.RecipeDocument,
      mate:machinekit.authoring.CoaxialMate):Result<Bool, String> {
    final project = mechanical;
    if (project == null || !canSaveAssembly()) return Err("Joints can be made only in a project-linked assembly");
    if (project.current.source != base) return Err("Stale joint conversion");
    return project.apply(base, base.makeRevolute(mate));
  }

  /** Choices held by the screw inspector between rebuilds. */
  public var screwSeatChoice:Null<String>;
  public var screwLengthChoice:Null<Float>;

  /**
   * Seat one screw on the revision `base` the choice was made from, as one undoable source edit. Nothing changes
   * when it is refused.
   */
  public function placeScrew(base:machinekit.authoring.RecipeDocument, plate:String, connector:String, size:String,
      length:Float):Result<Bool, String> {
    final project = mechanical;
    if (project == null || !canSaveRecipeAssembly())
      return Err("Screws can be placed only in a project-linked recipe assembly");
    if (project.current.source != base) return Err("Stale screw placement");
    return project.apply(base, project.current.motorMounts().placeScrew(plate, connector, size, length));
  }

  /**
   * Put one through bolt with washers and nut on the revision `base` the seat was chosen from, as one undoable source
   * edit. Nothing changes when it is refused.
   */
  public function placeBoltStack(base:machinekit.authoring.RecipeDocument, plate:String,
      connector:String):Result<Bool, String> {
    final project = mechanical;
    if (project == null || !canSaveRecipeAssembly())
      return Err("Bolts can be placed only in a project-linked recipe assembly");
    if (project.current.source != base) return Err("Stale bolt placement");
    return project.apply(base, project.current.motorMounts().placeBoltStack(plate, connector));
  }

  internal function openDesign(absolute:Null<String>, source:String, ?parts:Map<String, String>, ?owner:DesignProject,
      ?importBase:String):Void {
    final parsed = switch std.document.Document.parse(source) {
      case Ok(document): document;
      case Err(problem): throw new Exception('Could not read the design: ${problem.describe(source)}');
    };
    if (parsed.roots.length != 1) throw new Exception("Expected one HXON document root");
    final root = parsed.roots[0];
    if (root.kind == "Building") {
      openBuilding(absolute, source, importBase);
      return;
    }
    if (root.kind == "Site") {
      openSite(absolute, source);
      return;
    }
    if (BlueprintAssemblySession.isBlueprintAssemblyDocument(parsed)) {
      openBlueprintAssembly(absolute, source, owner);
      return;
    }
    if (root.kind != "assembly" && root.kind != "components")
      throw new Exception("Unsupported design document " + root.kind);
    openMechanical(absolute, parsed, parts, owner:);
  }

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
  public function retryBlueprintRegistry():Result<projectkit.authoring.ComponentAssembly.EvaluatedAssembly, String>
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
  public function inspectSelected():Null<Result<Array<projectkit.authoring.ComponentAssembly.AssemblyParameterState>, String>>
    return ProjectBlueprintController.inspectSelected(this);

  internal function openMechanical(absolute:Null<String>, parsed:std.document.Document, parts:Null<Map<String, String>>,
      background:Bool = false, ?owner:DesignProject):Void {
    // Open, reopen and refresh all decide the contract here, before any generator can run.
    switch materia.hxon.AssemblyContract.resolve(parsed) {
      case Ok(Recipe):
      case Ok(Structural): throw new Exception(structuralCapability(parsed));
      case Err(reason): throw new Exception(reason);
    }
    final registry = recipeRegistry
      ?? (owner != null && parts != null ? ProjectFamilies.registry(owner, parsed, parts) : null);
    final recipe = switch machinekit.authoring.RecipeDocument.loadRegistered(parsed, parts, registry, owner?.path) {
      case Ok(value): value;
      case Err(reason): throw new Exception(reason);
    };
    var next:Null<EditorScene> = null;
    var revision = generation + 1;
    final project = new RecipeProject("project", recipe, view -> {
      final target = next;
      if (target != null) {
        final problem = variantProblem(view.source.document.source);
        if (problem != null) return Err(problem);
        final update = RecipeScene.prepare(view, ++revision);
        // Visibility belongs to the view, independently of placement history.
        for (record in update.records) {
          final previous = target.object(record.id);
          if (previous != null) {
            record.visible = previous.visible;
            record.hiddenBy = previous.hiddenBy.copy();
          }
        }
        target.replaceGeneratedGeometry(update.records, update.meshes);
        placementReport = null;
        insertion = null;
        invalidateInterference();
        placementError = null;
      }
      return Ok();
    }, MAX_HISTORY_ESTIMATED_BYTES);
    var nextSensors:Null<SensorConfiguration> = null;
    var handedOff = false;
    try {
      final data = RecipeScene.prepare(project.current, generation + 1);
      next = new EditorScene(data.records, project.document, null, data.meshes, viewOnly: true);
      next.prepareCadDetails();
      nextSensors = new SensorConfiguration(null, project.document);
      handedOff = true;
      replace(next, nextSensors, absolute, null, project.document, background);
      mechanical = project;
    } catch (error:Exception) {
      if (!handedOff) {
        next?.dispose();
        nextSensors?.dispose();
      }
      project.close();
      throw error;
    }
  }

  /** The structural compiler reports the document's own errors first. A valid one still has no solids. */
  static function structuralCapability(parsed:std.document.Document):String {
    final compiled = switch materia.hxon.AssemblyHxon.parse(parsed.source) {
      case Ok(value): value;
      case Err(reason): return "Structural assembly: " + reason;
    };
    return 'Structural assembly "${compiled.definition.id}" (${materia.hxon.AssemblyContract.STRUCTURAL}) has no '
      + "geometry the project viewport can build: it describes components, connectors and joints, and part_source "
      + "links are not loaded. The file was not changed. Edit it as HXON source.";
  }

  internal function openPart(absolute:Null<String>, source:String):Void {
    final owner = createDocument();
    final part = HxonPartProject.open(source, owner);
    try replace(part.scene, new SensorConfiguration(null, owner, true), absolute, null, owner)
    catch (failure:Exception) {
      part.close();
      throw failure;
    }
  }

  public private(set) var designProject:Null<DesignProject>;

  /** Open the exact text checked by ProjectKit without a second, unbounded file read. */
  public function openLinked(selection:DesignProject.DesignSelection):Void {
    final item = selection.item;
    final absolute = selection.project.location(item.link);
    openLayers(absolute, item.document.source, item.variant, item.parts, item.link.kind == Part,
      selection.project);
    if (mechanical != null) mechanical.variantFiles = DesignProject.variantFiles(item);
    designProject = selection.project;
  }

  static function usesFile(layers:Null<DocumentVariant>, saved:String):Bool
    return layers != null && layers.layers.exists(layer -> layer.path == saved);

  /** Saved files this assembly uses that its geometry does not show yet. */
  var pendingRefresh:Array<String> = [];

  /** Refresh a dependent tab, or keep the file for `retryRefresh` when that is not possible now. */
  internal function refreshSavedPart(saved:String):Null<String> {
    final project = designProject;
    final assembly = mechanical;
    if (project == null || assembly == null) return null;
    final source = assembly.current.source;
    if (saved == path) return null;
    final uses = usesFile(variant, saved) || assembly.variantFiles.contains(saved)
      || project.links.exists(link -> source.referencesPart(link.id) && project.location(link) == saved);
    if (!uses) return null;
    if (!pendingRefresh.contains(saved)) pendingRefresh.push(saved);
    return retryRefresh(true);
  }

  /**
   * Rebuild from the pending files once nothing unsaved would be lost. This starts a new history. A failure returns its
   * reason, and leaves the files pending and the previous projection live.
   */
  internal function retryRefresh(background:Bool = false):Null<String> {
    final project = designProject;
    if (pendingRefresh.length == 0 || project == null || mechanical == null) return null;
    final link = project.links.find(candidate -> project.location(candidate) == path);
    if (link == null) return null;
    try {
      if (isDirty()) throw new Exception("The assembly has unsaved changes. Save or undo them to refresh.");
      if (recipeDraft?.live(this) == true && recipeDraft?.hasChanges() == true)
        throw new Exception("Apply or cancel the component edit before refreshing.");
      if (patternDraft?.live(this) == true)
        throw new Exception("A pattern edit is open. Apply or cancel it, then save to refresh.");
      final item = project.read(link.id).item;
      if (ProjectPersistence.changedOnDisk(this, pendingRefresh) != null)
        throw new Exception("The assembly changed on disk. Reopen it to load the changes.");
      openMechanical(path, item.document, item.parts, background, project);
      variant = item.variant;
      savedSource = item.variant == null ? item.document.source : null;
      if (mechanical != null) mechanical.variantFiles = DesignProject.variantFiles(item);
      designProject = project;
      return null;
    } catch (failure:Exception) {
      assemblyRefreshError = 'Showing previous geometry for ${link.label}. ${failure.message}';
      return assemblyRefreshError;
    }
  }

  internal function attachProject(project:DesignProject):Void {
    designProject = project.links.exists(link -> project.location(link) == path) ? project : null;
  }

  /** Open a linked `.project.hxon` design project or HXON document. */
  public function openProject(file:String):Bool return tryOpenDesign(file);

  public function tryOpenDesign(file:String):Bool {
    if (!file.endsWith(".hxon")) return false;
    if (file.endsWith(".project.hxon")) {
      final selection = DesignProject.inspect(file);
      if (selection == null) return false;
      openLinked(selection);
    } else {
      open(file);
    }
    return true;
  }

  public function open(file:String):Void {
    final absolute = checkedPath(file);
    if (absolute.endsWith(".hxon")) {
      final layers = loadVariant(absolute);
      openLayers(absolute, layers == null ? FileAccess.readText(absolute) : layers.source, layers);
      return;
    }
    if (openArtifact(absolute)) return;
    openContent(absolute, switch std.fs.Files.readText(absolute) {
      case Ok(content): content;
      case Err(error): throw 'Could not read scene "$absolute": ${error.describe()}';
    });
  }

  /** Open a bundled example as an untitled document so Save requests a new path. */
  public function openExample(file:String):Void {
    if (file.endsWith(".hxon")) {
      open(file);
      path = null;
      blueprintAssembly?.attachPath(null);
      // The copy is a complete document, so that it can be saved anywhere.
      variant = null;
      savedSource = null;
      return;
    }
    final absolute = checkedPath(file);
    if (openArtifact(absolute)) return;
    final text = switch std.fs.Files.readText(absolute) {
      case Ok(content): content;
      case Err(error): throw 'Could not read scene example "$absolute": ${error.describe()}';
    };
    openContent(absolute, text);
    path = null;
  }

  function openArtifact(absolute:String):Bool {
    // A prebuilt artifact is binary, so it is read as bytes by the artifact loader, never as scene text.
    if (!ProjectSourceLoader.isPrebuilt(absolute)) return false;
    var generated:GeneratedAssemblyScene;
    try generated =
      ProjectSourceLoader.load(absolute) catch (error:Exception)
      throw 'Could not read scene artifact "$absolute": ${error}';
    openGeneratedProject(generated, absolute);
    return true;
  }

  /** Transfer an unsaved document across a development module reload. */
  public function liveState():String return ProjectPersistence.liveState(this);

  public function restoreLiveState(value:String):Void ProjectPersistence.restoreLiveState(this, value);

  @:allow(app.project.SceneDocumentController)
  internal function openContent(absolute:String, text:String, ?snapshot:ProjectManifestSnapshot):Void {
    final root = SceneCodec.parse(text);
    final motionsField = root.field("robotMotions");
    final loadedMotions = RobotMotionTrack.decode(motionsField == null || motionsField.match(std.json.JsonValue.Null)
      ? null : CanonicalJson.fromJson(motionsField));
    final loadedMaterials = SceneCodec.decodeCustomMaterialsRoot(root);
    final project = SceneCodec.decodeProjectRoot(root);
    if (project != null) {
      ProjectPersistence.openProjectDocument(this, absolute, root, project, loadedMaterials, snapshot);
      customMaterials = loadedMaterials;
      robotMotions = loadedMotions;
      return;
    }
    final script = SceneCodec.decodeScriptRoot(root);
    if (script != null) {
      final nextDocument = createDocument();
      var ownership:Null<ScriptOwnership> = null;
      var materialized:ScriptMaterialization;
      try {
        ownership = new ScriptOwnership(script.reference, script, nextDocument);
        materialized = ownership.materialize();
      } catch (error:Exception) {
        ownership?.dispose();
        throw error;
      }
      replace(materialized.scene, materialized.sensors, absolute, ownership, nextDocument);
      customMaterials = loadedMaterials;
      robotMotions = loadedMotions;
      return;
    }
    final data = SceneCodec.decodeRoot(root);
    final nextDocument = createDocument();
    final next = new EditorScene(data, nextDocument);
    var nextSensors:SensorConfiguration;
    var createdSensors:Null<SensorConfiguration> = null;
    try {
      nextSensors = new SensorConfiguration(SceneCodec.decodeSensorsRoot(root), nextDocument);
      createdSensors = nextSensors;
    } catch (error:Exception) {
      next.dispose();
      createdSensors?.dispose();
      throw error;
    }
    replace(next, nextSensors, absolute, null, nextDocument);
    customMaterials = loadedMaterials;
    robotMotions = loadedMotions;
  }

  public function openScript(reference:String):ScriptMaterialization {
    final nextDocument = createDocument();
    var ownership = new ScriptOwnership(reference, null, nextDocument), materialized:ScriptMaterialization;
    try materialized = ownership.materialize() catch (error:Exception) {
      ownership.dispose();
      throw error;
    }
    replace(materialized.scene, materialized.sensors, null, ownership, nextDocument);
    return materialized;
  }

  /** Open everything a project's generator made, retaining its source manifest. */
  public function openGeneratedProject(generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void
    ProjectPersistence.openGeneratedProject(this, generated, manifestPath);

  /** Open generated geometry while retaining its source manifest. */
  public function openGeneratedScene(data:Array<SceneObjectData>,
      ?manifestPath:String,
      ?geometryBySnapshot:Map<String, GeometryData>,
      ?assemblyDefinition:AssemblyDefinition,
      ?assemblyState:AssemblyStateRecord,
      ?localCentersByDefinition:Map<String, Array<Float>>,
      metresPerUnit:Float = 1.0,
      ?physical:AssemblyPhysicalData,
      ?recipeText:String,
      ?motions:Array<RobotMotionTrack>,
      ?faceDescriptors:Map<String, String>,
      ?cnc:CncJob,
      ?mobile:SceneArtifactMobileBase,
      ?work:Array<SceneArtifactMission>,
      ?tools:Array<SceneArtifactRobotTool>,
      ?sensors:Array<SceneArtifactRobotSensor>,
      ?machine:materia.project.SceneArtifact.SceneArtifactMachineMotion,
      ?model:cadkit.modeling.CompiledAssembly,
      ?cellControllers:Array<materia.project.SceneArtifact.SceneArtifactCellController>,
      ?cellSignals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal>,
      ?sheetStocks:Array<materia.project.SceneArtifactSheet>,
      ?print:materia.project.SceneArtifact.SceneArtifactPrinting,
      ?wire:WireCutJob):Void ProjectPersistence.openGeneratedScene(this,
    data,
    manifestPath,
    geometryBySnapshot,
    assemblyDefinition,
    assemblyState,
    localCentersByDefinition,
    metresPerUnit,
    physical,
    recipeText,
    motions,
    faceDescriptors,
    cnc,
    mobile,
    work,
    tools,
    sensors,
    machine,
    model,
    cellControllers,
    cellSignals,
    sheetStocks,
    print,
    wire);

  public static function projectFile(absolute:String, reference:String):String {
    if (std.fs.Path.of(reference).isAbsolute()) return reference;
    final parent = std.fs.Path.of(absolute).parent();
    return parent == null ? reference : parent.join(reference).toString();
  }

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<app.editor.extrusion.ExtrusionPlacement.ExtrusionTarget> {
    final recipe = recipeDocument, state = assemblyRuntime;
    if (recipe == null || state == null || !sceneId.startsWith("project:")) return null;
    final occurrence = sceneId.removePrefix("project:");
    for (element in recipe.allElements()) {
      final identity = element.property("machinekit.occurrence");
      if (!(element is InstanceElement) || identity == null || identity.value != occurrence) continue;
      final part = MachineKitRecipes.component(element);
      if (!(part is machinekit.extrusion.ExtrusionMember)) return null;
      final pose = state.worldPose(occurrence), factor = assemblyMetresPerUnit * 1000;
      return {
        member: part,
        pose: new AssemblyFrame(pose.x * factor, pose.y * factor, pose.z * factor, pose.qx, pose.qy, pose.qz, pose.qw)
      };
    }
    return null;
  }

  internal function configureAssembly(target:EditorScene, definition:Null<AssemblyDefinition>):Void
    ProjectAssemblyController.configureAssembly(this, target, definition);

  internal function installAssemblyRuntime(definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      ?dependentJointIds:Array<String>,
      ?faceDescriptors:Map<String, String>,
      ?mates:ProjectAssemblyMates,
      ?generated:AssemblyDefinition,
      ?mateProblem:String):Void ProjectAssemblyController.installAssemblyRuntime(this,
    definition,
    state,
    centers,
    metresPerUnit,
    dependentJointIds,
    faceDescriptors,
    mates,
    generated,
    mateProblem);

  internal static function overlayDefinition(generated:Null<AssemblyDefinition>,
      overlay:ProjectAssemblyMates,
      descriptors:Null<Map<String, String>>):{
        definition:Null<AssemblyDefinition>,
        overlay:ProjectAssemblyMates,
        problem:Null<String>
      } return ProjectAssemblyController.overlayDefinition(generated, overlay, descriptors);

  /**
   * The joint the mates of part `sceneId` amount to (see `AssemblyMateJoints.infer`), or null when the project has
   * no assembly or the part is not a root occurrence. Cached until the assembly next changes.
   */
  public function assemblyMateJoint(sceneId:String):Null<AssemblyMateJoint>
    return ProjectAssemblyController.assemblyMateJoint(this, sceneId);

  /**
   * Replaces the mates of part `sceneId` by the joint they amount to (a turn makes a revolute joint, a slide a
   * prismatic one), as one undoable edit; returns the joint's id. The part keeps its place (the joint starts at 0)
   * and from then on moves, drags and simulates on the joint.
   */
  public function convertMatesToJoint(sceneId:String):String
    return ProjectAssemblyController.convertMatesToJoint(this, sceneId);

  /**
   * Mates face `firstFace` of occurrence `first` (a scene id, `project:<occurrence>`) to face `secondFace` of
   * `second`, as one undoable edit; returns the mate's id.
   */
  public function addAssemblyFaceMate(kind:AssemblyMateKind,
      first:String,
      firstFace:Int,
      second:String,
      secondFace:Int,
      ?value:Float):String return ProjectAssemblyController.addAssemblyFaceMate(this,
    kind,
    first,
    firstFace,
    second,
    secondFace,
    value);

  /** Mates two existing connectors (named on the components of `first` and `second`), as one undoable edit. */
  public function addAssemblyConnectorMate(kind:AssemblyMateKind,
      first:String,
      firstConnector:String,
      second:String,
      secondConnector:String,
      ?value:Float):String return ProjectAssemblyController.addAssemblyConnectorMate(this,
    kind,
    first,
    firstConnector,
    second,
    secondConnector,
    value);

  /** Removes mate `id` (and the face connectors only it named), as one undoable edit; the parts stay where they are. */
  public function removeAssemblyMate(id:String):Bool return ProjectAssemblyController.removeAssemblyMate(this, id);

  /** The feature face `faceIndex` of part `sceneId` offers a mate (from the project's face descriptors), or null. */
  public function assemblyFaceFeature(sceneId:String,
      faceIndex:Int):Null<cadkit.parametric.GeometricConnectors.GeometricFeatureKind>
    return ProjectAssemblyController.assemblyFaceFeature(this, sceneId, faceIndex);

  /** Whether faces of this project's parts can be mated (it has an assembly and described faces). */
  public function canMateFaces():Bool return ProjectAssemblyController.canMateFaces(this);

  /** Whether the mates still let part `sceneId` move (see `AssemblyMateSolveResult.movable`). */
  public function assemblyPartStillFree(sceneId:String):Bool
    return ProjectAssemblyController.assemblyPartStillFree(this, sceneId);

  /** A one-line account of the mates for the status bar, or null when there are none. */
  public function assemblyMateStatus():Null<String> return ProjectAssemblyController.assemblyMateStatus(this);

  /** Change a tree-joint coordinate as one undoable editor operation. */
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool
    return ProjectAssemblyController.setAssemblyJointCoordinate(this, jointId, value);

  /** Persist the displayed pose only through this explicit, undoable design edit. */
  public function saveCurrentPoseAsInitial():Bool return ProjectAssemblyController.saveCurrentPoseAsInitial(this);

  public function initialJointCoordinate(id:String, fallback:Float):Float
    return ProjectAssemblyController.initialJointCoordinate(this, id, fallback);

  public function beginAssemblyJointEdit(jointId:String):ProjectJointEdit
    return ProjectAssemblyController.beginAssemblyJointEdit(this, jointId);

  @:allow(app.project.ProjectJointEdit) function previewJointEdit(before:AssemblyStateRecord,
      jointId:String, value:Float):Void ProjectAssemblyController.previewJointEdit(this, before, jointId, value);

  /**
   * Moves joints as a live device asks (a pendant's wheel): each jog adds its distance, in the joint's display units, to the joint's
   * position, held within its limits. Like dragging a joint it changes the shown pose only; nothing is recorded in the history.
   */
  public function applyLiveJogs(jogs:Array<materia.project.LiveDisplay.LiveJog>):Void
    ProjectAssemblyController.applyLiveJogs(this, jogs);

  public function assemblyJointIsDependent(jointId:String):Bool return assemblyDependentJoints.exists(jointId);

  /** A separate kinematic state for procedure display; the live runtime is never edited. */
  public function presentationJointPoses(overrides:Map<String, Float>):Map<String, AssemblyFrame>
    return ProjectAssemblyController.presentationJointPoses(this, overrides);

  /** Authored procedures cannot claim planner evidence. Generated originals remain read-only. */
  public function savePresentationProcedure(procedure:materia.presentation.AssemblyPresentation.Procedure):Void
    ProjectAssemblyController.savePresentationProcedure(this, procedure);

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public function savePresentationOffset(offset:materia.presentation.AssemblyPresentation.ExplodeOffset):Void
    ProjectAssemblyController.savePresentationOffset(this, offset);

  /** Save or update an authored view as one undoable display-only edit. */
  public function savePresentationView(view:PresentationView):Void
    ProjectAssemblyController.savePresentationView(this, view);

  /** Metres in one unit of the project's assembly. */
  public function assemblyUnitMetres():Float return assemblyMetresPerUnit;
  public function presentationCenters():Null<ReadonlyMap<String, Array<Float>>> return assemblyLocalCentersByDefinition;

  /**
   * Shows the assembly with these joints (by id, in the assembly's units) set, without recording history: a mirror of a
   * machine somewhere else, which the editor follows rather than edits. Joints the assembly does not have are refused.
   */
  public function previewAssemblyJoints(values:Map<String, Float>):Void
    ProjectAssemblyController.previewAssemblyJoints(this, values);

  /**
   * Starts an IK drag of an assembly occurrence (`project:<id>`) from a world point in metres: the
   * point follows the targets given to `update`, moving the joints above it and the dependent joints
   * (so closures stay closed). Returns null when nothing can move it.
   */
  public function beginAssemblyDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>
    return ProjectAssemblyController.beginAssemblyDrag(this, sceneId, worldPoint);

  /** Whether the assembly is still the one seen now: false after any edit, undo, refresh or load. */
  @:allow(app.project.ProjectAssemblyDrag) function assemblyRevisionCheck():() -> Bool
    return ProjectAssemblyController.assemblyRevisionCheck(this);

  /** Drops a drag's preview and shows the recorded configuration again, without recording history. */
  @:allow(app.project.ProjectAssemblyDrag) function discardAssemblyPreview():Void
    ProjectAssemblyController.discardAssemblyPreview(this);

  /**
   * Shows a drag's preview, the configuration `record` with each occurrence at `poseOf(occurrence)`, without recording
   * history.
   */
  @:allow(app.project.ProjectAssemblyDrag) function previewAssemblyDrag(record:AssemblyStateRecord,
      poseOf:(String) -> AssemblyFrame):Void ProjectAssemblyController.previewAssemblyDrag(this, record, poseOf);

  @:allow(app.project.ProjectAssemblyDrag) @:allow(app.project.ProjectJointEdit) function finishAssemblyDrag(label:String,
      before:AssemblyStateRecord,
      after:Null<AssemblyStateRecord>):Bool
    return ProjectAssemblyController.finishAssemblyDrag(this, label, before, after);

  /** Select whether a tree coordinate is driven by the user or solved from loop closures. */
  public function setAssemblyJointDependent(jointId:String, dependent:Bool):Bool
    return ProjectAssemblyController.setAssemblyJointDependent(this, jointId, dependent);

  /** Publishes a validated candidate without touching the currently running simulation. */
  public function reloadScript():ScriptMaterialization {
    final ownership = scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ownership.reload();
    replace(materialized.scene, materialized.sensors, path, ownership, document, true);
    return materialized;
  }

  public function refreshScriptOverrides():ScriptMaterialization {
    final ownership = scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    final materialized = ownership.materialize();
    try scene.reconcileRecords(materialized.scene.records()) catch (error:Exception) {
      materialized.scene.dispose();
      materialized.sensors.dispose();
      throw error;
    }
    materialized.scene.dispose();
    final previousSensors = sensors;
    sensors = materialized.sensors;
    previousSensors.dispose();
    return {scene: scene, sensors: sensors, backend: materialized.backend, timestep: materialized.timestep};
  }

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

  public function label():String {
    var name = path == null ? "Untitled" : std.fs.Path.of(path).name();
    return name + (isDirty() ? " *" : "");
  }

  public function isDirty():Bool return document.isDirty || scene.hasUnsavedSketchDraftChanges()
    || (architecture != null && architecture.draft != architecture.accepted)
    || (blueprintAssembly != null && blueprintAssembly.isDirty);

  internal function replace(next:EditorScene,
      nextSensors:SensorConfiguration,
      file:Null<String>,
      nextOwnership:Null<ScriptOwnership>,
      nextDocument:EditorDocument,
      ?preserveRuntime:Bool = false):Void {
    if (next == null || nextSensors == null || nextDocument == null || next.document != nextDocument
      || nextSensors.document != nextDocument || (nextOwnership != null && nextOwnership.document != nextDocument)) {
      next?.dispose();
      nextSensors?.dispose();
      if (nextOwnership != null && nextOwnership != scriptOwnership) nextOwnership.dispose();
      throw "Project state must share its owning EditorDocument";
    }
    try {
      if (!preserveRuntime && beforeReplace != null) beforeReplace();
    } catch (failure:Exception) {
      next.dispose();
      nextSensors.dispose();
      if (nextOwnership != null && nextOwnership != scriptOwnership) nextOwnership.dispose();
      throw failure;
    }
    final previousArchitecture = architecture;
    final previousSite = site;
    final previousMechanical = mechanical;
    final previousBlueprint = blueprintAssembly;
    fileWatcher?.stop();
    invalidateInterference();
    assemblyRefreshError = null;
    externalChangeNotice = null;
    publication = null;
    designProject = null;
    variant = null;
    mechanical = null;
    resetBlueprintState(false);
    savedSource = null;
    pendingRefresh = [];
    recipeDraft = null;
    placementError = null;
    architecture = null;
    site = null;
    final previous = scene;
    final previousSensors = sensors;
    final previousOwnership = scriptOwnership;
    final previousRecipe = recipeDocument;
    releaseFrameRecipes(previousRecipe);
    document = nextDocument;
    edits = new ProjectEditCoordinator(nextDocument);
    scene = next;
    sensors = nextSensors;
    scriptOwnership = nextOwnership;
    projectReference = null;
    projectVariant = null;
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
    projectPhysical = null;
    customMaterials = [];
    robotMotions = [];
    cncJob = null;
    mobileBase = null;
    missions = null;
    robotTools = [];
    robotSensors = [];
    machineMotion = null;
    hobbingScenario = null;
    controllers = [];
    signals = [];
    sheets = [];
    printJob = null;
    wireJob = null;
    assemblyRuntime = null;
    assemblyLocalCentersByDefinition = null;
    assemblyMetresPerUnit = 1.0;
    assemblyOccurrenceIds.clear();
    assemblyDependentJoints.clear();
    path = file;
    placementReport = null;
    insertion = null;
    generation++;
    previousArchitecture?.dispose();
    previousSite?.dispose();
    previous.part?.close();
    previousMechanical?.close();
    previousBlueprint?.close();
    previous.dispose();
    previousSensors.dispose();
    if (previousOwnership != null && previousOwnership != nextOwnership) previousOwnership.dispose();
    if (previousRecipe != null) {
      MachineKitRecipes.forget(previousRecipe);
      previousRecipe.close();
    }
  }

  public function extrusionFrameSettings():Null<machinekit.extrusion.ExtrusionFrameBuilder>
    return app.editor.extrusion.ExtrusionFrameEditing.settings(this);

  public function extrusionFrameProblems(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Array<String>
    return app.editor.extrusion.ExtrusionFrameEditing.problems(this, proposed);

  public function resizeExtrusionFrame(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Bool
    return app.editor.extrusion.ExtrusionFrameEditing.resize(this, proposed);

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:() -> Void):Bool {
    final recipe = recipeDocument;
    if (recipe == null || projectReference == null) throw "This project has no editable recipe document";
    final activeRecipe = recipe;
    // A failed action leaves the editor history where it was, so the recipe has to go back too.
    function refresh(revert:() -> Void):Void {
      try ProjectPersistence.refreshRecipeScene(this) catch (error:Exception) {
        revert();
        try ProjectPersistence.refreshRecipeScene(this) catch (_:Exception) {
          // `error` is what is reported; the recipe is already back to its last good state.
        }
        throw error;
      }
    }
    var first = true;
    return edits.apply(label, () -> {
      if (first) {
        // Cancelling, unlike undoing, keeps the recipe's redo entries, which the editor history also keeps.
        final transaction = activeRecipe.beginTransaction();
        try change() catch (error:Exception) {
          transaction.cancel();
          throw error;
        }
        refresh(() -> transaction.cancel());
        transaction.commit();
        first = false;
      } else {
        if (!activeRecipe.redo()) throw "Recipe redo history is out of sync";
        refresh(() -> {
          activeRecipe.undo();
        });
      }
    }, () -> {
      if (!activeRecipe.undo()) throw "Recipe undo history is out of sync";
      refresh(() -> {
        activeRecipe.redo();
      });
    });
  }

  function applyAssemblyStateRecord(stateRecord:AssemblyStateRecord):Void
    ProjectAssemblyController.applyAssemblyStateRecord(this, stateRecord);

  internal function projectSaveData(destination:String):{record:ProjectSceneRecord,
    authored:Array<SceneObjectData>} return ProjectPersistence.projectSaveData(this, destination);

  static function addDeltas(result:Array<ProjectFieldOverride>,
      id:String,
      item:SceneObjectData,
      source:SceneObjectData,
      includePose:Bool):Void ProjectPersistence.addDeltas(result, id, item, source, includePose);

  static function applyDeltas(source:SceneObjectData,
      id:String,
      edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):SceneObjectData
    return ProjectPersistence.applyDeltas(source, id, edits, diagnostics, materials);

  internal static function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):Array<SceneObjectData>
    return ProjectPersistence.materializeProject(baseline, project, authored, diagnostics, materials);

  @:allow(app.project.SceneDocumentController)
  internal static function checkedPath(value:String):String {
    if (value.trim() == "" || SceneCodec.containsNul(value)) throw "Choose a valid scene filename";
    // fullPath/realpath requires an existing destination; Save As does not.
    return std.fs.Path.of(value).isAbsolute() ? value : std.fs.Files.workingDirectory().toString() + "/" + value;
  }

  function releaseFrameRecipes(except:Null<cadkit.parametric.Document>):Void {
    for (recipe in retainedFrameRecipes) {
      if (recipe != except) {
        MachineKitRecipes.forget(recipe);
        recipe.close();
      }
    }
    retainedFrameRecipes.truncate(0);
  }

  public function dispose():Void {
    final activeWatcher = fileWatcher;
    fileWatcher = null;
    activeWatcher?.dispose();
    final currentArch = architecture;
    currentArch?.dispose();
    architecture = null;
    final currentSite = site;
    currentSite?.dispose();
    site = null;
    scene.part?.close();
    mechanical?.close();
    resetBlueprintState(true);
    sharedBlueprintCache.dispose();
    releaseFrameRecipes(recipeDocument);
    scene.dispose();
    sensors.dispose();
    scriptOwnership?.dispose();
    final recipe = recipeDocument;
    if (recipe != null) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
    }
  }

  function resetBlueprintState(closeSession:Bool):Void {
    if (closeSession) blueprintAssembly?.close();
    blueprintAssembly = null;
    blueprintGeometryCache?.clear();
    blueprintGeometryCache = null;
    blueprintSyncedRevision = -1;
    blueprintSyncedParameterPreviewRevision = -1;
    blueprintSimModel = null;
  }

  internal static function encodeRecipe(recipe:Null<cadkit.parametric.Document>):Null<String> {
    return recipe == null ? null : MachineKitRecipes.encode(recipe);
  }

  internal static function decodeRecipe(text:Null<String>):Null<cadkit.parametric.Document> {
    if (text == null) return null;
    machinekit.extrusion.ExtrusionComponents.registerDefault();
    return MachineKitRecipes.decode(text);
  }

  internal static function reconcileRecipe(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } {
    machinekit.extrusion.ExtrusionComponents.registerDefault();
    return MachineKitRecipes.reconcile(freshText, savedText, diagnostics);
  }

  internal static function createDocument():EditorDocument return new EditorDocument("project",
    new EditHistory(MAX_HISTORY_OPERATIONS, MAX_HISTORY_ESTIMATED_BYTES));
}
