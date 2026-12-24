package app;

import app.GeneratedAssemblyScene;
import app.ProjectSceneRecord.ProjectFieldOverride;
import app.ProjectSceneRecord.ProjectSceneInstance;
import app.ScriptOwnership.ScriptMaterialization;
import app.editor.ObjectKindRegistry;
import app.workbench.BuiltinWorkbenches;
import app.workbench.Workbench.WorkbenchContext;
import app.workbench.WorkbenchRegistry;
import bimkit.BimDocument;
import cadkit.modeling.AssemblyDrag;
import cadkit.modeling.AssemblyMateDrag;
import cadkit.modeling.AssemblyMateJoints;
import cadkit.modeling.AssemblyMateJoints.AssemblyMateJoint;
import cadkit.modeling.AssemblyMateSolver.AssemblyMateSolveResult;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.GeometricConnectors.GeometricConnectorError;
import cadkit.parametric.GeometricConnectors.PlanarFaceDescriptor;
import cadkit.parametric.InstanceElement;
import haxeon.ui.Path;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import machinekit.assembly.InterferenceCheck;
import machinekit.assembly.InterferenceCheck.InterferencePair;
import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.document.MachineKitRecipes;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence;
import materia.assembly.AssemblyDefinition.AssemblyJointLimits;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyMate;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationEdits;
import materia.presentation.PresentationEdits.AuthoredPresentation;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.AtomicWrite;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import nativekit.scene.GeometryData;
import processkit.session.RobotMotionTrack;
import projectkit.authoring.DocumentVariant;
import spatialkit.LengthUnit;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import toolpathkit.motion.CncJob;

/** Owns the current document; unsuccessful I/O leaves it and its history intact. */
class ProjectDocumentSession implements Observable implements std.Disposable {
  public static inline var MAX_HISTORY_OPERATIONS:Int = 1000;
  public static inline var MAX_HISTORY_ESTIMATED_BYTES:Int = 64 * 1024 * 1024;

  public private(set) var document:EditorDocument;
  public private(set) var edits:ProjectEditCoordinator;
  public private(set) var scene:EditorScene;
  public private(set) var sensors:SensorConfiguration;
  public private(set) var bim:BimDocument;
  public private(set) var recipeDocument:Null<cadkit.parametric.Document> = null;
  final retainedFrameRecipes:Array<cadkit.parametric.Document> = [];
  public private(set) var path:Null<String> = null;
  public private(set) var generation:Int = 0;
  public private(set) var scriptOwnership:Null<ScriptOwnership> = null;
  public private(set) var projectReference:Null<String> = null;
  /** Selected configuration or study in the source project. */
  public private(set) var projectVariant:Null<String> = null;
  var initialAssemblyState:Null<AssemblyStateRecord> = null;
  /** Source definition bound to the runtime; compiled models own a separate snapshot. */
  var assemblyRuntimeDefinition:Null<AssemblyDefinition> = null;
  public private(set) var presentationGeometryFingerprint:String = "";
  public private(set) var navigation:Null<Array<materia.project.SceneSourceMap.SceneNavigation>> = null;
  public private(set) var presentation:Null<AssemblyPresentation> = null;
  var generatedPresentation:Null<AssemblyPresentation>;
  var authoredPresentation:Null<AuthoredPresentation>;
  public private(set) var projectAssemblyDefinition:Null<AssemblyDefinition> = null;
  public private(set) var projectAssemblyState:Null<AssemblyStateRecord> = null;
  var assemblyDragPreview:Null<AssemblyStateRecord> = null;
  /**
   * The joint state the scene shows right now: the state a drag in the scene is previewing, else the recorded one. The recorded
   * state changes only when a drag is released, so whatever follows the joints live (the machine controls, a simulated display)
   * reads this.
   */
  public var liveAssemblyState:Null<AssemblyStateRecord> {
    get {
      return assemblyDragPreview == null ? projectAssemblyState : assemblyDragPreview;
    }
  }

  public private(set) var projectPhysical:Null<AssemblyPhysicalData> = null;
  /** Face descriptors written by the project generator for one assembly definition. */
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String> return definitionId == null
    ? null : assemblyFaceDescriptors.get(definitionId);

  /** Measured planar faces, in the CAD coordinate frame and units of the part. */
  public function assemblyPlanarFacesFor(definitionId:String):Null<Array<PlanarFaceDescriptor>> {
    var descriptors = assemblyFaceDescriptorsFor(definitionId);
    return descriptors == null ? null : cadkit.parametric.GeometricConnectors.planarFaces(descriptors);
  }

  /** Preview centre in assembly CAD units; multiply by assemblyUnitMetres() for scene metres. */
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>> {
    var centers = assemblyLocalCentersByDefinition;
    var value = centers == null ? null : centers.get(definitionId);
    return value == null ? null : value.copy();
  }
  public private(set) var customMaterials:Array<MaterialDef> = [];
  public private(set) var robotMotions:Array<RobotMotionTrack> = [];
  /** Vacuum commands the open project ships with; they are not part of the saved document. */
  /** The project's machining job, run on its machine in the simulation. */
  public private(set) var cncJob:Null<CncJob> = null;
  /** The project's assembly is a wheeled robot that drives on the floor in the simulation. */
  public private(set) var mobileBase:Null<SceneArtifactMobileBase> = null;
  /** Work the project's robot does on its own in the simulation. */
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
  var assemblyRuntime:Null<AssemblyState> = null;
  /** Mates authored over the generated assembly, and the face connectors they name (see `ProjectAssemblyMates`). */
  public private(set) var assemblyMates:ProjectAssemblyMates = ProjectAssemblyMates.empty();
  /** The last placement by the mates: status and diagnosis; null when there are none. */
  public private(set) var assemblyMateResult:Null<AssemblyMateSolveResult> = null;
  /** Why the mates could not be laid over the rebuilt project (a face lost or ambiguous), or null. */
  public private(set) var assemblyMateProblem:Null<String> = null;
  var assemblyFaceDescriptors:Map<String, String> = new Map();
  /** The project's own definition, before the mates overlay; `projectAssemblyDefinition` is it with the overlay laid over. */
  var generatedAssemblyDefinition:Null<AssemblyDefinition> = null;
  var mateJointCache:Null<{key:String, joint:AssemblyMateJoint}> = null;
  var assemblyRevision:Int = 0;
  var assemblyLocalCentersByDefinition:Null<Map<String, Array<Float>>> = null;
  var assemblyMetresPerUnit:Float = 1.0;
  final assemblyOccurrenceIds:Map<String, Bool> = new Map();
  final assemblyDependentJoints:Map<String, Bool> = new Map();
  var projectBaseline:Null<Array<SceneObjectData>> = null;
  final demoContent:Bool;
  var staleProjectEdits:Array<String> = [];
  var staleProjectRecord:Null<ProjectSceneRecord> = null;
  public function staleEdits():ReadonlyArray<String> return staleProjectEdits;
  public function discardStaleEdits():Bool {
    if (staleProjectEdits.length == 0) return false;
    var old = staleProjectEdits.copy();
    var oldRecord = staleProjectRecord;
    return document.apply(new EditOperation("Discard stale project edits", () -> {
      staleProjectEdits = [];
      staleProjectRecord = null;
    }, () -> {
      staleProjectEdits = old;
      staleProjectRecord = oldRecord;
    }));
  }
  public var onPartSaved:Null<String->Void> = null;
  public var assemblyRefreshError(default, null):Null<String> = null;
  /** Application-owned runtime cleanup invoked only after replacement data validates. */
  public var beforeReplace:Null<Void->Void> = null;

  public function new(?initialBim:BimDocument, demoContent:Bool = true) {
    this.demoContent = demoContent;
    document = createDocument();
    edits = new ProjectEditCoordinator(document);
    ObjectKindRegistry.contribute(standardWorkbenches.collectObjectKindProviders());
    scene = new EditorScene(demoContent ? null : [], document);
    sensors = new SensorConfiguration(null, document);
    bim = initialBim == null ? new BimDocument() : initialBim;
    bim.cad.clearHistory();
  }

  /** Source name before applying the document's explicit label override. */
  public function generatedName(id:String):Null<String> {
    if (projectBaseline != null) for (record in projectBaseline) if (record.id == id) return record.label;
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
    var nextDocument = createDocument();
    replace(new EditorScene(demoContent ? null : [], nextDocument),
      new SensorConfiguration(null, nextDocument),
      null,
      null,
      new BimDocument(),
      nextDocument);
  }

  /** An untitled part, with its first sketch open for drawing. */
  public function newPart():Void {
    openPart(null, HxonPartProject.EMPTY_SOURCE);
    scene.part?.beginProfile("XY");
  }

  public private(set) var architecture:Null<ArchitectureSession>;

  final standardWorkbenches = BuiltinWorkbenches.standard();

  /** The open document's workbenches. A building brings its own, so opening one changes the registry. */
  public function workbenches():WorkbenchRegistry return architecture?.workbenches ?? standardWorkbenches;

  public function workbenchContext(?files:SceneFileDialogs):WorkbenchContext {
    final editing = architecture;
    if (editing != null) return editing.workbenchContext(files);
    return new WorkbenchContext(mechanical != null ? Assembly : scene.hasActiveSketchEdit() ? Sketch : Cad, scene, null,
      files);
  }

  public function newBuilding(name:String):Void {
    openBuilding(null, DesignProject.buildingTemplate(name));
    // A new building starts with the basic tools; the ribbon's All tools button shows the rest.
    final created = architecture;
    if (created != null) created.simpleMode = true;
  }

  /** The files behind a composed document: its complete base, and the variants on top. Saving writes the last one only. */
  public private(set) var variant:Null<DocumentVariant> = null;

  /** Reads a design with the files it builds on. Null for a complete document. */
  static function loadVariant(absolute:String):Null<DocumentVariant> {
    final loaded = DocumentVariant.load(absolute, path -> std.fs.Files.readText(path).mapErr(error -> {
      final reason = 'Could not read $path: ${error.describe()}';
      if (path == absolute) return reason;
      #if wasm
      // The page has no access to the files beside a picked one.
      return reason + ". Drop " + std.fs.Path.of(path).name() + " together with this variant, or open their folder";
      #else
      return reason;
      #end
    }));
    return switch loaded {
      case Ok(found): found;
      case Err(reason): throw new Exception(reason);
    };
  }

  /** Opens a design file or, for a variant, the document that its files make together. */
  var linkedLayers:Map<String, DocumentVariant> = [];

  function openLayers(absolute:String, source:String, layers:Null<DocumentVariant>,
      ?parts:Map<String, String>, ?isPart:Bool):Void {
    try {
      if (isPart ?? absolute.endsWith(".part.hxon")) openPart(absolute, source);
      else openDesign(absolute, source, parts);
    } catch (failure:Exception) {
      if (layers == null) throw failure;
      throw new Exception(layers.explain(failure.message));
    }
    variant = layers;
    savedSource = layers == null ? source : null;
  }

  /** The text of the design file when it was last read or written here. A variant keeps the text of each layer instead. */
  var savedSource:Null<String>;

  /**
   * A file behind the design that no longer holds the text last read or written here, or null. Compares whole files,
   * since composing a variant can hide edits such as comments. The paths in `skipped` may differ.
   */
  function changedOnDisk(skipped:Array<String>):Null<String> {
    final layers = variant, file = path;
    final files:Array<{path:String, text:Null<String>}> = layers != null
      ? [for (layer in layers.layers) {path: layer.path, text: layer.document.source}]
      : file == null ? [] : [{path: file, text: savedSource}];
    return files.find(saved -> !skipped.contains(saved.path) && switch std.fs.Files.readText(saved.path) {
      case Ok(text): text != saved.text;
      case Err(_): true;
    })?.path;
  }

  /** Resolve existing aliases and, for a deleted file, aliases of its parent directory. */
  static function designLocation(file:String):String {
    final target = std.fs.Path.of(file);
    return switch std.fs.Files.canonical(target) {
      case Ok(resolved): resolved.toString();
      case Err(_):
        final folder = target.parent();
        if (folder == null) return target.toString();
        switch std.fs.Files.canonical(folder) {
          case Ok(parent): parent.join(target.name()).toString();
          case Err(_): target.toString();
        }
    };
  }

  /** Refuses a save that would replace, or build on, text this document has not read. */
  function checkSavedFiles(absolute:String):Void {
    final current = path;
    // Save As leaves the current file alone, but a variant still depends on the files below it.
    final skipped:Array<String> = [];
    if (current != null && current != absolute) {
      final destination = designLocation(absolute);
      if (destination != designLocation(current)) skipped.push(current);
      final layers = variant;
      if (layers != null) for (layer in layers.layers)
        if (layer.path != current && designLocation(layer.path) == destination)
        throw new Exception("Choose a different file. This variant depends on " + layer.path);
    }
    final changed = changedOnDisk(skipped);
    if (changed == null) return;
    throw new Exception('${std.fs.Path.of(changed).name()} was changed or deleted on disk. '
      + (changed != current ? "This variant builds on it. Reopen the variant before saving."
      : mechanical != null ? "Reopen the project before saving."
      : "Use Save As to keep this version, or reopen the file to load the changes."));
  }

  /** Why the active variant file cannot hold this text of the document, or null when it can. */
  public function variantProblem(source:String):Null<String> return switch variant?.revise(source) {
    case Err(reason): reason;
    default: null;
  };

  /** Writes a design. An edited variant goes back into its own file, and the files it builds on stay as they are. */
  function writeDesign(absolute:String, source:String):Void {
    final layers = variant;
    if (layers == null) {
      checkSavedFiles(absolute);
      AtomicWrite.text(absolute, source);
      savedSource = source;
      return;
    }
    final next = switch layers.at(absolute).andThen(copy -> copy.revise(source)) {
      case Ok(revised): revised;
      case Err(reason): throw new Exception(reason);
    };
    checkSavedFiles(absolute);
    AtomicWrite.text(absolute, next.active.document.source);
    variant = next;
  }

  function openBuilding(absolute:Null<String>, source:String):Void {
    final editing = new ArchitectureSession(this, source);
    final owner = createDocument();
    var next:Null<EditorScene> = null;
    var sensors:SensorConfiguration;
    try {
      final data = editing.geometry.prepare(editing.live, editing.live.building,
        services: editing.shownServices());
      next = new EditorScene(data.records, owner, null, data.meshes);
      sensors = new SensorConfiguration(null, owner);
    } catch (error:Exception) {
      if (next != null) next.dispose();
      editing.live.close();
      throw error;
    }
    replace(next, sensors, absolute, null, editing.live.model, owner);
    architecture = editing;
  }

  public var mechanical(default, null):Null<RecipeProject>;
  /** The unapplied pattern edit of this document, previewed in the viewport. */
  public var patternDraft:Null<PatternDraft>;
  public var placementError:Null<String>;
  /** Reset optimistic inspector controls even when the same error repeats. */
  public var mateRejectionRevision(default, null):Int = 0;

  public function rejectMateEdit(id:String, reason:String):Void rejectEdit('Mate #$id · $reason');

  public function rejectEdit(message:String):Void {
    placementError = message;
    mateRejectionRevision++;
  }

  /** Advisory result of the last interference check. It is never saved and is not part of history. */
  var interference:Null<{revision:app.RecipeProject.RecipeProjection, report:InterferenceReport}>;
  /** Changes whenever the result or its highlighted pair does. */
  public var interferenceRevision(default, null):Int = 0;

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
    for (link in project.links) if (project.location(link) == path) return link.id;
    return null;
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
    return project.apply(base, base.placeScrew(plate, connector, size, length));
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
    return project.apply(base, base.placeBoltStack(plate, connector));
  }

  function openDesign(absolute:Null<String>, source:String, ?parts:Map<String, String>):Void {
    final parsed = switch std.document.Document.parse(source) {
      case Ok(document): document;
      case Err(problem): throw new Exception('Could not read the design: ${problem.describe(source)}');
    };
    if (parsed.roots.length != 1) throw new Exception("Expected one HXON document root");
    final root = parsed.roots[0];
    if (root.kind == "Building") {
      openBuilding(absolute, source);
      return;
    }
    if (root.kind != "assembly" && root.kind != "components")
      throw new Exception("Unsupported design document " + root.kind);
    openMechanical(absolute, parsed, parts);
  }

  function openMechanical(absolute:Null<String>, parsed:std.document.Document, parts:Null<Map<String, String>>,
      background:Bool = false):Void {
    // Open, reopen and refresh all decide the contract here, before any generator can run.
    switch materia.hxon.AssemblyContract.resolve(parsed) {
      case Ok(Recipe):
      case Ok(Structural): throw new Exception(structuralCapability(parsed));
      case Err(reason): throw new Exception(reason);
    }
    final recipe = switch machinekit.authoring.RecipeDocument.loadRegistered(parsed, parts) {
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
      final empty = new BimDocument();
      handedOff = true;
      replace(next, nextSensors, absolute, null, empty, project.document, background);
      mechanical = project;
    } catch (error:Exception) {
      if (!handedOff) {
        if (next != null) next.dispose();
        if (nextSensors != null) nextSensors.dispose();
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

  function openPart(absolute:Null<String>, source:String):Void {
    final owner = createDocument();
    final part = HxonPartProject.open(source, owner);
    try replace(part.scene, new SensorConfiguration(null, owner, true), absolute, null, new BimDocument(), owner)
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
    openLayers(absolute, item.document.source, item.variant, item.parts, item.link.kind == Part);
    linkedLayers = item.partLayers;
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
    final uses = usesFile(variant, saved) || project.links.exists(link -> source.referencesPart(link.id)
      && (project.location(link) == saved || usesFile(linkedLayers.get(link.id), saved)));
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
      if (patternDraft?.live(this) == true)
        throw new Exception("A pattern edit is open. Apply or cancel it, then save to refresh.");
      final item = project.read(link.id).item;
      if (changedOnDisk(pendingRefresh) != null)
        throw new Exception("The assembly changed on disk. Reopen it to load the changes.");
      openMechanical(path, item.document, item.parts, background);
      variant = item.variant;
      savedSource = item.variant == null ? item.document.source : null;
      linkedLayers = item.partLayers;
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

  public function tryOpenDesign(file:String):Bool {
    if (!file.endsWith(".hxon")) return false;
    if (file.endsWith(".project.hxon")) {
      final selection = DesignProject.inspect(file);
      if (selection == null) return false;
      openLinked(selection);
    } else open(file);
    return true;
  }

  public function open(file:String):Void {
    var absolute = checkedPath(file);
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
      // The copy is a complete document, so that it can be saved anywhere.
      variant = null;
      savedSource = null;
      return;
    }
    var absolute = checkedPath(file);
    if (openArtifact(absolute)) return;
    var text = switch std.fs.Files.readText(absolute) {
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
  public function liveState():String {
    final editing = architecture;
    final part = scene.part;
    final assembly = mechanical;
    final source = editing != null ? editing.accepted : part != null ? part.current.source
      : assembly != null ? assembly.current.source.document.source : null;
    if (source != null) return Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("path", path == null ? JsonValue.Null : JsonValue.Text(path)),
      new JsonField("design", JsonValue.Text(part == null ? "design" : "part")),
      new JsonField("content", JsonValue.Text(source)),
      new JsonField("draft", editing == null ? JsonValue.Null : JsonValue.Text(editing.draft)),
      new JsonField("layers", JsonValue.List([for (layer in variant?.layers ?? [])
        JsonValue.List([JsonValue.Text(layer.path), JsonValue.Text(layer.document.source)])])),
      new JsonField("saved", savedSource == null ? JsonValue.Null : JsonValue.Text(savedSource)),
      new JsonField("dirty", JsonValue.Bool(document.isDirty))
    ])));
    var destination = path
      != null ? path : projectReference != null
      ? projectReference + ".materia" : std.fs.Files.workingDirectory().toString() + "/untitled.materia";
    var project = projectReference == null ? null : projectSaveData(destination);
    return Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("path", path == null ? JsonValue.Null : JsonValue.Text(path)),
      new JsonField("destination", JsonValue.Text(destination)),
      new JsonField("content", JsonValue.Text(SceneCodec.encode(scene,
        sensors,
        scriptOwnership == null ? null : scriptOwnership.record(),
        bim,
        project == null ? null : project.record,
        project == null ? null : project.authored,
        customMaterials,
        recipeDocument == null ? null : DocumentCodec.encode(recipeDocument),
        robotMotions))),
      new JsonField("dirty", JsonValue.Bool(isDirty()))
    ])));
  }

  public function restoreLiveState(value:String):Void {
    var state = JsonText.parse(value, "the live document state").asObject();
    if (state == null) throw "Live document state must be a JSON object";
    var destination = state.string("destination");
    var content = state.string("content");
    if (content == null) throw "Live document state is incomplete";
    final oldPath = state.string("path");
    switch state.string("design") {
      case "part": openPart(oldPath, content);
      case "design":
        openDesign(oldPath, content);
        final draft = state.string("draft");
        if (draft != null && draft != content) architecture?.input(draft);
      case null:
        if (destination == null) throw "Live document state has no destination";
        openContent(destination, content);
        path = oldPath;
      default: throw "Unknown live document type";
    }
    variant = liveLayers(state);
    savedSource = state.string("saved");
    if (state.bool("dirty") == true) document.markExternallyDirty();
  }

  /** The variant files as they were when the document was last opened or saved, not as they are on disk now. */
  static function liveLayers(state:JsonObject):Null<DocumentVariant> {
    final texts:Map<String, String> = [];
    var active:Null<String> = null;
    for (entry in state.field("layers")?.asList() ?? []) {
      final path = entry.at(0)?.asText(), text = entry.at(1)?.asText();
      if (path == null || text == null) throw "Live document layers are incomplete";
      texts.set(path, text);
      active = path;
    }
    if (active == null) return null;
    return switch DocumentVariant.load(active, path -> {
      final text = texts.get(path);
      return text == null ? Err('Missing live document layer $path') : Ok(text);
    }) {
      case Ok(found): found;
      case Err(reason): throw new Exception(reason);
    };
  }

  @:allow(app.SceneDocumentController)
  function openContent(absolute:String, text:String, ?snapshot:ProjectManifestSnapshot):Void {
    var root = SceneCodec.parse(text);
    var motionsField = root.field("robotMotions");
    var loadedMotions = RobotMotionTrack.decode(motionsField == null || motionsField.match(std.json.JsonValue.Null)
      ? null : DocumentCodec.fromJson(motionsField));
    var loadedMaterials = SceneCodec.decodeCustomMaterialsRoot(root);
    var project = SceneCodec.decodeProjectRoot(root);
    if (project != null) {
      openProjectDocument(absolute, root, project, loadedMaterials, snapshot);
      customMaterials = loadedMaterials;
      robotMotions = loadedMotions;
      return;
    }
    var script = SceneCodec.decodeScriptRoot(root);
    if (script != null) {
      var nextBim = SceneCodec.decodeBimRoot(root);
      var nextDocument = createDocument();
      var ownership:Null<ScriptOwnership> = null;
      var materialized:ScriptMaterialization;
      try {
        ownership = new ScriptOwnership(script.reference, script, nextDocument);
        materialized = ownership.materialize();
      } catch (error:Exception) {
        if (ownership != null) ownership.dispose();
        nextBim.close();
        throw error;
      }
      replace(materialized.scene, materialized.sensors, absolute, ownership, nextBim, nextDocument);
      customMaterials = loadedMaterials;
      robotMotions = loadedMotions;
      return;
    }
    var data = SceneCodec.decodeRoot(root);
    var nextDocument = createDocument();
    var next = new EditorScene(data, nextDocument);
    var nextSensors:SensorConfiguration;
    var createdSensors:Null<SensorConfiguration> = null;
    var nextBim:BimDocument;
    try {
      nextSensors = new SensorConfiguration(SceneCodec.decodeSensorsRoot(root), nextDocument);
      createdSensors = nextSensors;
      nextBim = SceneCodec.decodeBimRoot(root);
    } catch (error:Exception) {
      next.dispose();
      if (createdSensors != null) createdSensors.dispose();
      throw error;
    }
    replace(next, nextSensors, absolute, null, nextBim, nextDocument);
    customMaterials = loadedMaterials;
    robotMotions = loadedMotions;
  }

  public function openScript(reference:String):ScriptMaterialization {
    var nextDocument = createDocument();
    var ownership = new ScriptOwnership(reference, null, nextDocument), materialized:ScriptMaterialization;
    try materialized = ownership.materialize() catch (error:Exception) {
      ownership.dispose();
      throw error;
    }
    replace(materialized.scene, materialized.sensors, null, ownership, new BimDocument(), nextDocument);
    return materialized;
  }

  /** Open everything a project's generator made, retaining its source manifest. */
  public function openGeneratedProject(generated:GeneratedAssemblyScene, manifestPath:Null<String>):Void {
    openGeneratedScene(generated.objects,
      manifestPath,
      generated.geometryBySnapshot,
      generated.assemblyDefinition,
      generated.assemblyState,
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      generated.physical,
      generated.recipeDocument,
      generated.robotMotions,
      generated.faceDescriptorsByDefinition,
      generated.cncJob,
      generated.mobileBase,
      generated.missions,
      generated.robotTools,
      generated.robotSensors,
      generated.machineMotion,
      generated.assemblyModel,
      generated.controllers,
      generated.signals,
      generated.sheets,
      generated.printJob,
      generated.wireJob);
    projectVariant = generated.projectVariant;
    presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(generated);
    navigation = generated.navigation;
    generatedPresentation = generated.presentation;
    var presentationDefinition = generated.assemblyDefinition;
    presentation = presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      generatedPresentation,
      authoredPresentation);
  }

  /** Remember each part's recorded steps with the frame of its static geometry, so it can be rolled back later. */
  function registerGeneratedMetadata(generated:GeneratedAssemblyScene):Void {
    scene.partNumbers = generated.partNumbers == null ? new Map() : generated.partNumbers;
    scene.histories.clear();
    var histories = generated.histories, definition = generated.assemblyDefinition;
    if (histories == null || definition == null) return;
    var flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    // A history is recorded once per part definition (on its first occurrence); every occurrence of that definition shows it.
    var byDefinition = new Map<String, String>();
    for (history in histories) for (occurrence in flat.occurrences) if (occurrence.id == history.occurrence)
      byDefinition.set(occurrence.definition, history.document);
    for (occurrence in flat.occurrences) {
      var document = byDefinition.get(occurrence.definition);
      if (document == null) continue;
      var centre = generated.localCentersByDefinition.get(occurrence.definition);
      if (centre != null) scene.histories.register("project:" + occurrence.id, document, centre,
        generated.metresPerUnit);
    }
  }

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
      ?wire:WireCutJob):Void {
    if (data == null || data.length == 0) throw "Generated project preview contains no scene objects";
    // A generated project with no manifest on disk (a preview, a test's artifact) has no reference to save or reload.
    var reference = manifestPath == null
      || !std.fs.Files.metadata(manifestPath).isOk() ? null : FileAccess.canonical(manifestPath).toString();
    var nextDocument = createDocument();
    var next = new EditorScene(data, nextDocument, null, geometryBySnapshot);
    if (reference != null) next.configureComponentFinishes(data);
    var nextSensors:SensorConfiguration;
    var nextBim:BimDocument;
    var createdSensors:Null<SensorConfiguration> = null;
    var createdBim:Null<BimDocument> = null;
    try {
      nextSensors = new SensorConfiguration(null, nextDocument, assemblyDefinition != null);
      createdSensors = nextSensors;
      nextBim = new BimDocument();
      createdBim = nextBim;
    } catch (error:Exception) {
      next.dispose();
      if (createdSensors != null) createdSensors.dispose();
      if (createdBim != null) createdBim.close();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = assemblyDefinition == null ? null : model != null
        && model.definition == assemblyDefinition ? AssemblyState.fromModel(model,
        assemblyState) : new AssemblyState(assemblyDefinition,
        assemblyState);
      configureAssembly(next, assemblyDefinition);
    } catch (error:Exception) {
      next.dispose();
      if (nextSensors != null) nextSensors.dispose();
      if (nextBim != null) nextBim.close();
      throw error;
    }
    var nextRecipe = decodeRecipe(recipeText);
    replace(next, nextSensors, null, null, nextBim, nextDocument);
    recipeDocument = nextRecipe;
    installAssemblyRuntime(assemblyDefinition, runtime, localCentersByDefinition, metresPerUnit, null, faceDescriptors);
    projectPhysical = physical;
    robotMotions = motions == null ? [] : motions.copy();
    cncJob = cnc;
    mobileBase = mobile;
    missions = work == null ? null : work.copy();
    robotTools = tools == null ? [] : tools.copy();
    robotSensors = sensors == null ? [] : sensors.copy();
    machineMotion = machine;
    hobbingScenario = machine == null || machine.hobbing == null ? null : machine.hobbing.scenario;
    controllers = cellControllers == null ? [] : cellControllers.copy();
    signals = cellSignals == null ? [] : cellSignals.copy();
    sheets = sheetStocks == null ? [] : sheetStocks.copy();
    printJob = print;
    wireJob = wire;
    if (reference != null) {
      projectReference = reference;
      projectBaseline = data;
    }
  }

  public static function projectFile(absolute:String, reference:String):String {
    if (std.fs.Path.of(reference).isAbsolute()) return reference;
    final parent = std.fs.Path.of(absolute).parent();
    return parent == null ? reference : parent.join(reference).toString();
  }

  function openProjectDocument(absolute:String,
      root:std.json.JsonObject, project:ProjectSceneRecord, materials:Array<MaterialDef>,
      ?snapshot:ProjectManifestSnapshot):Void {
    final reference = FileAccess.canonical(projectFile(absolute, project.reference)).toString();
    if (ProjectSourceLoader.isPrebuilt(project.reference) != ProjectSourceLoader.isPrebuilt(reference))
      throw new Exception("Resolved project type differs from the scene reference");
    if (snapshot != null) snapshot.verify(reference);
    var savedRecipe = root.string("recipeDocument");
    var diagnostics:Array<String> = [];
    var projectRequirement = ProjectSourceLoader.executionRequirement(reference, project.variantId, snapshot);
    var generated = ProjectSourceLoader.load(reference,
      projectRequirement.reconcilesSavedRecipe ? savedRecipe : null,
      null,
      project.variantId, snapshot);
    if (savedRecipe != null && generated.assemblyDefinition != null
      && generated.assemblyDefinition.id == "rectangular-extrusion-frame") {
      var frameRecipe = decodeRecipe(savedRecipe);
      if (frameRecipe != null) {
        try {
          var settings = machinekit.extrusion.ExtrusionFrameSettings.read(frameRecipe);
          if (settings != null)
            generated = new ProjectArtifactLoader().load(materia.project.SceneArtifact.encode(settings.artifact()));
          MachineKitRecipes.forget(frameRecipe);
          frameRecipe.close();
        } catch (failure:Exception) {
          MachineKitRecipes.forget(frameRecipe);
          frameRecipe.close();
          throw failure;
        }
      }
    }
    if (projectRequirement.reconcilesSavedRecipe) {
      if (generated.recipeDiagnostics
        != null) for (diagnostic in generated.recipeDiagnostics) diagnostics.push(diagnostic);
    } else if (!ProjectSourceLoader.isPrebuilt(reference) && savedRecipe != null && generated.recipeDocument != null) {
      var reconciled = reconcileRecipe(generated.recipeDocument, savedRecipe, diagnostics);
      if (reconciled.changed) generated = ProjectSourceLoader.load(reference,
        reconciled.text,
        null,
        project.variantId, snapshot);
      else generated.recipeDocument = reconciled.text;
    }
    // The saved state belongs to the definition with the mates overlay laid over it (a mate may have become a joint).
    var generatedDefinition = generated.assemblyDefinition;
    var overlaid = overlayDefinition(generatedDefinition,
      ProjectAssemblyMates.decode(project.assemblyMates),
      generated.faceDescriptorsByDefinition);
    generated.assemblyDefinition = overlaid.definition;
    // Null means no saved choice (derive from the definition); an empty list is an explicit choice of none.
    var dependentJoints = project.assemblyDependentJoints == null ? null : project.assemblyDependentJoints.copy();
    if (dependentJoints != null) validateAssemblyDependentJoints(generated.assemblyDefinition, dependentJoints);
    var savedPresentation = project.presentation == null ? null : PresentationEdits.decode(project.presentation);
    if (savedPresentation != null
      && generated.assemblyDefinition == null) throw "Authored presentation has no assembly";
    if (generated.assemblyDefinition != null) PresentationEdits.merge(generated.assemblyDefinition,
      generated.presentation,
      savedPresentation);
    var stateRecord = generated.assemblyState;
    if (project.assemblyState != null) {
      if (generated.assemblyDefinition == null) throw "Generated project state has no kinematic assembly definition";
      stateRecord = AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition, project.assemblyState);
    }
    if (stateRecord != null
      && generated.assemblyDefinition != null) generated = MateriaProjectRunner.evaluateAssemblyState(generated,
      stateRecord);
    var baseline = generated.objects;
    var data = materializeProject(baseline, project, SceneCodec.decodeRoot(root), diagnostics, materials);
    var nextDocument = createDocument();
    var next:EditorScene, nextSensors:SensorConfiguration, nextBim:BimDocument;
    var createdScene:Null<EditorScene> = null;
    var createdSensors:Null<SensorConfiguration> = null;
    var createdBim:Null<BimDocument> = null;
    try {
      next = new EditorScene(data, nextDocument, null, generated.geometryBySnapshot);
      createdScene = next;
      next.configureComponentFinishes(baseline);
      nextSensors = new SensorConfiguration(SceneCodec.decodeSensorsRoot(root),
        nextDocument,
        generated.assemblyDefinition != null);
      createdSensors = nextSensors;
      nextBim = SceneCodec.decodeBimRoot(root);
      createdBim = nextBim;
    } catch (error:Exception) {
      if (createdScene != null) createdScene.dispose();
      if (createdSensors != null) createdSensors.dispose();
      if (createdBim != null) createdBim.close();
      throw error;
    }
    var runtime:Null<AssemblyState> = null;
    try {
      runtime = generated.assemblyDefinition == null ? null : new AssemblyState(generated.assemblyDefinition,
        stateRecord);
      configureAssembly(next, generated.assemblyDefinition);
    } catch (error:Exception) {
      if (next != null) next.dispose();
      if (nextSensors != null) nextSensors.dispose();
      if (nextBim != null) nextBim.close();
      throw error;
    }
    var nextRecipe = decodeRecipe(generated.recipeDocument);
    replace(next, nextSensors, absolute, null, nextBim, nextDocument);
    recipeDocument = nextRecipe;
    projectReference = reference;
    projectBaseline = baseline;
    projectVariant = generated.projectVariant;
    authoredPresentation = savedPresentation;
    presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(generated);
    navigation = generated.navigation;
    generatedPresentation = generated.presentation;
    var presentationDefinition = generated.assemblyDefinition;
    presentation = presentationDefinition == null ? null : PresentationEdits.merge(presentationDefinition,
      generatedPresentation,
      authoredPresentation);
    staleProjectEdits = diagnostics;
    staleProjectRecord = diagnostics.length == 0 ? null : project;
    installAssemblyRuntime(generated.assemblyDefinition,
      runtime,
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      dependentJoints,
      generated.faceDescriptorsByDefinition,
      overlaid.overlay,
      generatedDefinition,
      overlaid.problem);
    projectPhysical = generated.physical;
    robotMotions = generated.robotMotions == null ? [] : generated.robotMotions.copy();
    cncJob = generated.cncJob;
    mobileBase = generated.mobileBase;
    missions = generated.missions;
    robotTools = generated.robotTools == null ? [] : generated.robotTools.copy();
    robotSensors = generated.robotSensors == null ? [] : generated.robotSensors.copy();
    machineMotion = generated.machineMotion;
    hobbingScenario = machineMotion == null || machineMotion.hobbing == null ? null : machineMotion.hobbing.scenario;
    controllers = generated.controllers == null ? [] : generated.controllers.copy();
    signals = generated.signals == null ? [] : generated.signals.copy();
    sheets = generated.sheets == null ? [] : generated.sheets.copy();
    printJob = generated.printJob;
    wireJob = generated.wireJob;
  }

  /** The source CAD frame, before generated preview centring, in millimetres. */
  public function extrusionTarget(sceneId:String):Null<app.editor.ExtrusionPlacement.ExtrusionTarget> {
    var recipe = recipeDocument, state = assemblyRuntime;
    if (recipe == null || state == null || !sceneId.startsWith("project:")) return null;
    var occurrence = sceneId.substr(8);
    for (element in recipe.allElements()) {
      var identity = element.property("machinekit.occurrence");
      if (!(element is InstanceElement) || identity == null || identity.value != occurrence) continue;
      var part = MachineKitRecipes.component(element);
      if (!(part is machinekit.extrusion.ExtrusionMember)) return null;
      var pose = state.worldPose(occurrence), factor = assemblyMetresPerUnit * 1000;
      return {
        member: part,
        pose: new AssemblyFrame(pose.x * factor, pose.y * factor, pose.z * factor, pose.qx, pose.qy, pose.qz, pose.qw)
      };
    }
    return null;
  }

  function configureAssembly(target:EditorScene, definition:Null<AssemblyDefinition>):Void {
    target.extrusionTargetProvider = extrusionTarget;
    if (definition == null) return;
    var ids:Array<String> = [];
    for (occurrence in definition.occurrences) ids.push(occurrence.id);
    target.configureAssemblyOccurrences(ids,
      id -> assemblyPropertiesForOccurrence(id),
      (id, point) -> beginAssemblyDrag(id, point));
  }

  function installAssemblyRuntime(definition:Null<AssemblyDefinition>,
      state:Null<AssemblyState>,
      centers:Null<Map<String, Array<Float>>>,
      metresPerUnit:Float,
      ?dependentJointIds:Array<String>,
      ?faceDescriptors:Map<String, String>,
      ?mates:ProjectAssemblyMates,
      ?generated:AssemblyDefinition,
      ?mateProblem:String):Void {
    assemblyOccurrenceIds.clear();
    assemblyFaceDescriptors = faceDescriptors == null ? new Map() : faceDescriptors;
    assemblyMates = mates == null ? ProjectAssemblyMates.empty() : mates;
    generatedAssemblyDefinition = generated == null ? definition : generated;
    assemblyMateResult = null;
    assemblyMateProblem = mateProblem;
    assemblyRevision++;
    assemblyDependentJoints.clear();
    projectAssemblyDefinition = definition;
    assemblyRuntime = state;
    assemblyRuntimeDefinition = definition;
    assemblyLocalCentersByDefinition = centers;
    assemblyMetresPerUnit = metresPerUnit;
    if (definition == null || state == null) {
      projectAssemblyState = null;
      initialAssemblyState = null;
      return;
    }
    // Without a saved choice, the joints the definition's driven inputs leave dependent; a saved list overrides.
    var dependencies = dependentJointIds == null ? state.dependentJoints() : dependentJointIds;
    validateAssemblyDependentJoints(definition, dependencies);
    for (id in dependencies) assemblyDependentJoints.set(id, true);
    for (occurrence in definition.occurrences) assemblyOccurrenceIds.set("project:" + occurrence.id, true);
    projectAssemblyState = state.record();
    initialAssemblyState = state.record();
    if (assemblyMates.mates.length > 0 && assemblyMateProblem == null) layMates(state);
    scene.refreshExtrusionMates();
  }

  /**
   * The generated definition with `overlay` laid over it, its face connectors framed again from the rebuilt
   * project's descriptors. When the overlay no longer fits (a face lost, a component gone), `problem` says why and
   * the definition is the generated one (or the overlay with its last frames).
   */
  static function overlayDefinition(generated:Null<AssemblyDefinition>,
      overlay:ProjectAssemblyMates,
      descriptors:Null<Map<String, String>>):{
        definition:Null<AssemblyDefinition>,
        overlay:ProjectAssemblyMates,
        problem:Null<String>
      } {
    if (generated == null || overlay.isEmpty()) return {definition: generated, overlay: overlay, problem: null};
    var framed = overlay, problem:Null<String> = null;
    try framed = overlay.reframe(generated,
      descriptors == null ? new Map() : descriptors) catch (error:Exception) problem = describeMateError(error);
    try return {definition: framed.effective(generated),
      overlay: framed, problem: problem} catch (error:Exception) return {
        definition: generated,
        overlay: framed,
        problem: describeMateError(error)
      };
  }

  static function describeMateError(error:Exception):String return (error is GeometricConnectorError)
    ? error.toString() : '$error';

  /** Places the parts by the mates after a (re)build (not an edit: it follows the source). */
  function layMates(state:AssemblyState):Void {
    var generated = generatedAssemblyDefinition;
    if (generated == null) return;
    try {
      var solved = assemblyMates.solve(generated, state.record());
      assemblyMateResult = solved.result;
      if (solved.result.converged) applyAssemblyStateRecord(solved.state);
    } catch (error:Exception) {
      assemblyMateProblem = describeMateError(error);
    }
  }

  /**
   * The joint the mates of part `sceneId` amount to (see `AssemblyMateJoints.infer`), or null when the project has
   * no assembly or the part is not a root occurrence. Cached until the assembly next changes.
   */
  public function assemblyMateJoint(sceneId:String):Null<AssemblyMateJoint> {
    var definition = projectAssemblyDefinition, state = assemblyRuntime;
    if (definition == null || state == null || assemblyMates.mates.length == 0) return null;
    var key = sceneId + "@" + assemblyRevision;
    var cached = mateJointCache;
    if (cached != null && cached.key == key) return cached.joint;
    var occurrence:Null<AssemblyComponentOccurrence> = try mateOccurrence(definition, sceneId) catch (_:Exception) null;
    var joint:Null<AssemblyMateJoint> = occurrence == null ? null : try AssemblyMateJoints.infer(definition,
      state.record(), occurrence.id) catch (_:Exception) null;
    mateJointCache = joint == null ? null : {key: key, joint: joint};
    return joint;
  }

  /**
   * Replaces the mates of part `sceneId` by the joint they amount to (a turn makes a revolute joint, a slide a
   * prismatic one), as one undoable edit; returns the joint's id. The part keeps its place (the joint starts at 0)
   * and from then on moves, drags and simulates on the joint.
   */
  public function convertMatesToJoint(sceneId:String):String {
    var definition = requireMateDefinition(), state = assemblyRuntime, generated = generatedAssemblyDefinition;
    if (state == null || generated == null) throw "This project has no editable assembly state";
    var occurrence = mateOccurrence(definition, sceneId);
    var before = state.record();
    var inferred = AssemblyMateJoints.infer(definition, before, occurrence.id);
    if (inferred.type == null) throw 'The mates of "${occurrence.id}" make no joint: ${inferred.reason}';
    var jointId = freshJointId(definition, "joint-" + occurrence.id);
    var conversion = AssemblyMateJoints.convert(definition, before, inferred, jointId);
    var after = assemblyMates.withJoint(conversion), afterDefinition = after.effective(generated);
    var coordinates = [for (coordinate in before.jointCoordinates) {
      joint: coordinate.joint, value: coordinate.value
    }];
    coordinates.push({joint: jointId, value: 0.0});
    var afterState:AssemblyStateRecord = {
      schemaVersion: before.schemaVersion,
      definition: before.definition,
      jointCoordinates: coordinates,
      rootPoses: [for (root in before.rootPoses) if (root.occurrence != occurrence.id) root]
    };
    AssemblyDefinitionCodec.validateState(afterDefinition, afterState);
    var overlayBefore = assemblyMates, definitionBefore = definition, initialBefore = initialAssemblyState;
    var authoredBefore = initialBefore == null ? before : initialBefore;
    var initialCoordinates = [for (coordinate in authoredBefore.jointCoordinates) {
      joint: coordinate.joint, value: coordinate.value
    }];
    initialCoordinates.push({joint: jointId, value: 0.0});
    var initialAfter:AssemblyStateRecord = {
      schemaVersion: before.schemaVersion,
      definition: before.definition,
      jointCoordinates: initialCoordinates,
      rootPoses: [for (root in authoredBefore.rootPoses) if (root.occurrence != occurrence.id) root]
    };
    document.apply(new EditOperation("Make the mates of " + occurrence.id + " a joint",
      () -> setAssemblyStructure(after, afterDefinition, afterState, initialAfter),
      () -> setAssemblyStructure(overlayBefore, definitionBefore, before, initialBefore)));
    return jointId;
  }

  /** Installs an overlay whose joints changed the assembly's structure, with a state of the new definition. */
  function setAssemblyStructure(overlay:ProjectAssemblyMates,
      definition:AssemblyDefinition,
      state:AssemblyStateRecord,
      initial:Null<AssemblyStateRecord>):Void {
    initialAssemblyState = initial;
    assemblyMates = overlay;
    assemblyMateProblem = null;
    projectAssemblyDefinition = definition;
    applyAssemblyStateRecord(state);
    var generated = generatedAssemblyDefinition;
    assemblyMateResult = overlay.mates.length == 0 || generated == null ? null : overlay.solve(generated, state).result;
    scene.refreshAssemblyProperties();
    generation++;
  }

  static function freshJointId(definition:AssemblyDefinition, base:String):String {
    var taken = new Map<String, Bool>();
    for (joint in definition.joints) taken.set(joint.id, true);
    if (definition.mates != null) for (mate in definition.mates) taken.set(mate.id, true);
    if (!taken.exists(base)) return base;
    var index = 2;
    while (taken.exists(base + "-" + index)) index++;
    return base + "-" + index;
  }

  /**
   * Mates face `firstFace` of occurrence `first` (a scene id, `project:<occurrence>`) to face `secondFace` of
   * `second`, as one undoable edit; returns the mate's id. The faces become connectors of their components
   * (captured from the project's face descriptors), and the parts move to satisfy every mate. A mate that
   * cannot hold is kept, the placement unchanged, and `assemblyMateResult` says what conflicts.
   */
  public function addAssemblyFaceMate(kind:AssemblyMateKind,
      first:String,
      firstFace:Int,
      second:String,
      secondFace:Int,
      ?value:Float):String {
    var definition = requireMateDefinition();
    var firstOccurrence = mateOccurrence(definition, first), secondOccurrence = mateOccurrence(definition, second);
    function reserved(component:String):Array<String> {
      final part = definition.definitions.find(item -> item.id == component);
      return part == null ? [] : [for (connector in part.connectors) connector.name];
    }
    var firstSide = assemblyMates.faceConnector(firstOccurrence.definition,
      firstFace,
      assemblyFaceDescriptors.get(firstOccurrence.definition), reserved(firstOccurrence.definition));
    var secondSide = firstSide.overlay.faceConnector(secondOccurrence.definition,
      secondFace,
      assemblyFaceDescriptors.get(secondOccurrence.definition), reserved(secondOccurrence.definition));
    return addMateTo(secondSide.overlay,
      kind,
      firstOccurrence.id,
      firstSide.name,
      secondOccurrence.id,
      secondSide.name,
      value);
  }

  /** Mates two existing connectors (named on the components of `first` and `second`), as one undoable edit. */
  public function addAssemblyConnectorMate(kind:AssemblyMateKind,
      first:String,
      firstConnector:String,
      second:String,
      secondConnector:String,
      ?value:Float):String {
    var definition = requireMateDefinition();
    return addMateTo(assemblyMates,
      kind,
      mateOccurrence(definition, first).id,
      firstConnector,
      mateOccurrence(definition, second).id,
      secondConnector,
      value);
  }

  /** Removes mate `id` (and the face connectors only it named), as one undoable edit; the parts stay where they are. */
  public function removeAssemblyMate(id:String):Bool {
    requireMateDefinition();
    var state = assemblyRuntime, generated = generatedAssemblyDefinition;
    var before = assemblyMates, after = assemblyMates.withoutMate(id);
    var beforeResult = assemblyMateResult;
    var afterResult = after.mates.length == 0 || state == null || generated == null ? null : after.solve(generated,
      state.record()).result;
    return document.apply(new EditOperation("Remove mate " + id,
      () -> setMates(after, afterResult, null),
      () -> setMates(before, beforeResult, null)));
  }

  /** The feature face `faceIndex` of part `sceneId` offers a mate (from the project's face descriptors), or null. */
  public function assemblyFaceFeature(sceneId:String,
      faceIndex:Int):Null<cadkit.parametric.GeometricConnectors.GeometricFeatureKind> {
    var definition = projectAssemblyDefinition;
    if (definition == null) return null;
    var occurrence:Null<AssemblyComponentOccurrence> = try mateOccurrence(definition, sceneId) catch (_:Exception) null;
    if (occurrence == null) return null;
    return ProjectAssemblyMates.describedFeature(assemblyFaceDescriptors.get(occurrence.definition), faceIndex);
  }

  /** Whether faces of this project's parts can be mated (it has an assembly and described faces). */
  public function canMateFaces():Bool {
    if (projectAssemblyDefinition == null || assemblyRuntime == null) return false;
    for (_ in assemblyFaceDescriptors.keys()) return true;
    return false;
  }

  /** Whether the mates still let part `sceneId` move (see `AssemblyMateSolveResult.movable`). */
  public function assemblyPartStillFree(sceneId:String):Bool {
    var result = assemblyMateResult;
    return result != null && sceneId.startsWith("project:") && result.movable.indexOf(sceneId.substr(8)) >= 0;
  }

  /** A one-line account of the mates for the status bar, or null when there are none. */
  public function assemblyMateStatus():Null<String> {
    var problem = assemblyMateProblem;
    if (problem != null) return "Mates: " + problem;
    var result = assemblyMateResult;
    if (result == null) return null;
    var report = result.report;
    if (!result.converged) {
      var conflicting = report.conflictingOwners();
      return conflicting.length > 0 ? "Mates conflict: " + conflicting.join(", ") : "Mates: " + result.message;
    }
    var redundant = result.implied;
    var free = report.degreesOfFreedom == 0 ? "fully placed" : report.degreesOfFreedom
      + " degrees of freedom free" + (result.movable.length > 0 ? " (" + result.movable.join(", ") + ")" : "");
    return "Mates: " + free + (redundant.length
      > 0 ? "; redundant: " + redundant.join(", ") : "") + (result.degenerate ? " (singular placement)" : "");
  }

  function addMateTo(overlay:ProjectAssemblyMates,
      kind:AssemblyMateKind,
      first:String,
      firstConnector:String,
      second:String,
      secondConnector:String,
      value:Null<Float>):String {
    _ = requireMateDefinition();
    var state = assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    var mate:AssemblyMate = {
      id: overlay.freshId(kind + "-"),
      kind: kind,
      first: first,
      firstConnector: firstConnector,
      second: second,
      secondConnector: secondConnector,
      axis: new AssemblyVector(0, 0, 1)
    };
    if (value != null) mate.value = value;
    var after = overlay.withMate(mate), generated = generatedAssemblyDefinition;
    if (generated == null) throw "This project has no assembly to mate";
    var solved = after.solve(generated, state.record());
    var before = assemblyMates,
      beforeResult = assemblyMateResult,
      beforeState = state.record(),
      initialBefore = initialAssemblyState;
    var afterState = solved.result.converged ? solved.state : beforeState;
    var initialSolved = after.solve(generated, initialBefore == null ? beforeState : initialBefore);
    var initialAfter = initialSolved.result.converged ? initialSolved.state : initialBefore;
    document.apply(new EditOperation("Add " + kind + " mate", () -> {
      setMates(after, solved.result, afterState);
      initialAssemblyState = initialAfter;
    }, () -> {
      setMates(before, beforeResult, beforeState);
      initialAssemblyState = initialBefore;
    }));
    return mate.id;
  }

  function setMates(overlay:ProjectAssemblyMates,
      result:Null<AssemblyMateSolveResult>, state:Null<AssemblyStateRecord>):Void {
    assemblyMates = overlay;
    assemblyMateResult = result;
    assemblyMateProblem = null;
    var generated = generatedAssemblyDefinition, runtime = assemblyRuntime;
    if (generated != null) projectAssemblyDefinition = overlay.effective(generated);
    if (state != null) applyAssemblyStateRecord(state);
    else if (runtime != null) applyAssemblyStateRecord(runtime.record());
    scene.refreshAssemblyProperties();
  }

  function requireMateDefinition():AssemblyDefinition {
    var definition = projectAssemblyDefinition;
    if (definition == null || assemblyRuntime == null) throw "This project has no assembly to mate";
    return definition;
  }

  /** The root occurrence a scene id names; parts inside nested assemblies cannot be mated yet. */
  static function mateOccurrence(definition:AssemblyDefinition, sceneId:String):AssemblyComponentOccurrence {
    var id = sceneId.startsWith("project:") ? sceneId.substr(8) : sceneId;
    for (occurrence in definition.occurrences) if (occurrence.id == id) {
      if (occurrence.assembly != null) throw 'Mate a part inside "$id", not the sub-assembly itself';
      return occurrence;
    }
    throw 'There is no assembly part "$id" to mate';
  }

  function assemblyPropertiesForOccurrence(sceneId:String):Array<PropertyDescriptor> {
    var result:Array<PropertyDescriptor> = [];
    var wholeFrame = extrusionFrameSettings();
    var recipe = recipeDocument;
    if (wholeFrame != null) result = app.editor.ExtrusionFrameEditing.properties(this);
    else if (recipe != null && sceneId.startsWith("project:")) {
      var occurrenceId = sceneId.substr(8);
      for (element in recipe.allElements()) {
        var identity = element.property("machinekit.occurrence");
        if (!(element is InstanceElement) || identity == null || identity.value != occurrenceId) continue;
        result = result.concat(BimInspectorDescriptors.forInstanceInputs(element,
          (label, change, undo) -> applyRecipeEdit(label, change)));
        break;
      }
    }
    var definition = projectAssemblyDefinition, centers = assemblyLocalCentersByDefinition;
    if (definition == null || assemblyRuntime == null || centers == null
      || !sceneId.startsWith("project:")) return result;
    var occurrenceId = sceneId.substr(8);
    var occurrence:Null<AssemblyComponentOccurrence> = null;
    for (item in definition.occurrences) if (item.id == occurrenceId) {
      occurrence = item;
      break;
    }
    if (occurrence == null) return result;
    var hasClosure = false;
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Closure) hasClosure = true;
    for (joint in definition.joints) if (joint.role == AssemblyJointRole.Tree && (joint.parent == occurrenceId
      || joint.child == occurrenceId) && AssemblyDefinitionCodec.hasCoordinate(joint.type)) {
      if (hasClosure) result.push(assemblyDependentProperty(joint.id));
      result.push(assemblyJointProperty(joint.id,
        joint.type,
        joint.limits,
        joint.type == AssemblyJointType.Prismatic ? assemblyMetresPerUnit : 1.0));
    }
    for (mate in assemblyMates.mates) if (mate.first == occurrenceId
      || mate.second == occurrenceId) result.push(assemblyMateProperty(mate));
    return result;
  }

  /** A mate on the selected part, as a checked box: clearing it removes the mate (one undoable edit). */
  function assemblyMateProperty(mate:AssemblyMate):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Mates", recordHistory = false};
    var label = mate.kind
      + ": " + mate.first + "." + mate.firstConnector + " ↔ " + mate.second + "." + mate.secondConnector;
    var id = mate.id;
    return new PropertyDescriptor("assembly-mate:" + id, label, PropertyType.Bool, () -> {
      for (current in assemblyMates.mates) if (current.id == id) return PropertyValue.Bool(true);
      return PropertyValue.Bool(false);
    }, (_, value) -> switch (value) {
      case PropertyValue.Bool(keep):
        if (!keep) removeAssemblyMate(id);
      default:
        throw "A mate's setting must be boolean";
    }, options);
  }

  function assemblyDependentProperty(jointId:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Assembly", recordHistory = false};
    return new PropertyDescriptor("assembly-dependent:" + jointId, "Solved by closures",
      PropertyType.Bool, () -> PropertyValue.Bool(assemblyDependentJoints.exists(jointId)), (_,
      value) -> switch (value) {
        case PropertyValue.Bool(dependent):
          setAssemblyJointDependent(jointId, dependent);
        default:
          throw "Assembly dependent setting must be boolean";
      }, options);
  }

  function assemblyJointProperty(jointId:String,
      type:AssemblyJointType, limits:AssemblyJointLimits, factor:Float):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Assembly", unit = type == AssemblyJointType.Prismatic
      ? "m" : "rad", step = type == AssemblyJointType.Prismatic ? Math.max(0.0001, factor) : 0.01,
      minimum = limits.lower == null ? null : limits.lower * factor,
      maximum = limits.upper == null ? null : limits.upper * factor, readOnly = assemblyDependentJoints.exists(jointId),
      recordHistory = false, validator = (_, value) -> switch (value) {
        case PropertyValue.Float(number) if (Math.isFinite(number)):
          null;
        case PropertyValue.Int(_):
          null;
        default:
          "Joint coordinate must be finite";
      }
    };
    return new PropertyDescriptor("assembly-joint:" + jointId, jointId, PropertyType.Float, () -> {
      var state = assemblyRuntime;
      if (state == null) throw "Assembly state is no longer available";
      return PropertyValue.Float(state.joint(jointId) * factor);
    }, (_, value) -> {
      var number:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Joint coordinate must be numeric";
      };
      setAssemblyJointCoordinate(jointId, number / factor);
    }, options);
  }

  /** Change a tree-joint coordinate as one undoable editor operation. */
  public function setAssemblyJointCoordinate(jointId:String, value:Float):Bool {
    var state = assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    if (assemblyDependentJoints.exists(jointId))
      throw 'Joint "$jointId" is solved from assembly closures and cannot be driven directly';
    if (!Math.isFinite(value)) throw "Joint coordinate must be finite";
    var before = state.record();
    var after = evaluateAssemblyJointCoordinate(before, jointId, value);
    if (sameAssemblyState(before, after)) return false;
    return document.apply(new EditOperation("Set joint " + jointId,
      () -> applyAssemblyStateRecord(after),
      () -> applyAssemblyStateRecord(before),
      null,
      null,
      null,
      256,
      false));
  }

  /** Persist the displayed pose only through this explicit, undoable design edit. */
  public function saveCurrentPoseAsInitial():Bool {
    var runtime = assemblyRuntime;
    if (runtime == null) throw "This project has no assembly pose";
    var before = initialAssemblyState, after = runtime.record();
    if (before != null && sameAssemblyState(before, after)) return false;
    return document.apply(new EditOperation("Save current pose as initial",
      () -> initialAssemblyState = after,
      () -> initialAssemblyState = before));
  }

  public function initialJointCoordinate(id:String, fallback:Float):Float {
    var state = initialAssemblyState;
    if (state != null) for (joint in state.jointCoordinates) if (joint.joint == id) return joint.value;
    return fallback;
  }

  public function beginAssemblyJointEdit(jointId:String):ProjectJointEdit {
    var state = assemblyRuntime;
    if (state == null) throw "This project has no editable assembly state";
    if (assemblyDependentJoints.exists(jointId)) throw "This joint is solved by closures";
    var before = state.record();
    // Validate the coordinate and reject coupling targets before starting the gesture.
    evaluateAssemblyJointCoordinate(before, jointId, state.joint(jointId));
    return new ProjectJointEdit(this, jointId, before);
  }

  @:allow(app.ProjectJointEdit) function previewJointEdit(before:AssemblyStateRecord,
      jointId:String, value:Float):Void applyAssemblyStateRecord(evaluateAssemblyJointCoordinate(before,
    jointId,
    value));

  /**
   * Moves joints as a live device asks (a pendant's wheel): each jog adds its distance, in the joint's display units, to the joint's
   * position, held within its limits. Like dragging a joint it changes the shown pose only; nothing is recorded in the history.
   */
  public function applyLiveJogs(jogs:Array<materia.project.LiveDisplay.LiveJog>):Void {
    var runtime = assemblyRuntime, definition = projectAssemblyDefinition;
    if (runtime == null || definition == null) return;
    for (jog in jogs) {
      var found:Null<materia.assembly.AssemblyDefinition.KinematicJoint> = null;
      for (joint in definition.joints) if (joint.id == jog.joint) found = joint;
      if (found == null || found.role != Tree || assemblyDependentJoints.exists(jog.joint)) continue;
      var factor = found.type == Prismatic ? assemblyUnitMetres() * 1000 : 180 / Math.PI;
      var next = runtime.joint(jog.joint) + jog.delta / factor;
      if (found.limits.lower != null) next = Math.max(next, found.limits.lower);
      if (found.limits.upper != null) next = Math.min(next, found.limits.upper);
      previewJointEdit(runtime.record(), jog.joint, next);
    }
  }

  public function assemblyJointIsDependent(jointId:String):Bool return assemblyDependentJoints.exists(jointId);

  /** A separate kinematic state for procedure display; the live runtime is never edited. */
  public function presentationJointPoses(overrides:Map<String, Float>):Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> {
    var runtime = assemblyRuntime;
    if (runtime == null) throw "Procedure requires an assembly runtime";
    var display = AssemblyState.fromModel(runtime.model, runtime.record());
    for (id in overrides.keys()) display.setJoint(id, overrides.get(id));
    var poses = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (part in display.definition.occurrences) poses.set(part.id, display.worldPose(part.id));
    return poses;
  }

  /** Authored procedures cannot claim planner evidence. Generated originals remain read-only. */
  public function savePresentationProcedure(procedure:materia.presentation.AssemblyPresentation.Procedure):Void {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "Procedure authoring requires an assembly";
    var prior = authoredPresentation;
    var next:AuthoredPresentation = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    var copy:materia.presentation.AssemblyPresentation.Procedure =
      PresentationCopies.procedure(procedure);
    copy.source = Authored;
    var found = false;
    for (index in 0...next.procedures.length) if (next.procedures[index].id == copy.id) {
      next.procedures[index] = copy;
      found = true;
    }
    if (!found) next.procedures.push(copy);
    var merged = PresentationEdits.merge(definition, generatedPresentation, next), previous = presentation;
    document.apply(new EditOperation("Save procedure " + copy.label, () -> {
      authoredPresentation = next;
      presentation = merged;
    }, () -> {
      authoredPresentation = prior;
      presentation = previous;
    }));
  }

  /** Replace an occurrence's generated offset with an undoable authored display offset. */
  public function savePresentationOffset(offset:materia.presentation.AssemblyPresentation.ExplodeOffset):Void {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "Offset authoring requires an assembly";
    var prior = authoredPresentation;
    var next = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    var copy:materia.presentation.AssemblyPresentation.ExplodeOffset =
      PresentationCopies.explodeOffset(offset);
    copy.source = Authored;
    next.explode = [for (item in next.explode) if (item.select.occurrence != copy.select.occurrence
      || item.select.subtree != copy.select.subtree) item];
    next.explode.push(copy);
    var merged = PresentationEdits.merge(definition, generatedPresentation, next), previous = presentation;
    document.apply(new EditOperation("Edit explode offset " + copy.select.occurrence, () -> {
      authoredPresentation = next;
      presentation = merged;
    }, () -> {
      authoredPresentation = prior;
      presentation = previous;
    }));
  }

  /** Save or update an authored view as one undoable display-only edit. */
  public function savePresentationView(view:PresentationView):Void {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "View authoring requires a generated assembly";
    var prior = authoredPresentation;
    var next:AuthoredPresentation = prior
      == null ? PresentationEdits.empty(definition.id) : PresentationEdits.decode(PresentationEdits.encode(prior));
    var copy:PresentationView = PresentationCopies.view(view);
    copy.source = Authored;
    var found = false;
    for (index in 0...next.views.length) if (next.views[index].id == copy.id) {
      next.views[index] = copy;
      found = true;
    }
    if (!found) next.views.push(copy);
    var merged = PresentationEdits.merge(definition, generatedPresentation, next);
    var previous = presentation;
    document.apply(new EditOperation("Save presentation view " + copy.label, () -> {
      authoredPresentation = next;
      presentation = merged;
    }, () -> {
      authoredPresentation = prior;
      presentation = previous;
    }));
  }

  /** Metres in one unit of the project's assembly. */
  public function assemblyUnitMetres():Float return assemblyMetresPerUnit;
  public function presentationCenters():Null<ReadonlyMap<String, Array<Float>>> return assemblyLocalCentersByDefinition;

  /**
   * Shows the assembly with these joints (by id, in the assembly's units) set, without recording history: a mirror of a
   * machine somewhere else, which the editor follows rather than edits. Joints the assembly does not have are refused.
   */
  public function previewAssemblyJoints(values:Map<String, Float>):Void {
    var state = assemblyRuntime, definition = projectAssemblyDefinition;
    if (state == null || definition == null) throw "This project has no assembly state to show";
    var candidate = new AssemblyState(definition, state.record());
    for (id in values.keys()) {
      var value = values.get(id);
      if (!Math.isFinite(value)) throw 'Joint "$id" has no finite coordinate to show';
      candidate.setJoint(id, value);
    }
    applyAssemblyStateRecord(candidate.record());
  }

  /**
   * Starts an IK drag of an assembly occurrence (`project:<id>`) from a world point in metres: the
   * point follows the targets given to `update`, moving the joints above it and the dependent joints
   * (so closures stay closed). Returns null when nothing can move it.
   */
  public function beginAssemblyDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag> {
    var state = assemblyRuntime;
    var definition = projectAssemblyDefinition;
    if (state == null || definition == null || !sceneId.startsWith("project:")) return null;
    if (worldPoint == null || worldPoint.length != 3) throw "Assembly drag needs a world point";
    var occurrence = sceneId.substr(8);
    var unit = assemblyMetresPerUnit;
    var pose = state.worldPose(occurrence);
    var local = AssemblyFrames.transformPoint(AssemblyFrames.inverse(pose),
      worldPoint[0] / unit,
      worldPoint[1] / unit,
      worldPoint[2] / unit);
    // A part with mates moves as they allow (and holds them); otherwise its joints carry it.
    var mated = false;
    for (mate in assemblyMates.mates) if (mate.first == occurrence || mate.second == occurrence) mated = true;
    if (mated) {
      // The runtime definition already has the mates overlay laid over it.
      var before = state.record();
      var mateDrag:Null<AssemblyMateDrag> = try new AssemblyMateDrag(definition,
        before,
        occurrence,
        new spatialkit.Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
      if (mateDrag != null) return ProjectAssemblyDrag.mates(this, mateDrag, before, unit);
    }
    var drag:Null<AssemblyDrag> = try new AssemblyDrag(state,
      occurrence,
      null,
      assemblyDependentJointIds(),
      false,
      new spatialkit.Vec3(local.x, local.y, local.z)) catch (_:Exception) null;
    if (drag == null) return null;
    return ProjectAssemblyDrag.joints(this, drag, state.record(), unit);
  }

  /** Whether the assembly is still the one seen now: false after any edit, undo, refresh or load. */
  @:allow(app.ProjectAssemblyDrag) function assemblyRevisionCheck():Void->Bool {
    final loaded = generation, revision = assemblyRevision;
    return () -> generation == loaded && assemblyRevision == revision;
  }

  /** Drops a drag's preview and shows the recorded configuration again, without recording history. */
  @:allow(app.ProjectAssemblyDrag) function discardAssemblyPreview():Void {
    assemblyDragPreview = null;
    var state = projectAssemblyState;
    if (state != null && assemblyLocalCentersByDefinition != null) applyAssemblyStateRecord(state);
  }

  /**
   * Shows a drag's preview, the configuration `record` with each occurrence at `poseOf(occurrence)`, without recording
   * history.
   */
  @:allow(app.ProjectAssemblyDrag) function previewAssemblyDrag(record:AssemblyStateRecord,
      poseOf:String->AssemblyFrame):Void {
    assemblyDragPreview = record;
    var definition = projectAssemblyDefinition;
    var centers = assemblyLocalCentersByDefinition;
    if (definition == null || centers == null) throw "Assembly placement data is unavailable";
    var transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occurrence in definition.occurrences) {
      var center = centers.get(occurrence.definition);
      if (center == null
        || center.length != 3) throw 'Assembly component "${occurrence.definition}" has no local preview center';
      var pose = poseOf(occurrence.id);
      var world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      transforms.push({
        id: "project:" + occurrence.id,
        x: world.x * assemblyMetresPerUnit,
        y: world.y * assemblyMetresPerUnit,
        z: world.z * assemblyMetresPerUnit,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    scene.setAssemblyOccurrenceTransforms(transforms);
  }

  @:allow(app.ProjectAssemblyDrag) @:allow(app.ProjectJointEdit) function finishAssemblyDrag(label:String,
      before:AssemblyStateRecord,
      after:Null<AssemblyStateRecord>):Bool {
    assemblyDragPreview = null;
    if (after != null) after = springsReleased(after);
    if (after == null || sameAssemblyState(before, after)) {
      applyAssemblyStateRecord(before);
      return false;
    }
    final committedAfter = after;
    applyAssemblyStateRecord(committedAfter);
    document.record(new EditOperation(label,
      () -> applyAssemblyStateRecord(committedAfter),
      () -> applyAssemblyStateRecord(before),
      null,
      null,
      null,
      256,
      false));
    return true;
  }

  /** `state` with each spring-loaded joint (a momentary button) back at its rest position. */
  function springsReleased(state:AssemblyStateRecord):AssemblyStateRecord {
    var definition = projectAssemblyDefinition;
    if (definition == null) return state;
    var rests:Map<String, Float> = [];
    for (joint in definition.joints) if (joint.limits.rest != null) rests.set(joint.id, joint.limits.rest);
    if (!rests.keys().hasNext()) return state;
    return {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: [for (c in state.jointCoordinates) rests.exists(c.joint) ? {
        joint: c.joint,
        value: rests.get(c.joint)
      } : c],
      rootPoses: state.rootPoses
    };
  }

  /** Select whether a tree coordinate is driven by the user or solved from loop closures. */
  public function setAssemblyJointDependent(jointId:String, dependent:Bool):Bool {
    if (projectAssemblyDefinition == null
      || assemblyRuntime == null) throw "This project has no editable assembly definition";
    var wasDependent = assemblyDependentJoints.exists(jointId);
    if (wasDependent == dependent) return false;
    var beforeIds = assemblyDependentJointIds();
    var afterIds = beforeIds.copy();
    if (dependent) afterIds.push(jointId);
    else afterIds.remove(jointId);
    validateAssemblyDependentJoints(projectAssemblyDefinition, afterIds);
    var label = dependent ? "Make joint " + jointId + " dependent" : "Make joint " + jointId + " driven";
    return document.apply(new EditOperation(label,
      () -> applyAssemblyDependentJoints(afterIds),
      () -> applyAssemblyDependentJoints(beforeIds)));
  }

  function evaluateAssemblyJointCoordinate(stateRecord:AssemblyStateRecord,
      jointId:String, value:Float):AssemblyStateRecord {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    // Coordinate edits keep topology unchanged; configurations own their mutable state.
    var runtime = assemblyRuntime;
    var candidate = runtime == null || assemblyRuntimeDefinition != definition ? new AssemblyState(definition,
      stateRecord) : AssemblyState.fromModel(runtime.model,
      stateRecord);
    candidate.setJoint(jointId, value);
    return evaluateAssemblyConfigurationState(candidate, assemblyDependentJointIds());
  }

  function evaluateAssemblyConfigurationState(candidate:AssemblyState,
      dependentJointIds:Array<String>):AssemblyStateRecord {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    if (dependentJointIds.length > 0) {
      var result = candidate.solveClosures(dependentJointIds);
      if (!result.converged)
        throw 'Assembly closure solve ${result.status}: ${result.message}; unresolved: ${result.closureIds.join(", ")}';
    } else if (!assemblyClosuresSatisfied(candidate)) {
      throw "Joint edit breaks an assembly closure; mark dependent joints in the inspector to solve the linkage";
    }
    return candidate.record();
  }

  function applyAssemblyDependentJoints(dependentJointIds:Array<String>):Void {
    var definition = projectAssemblyDefinition;
    if (definition == null) throw "Assembly definition is unavailable";
    validateAssemblyDependentJoints(definition, dependentJointIds);
    assemblyDependentJoints.clear();
    for (id in dependentJointIds) assemblyDependentJoints.set(id, true);
    scene.refreshAssemblyProperties();
  }

  function applyAssemblyStateRecord(stateRecord:AssemblyStateRecord):Void {
    var definition = projectAssemblyDefinition;
    var centers = assemblyLocalCentersByDefinition;
    if (definition == null || centers == null) throw "Assembly placement data is unavailable";
    // Coordinate edits keep topology unchanged; configurations own their mutable state.
    var runtime = assemblyRuntime;
    var candidate = runtime == null || assemblyRuntimeDefinition != definition ? new AssemblyState(definition,
      stateRecord) : AssemblyState.fromModel(runtime.model,
      stateRecord);
    var transforms:Array<{id:String, x:Float, y:Float, z:Float, rotation:Array<Float>}> = [];
    for (occurrence in definition.occurrences) {
      var center = centers.get(occurrence.definition);
      if (center == null
        || center.length != 3) throw 'Assembly component "${occurrence.definition}" has no local preview center';
      var pose = candidate.worldPose(occurrence.id);
      var world = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      transforms.push({
        id: "project:" + occurrence.id,
        x: world.x * assemblyMetresPerUnit,
        y: world.y * assemblyMetresPerUnit,
        z: world.z * assemblyMetresPerUnit,
        rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      });
    }
    var nextRecord = candidate.record();
    scene.setAssemblyOccurrenceTransforms(transforms);
    assemblyRuntime = candidate;
    assemblyRuntimeDefinition = definition;
    projectAssemblyState = nextRecord;
    assemblyRevision++;
  }

  /** Publishes a validated candidate without touching the currently running simulation. */
  public function reloadScript():ScriptMaterialization {
    var ownership = scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    var materialized = ownership.reload();
    replace(materialized.scene, materialized.sensors, path, ownership, bim, document, true);
    return materialized;
  }
  public function refreshScriptOverrides():ScriptMaterialization {
    var ownership = scriptOwnership;
    if (ownership == null) throw "This document is not script-owned";
    var materialized = ownership.materialize();
    try scene.reconcileRecords(materialized.scene.records()) catch (error:Exception) {
      materialized.scene.dispose();
      materialized.sensors.dispose();
      throw error;
    }
    materialized.scene.dispose();
    var previousSensors = sensors;
    sensors = materialized.sensors;
    previousSensors.dispose();
    return {scene: scene, sensors: sensors, backend: materialized.backend, timestep: materialized.timestep};
  }

  public function save(?file:String):Void {
    var destination = file == null ? path : file;
    if (destination == null) throw "Choose a filename for this scene";
    var absolute = checkedPath(destination);
    final part = scene.part;
    if (part != null) {
      if (!absolute.endsWith(".part.hxon")) throw "Save a part with the .part.hxon extension";
      if (part.recovering)
        throw new Exception("Repair the unresolved references and apply the rebuilt part before saving");
      if (part.hasDraftChanges) throw new Exception("Apply or cancel feature edits before saving");
      // A draft that changed nothing has nothing to lose.
      if (part.editingFeature) part.cancelFeature();
      writeDesign(absolute, part.current.source);
      path = absolute;
      document.markSaved();
      scene.markSaved();
      final notify = onPartSaved;
      if (notify != null) notify(absolute);
      return;
    }
    final assembly = mechanical;
    if (assembly != null) {
      final project = designProject;
      if (!canSaveRecipeAssembly() || absolute != path || project == null)
        throw new Exception("Only linked assemblies can be saved to their original project path");
      final link = project.links.find(candidate -> project.location(candidate) == absolute);
      // Check the links being saved, so that a repointed link can replace a broken one.
      final revision = assembly.current.source.document;
      if (link == null) throw new Exception("Assembly is no longer linked to the project");
      final item = project.read(link.id, revision).item;
      writeDesign(absolute, revision.source);
      linkedLayers = item.partLayers;
      document.markSaved();
      scene.markSaved();
      // Assemblies that link this one rebuild from the saved file.
      final notify = onPartSaved;
      if (notify != null) notify(absolute);
      _ = retryRefresh();
      return;
    }
    final editing = architecture;
    if (editing != null) {
      if (!absolute.endsWith(".hxon") || absolute.endsWith(".part.hxon")
        || absolute.endsWith(".project.hxon")) throw "Choose a building .hxon file";
      editing.submit();
      if (editing.draft != editing.accepted) throw editing.message;
      writeDesign(absolute, editing.accepted);
      path = absolute;
      document.markSaved();
      scene.markSaved();
      return;
    }
    if (absolute.endsWith(".hxon")) throw "A scene cannot overwrite an HXON document";
    var project = projectReference == null ? null : projectSaveData(absolute);
    AtomicWrite.text(absolute,
      SceneCodec.encode(scene,
      sensors,
      scriptOwnership == null ? null : scriptOwnership.record(),
      bim,
      project == null ? null : project.record,
      project == null ? null : project.authored,
      customMaterials,
      recipeDocument == null ? null : DocumentCodec.encode(recipeDocument),
      robotMotions));
    // Do not move the savepoint or change the document path until publication succeeds.
    path = absolute;
    document.markSaved();
    scene.markSaved();
    if (scriptOwnership != null) scriptOwnership.markSaved();
  }

  public function label():String {
    var name = path == null ? "Untitled" : std.fs.Path.of(path).name();
    return name + (isDirty() ? " *" : "");
  }

  public function isDirty():Bool return document.isDirty || scene.hasUnsavedSketchDraftChanges()
    || (architecture != null && architecture.draft != architecture.accepted);

  function replace(next:EditorScene,
      nextSensors:SensorConfiguration,
      file:Null<String>,
      nextOwnership:Null<ScriptOwnership>,
      nextBim:BimDocument,
      nextDocument:EditorDocument,
      ?preserveRuntime:Bool = false):Void {
    if (next == null || nextSensors == null || nextBim == null || nextDocument == null || next.document != nextDocument
      || nextSensors.document != nextDocument || (nextOwnership != null && nextOwnership.document != nextDocument)) {
      if (next != null) next.dispose();
      if (nextSensors != null) nextSensors.dispose();
      if (nextBim != null && nextBim != bim) nextBim.close();
      if (nextOwnership != null && nextOwnership != scriptOwnership) nextOwnership.dispose();
      throw "Project state must share its owning EditorDocument";
    }
    try {
      if (!preserveRuntime && beforeReplace != null) beforeReplace();
    } catch (failure:Exception) {
      next.dispose();
      nextSensors.dispose();
      if (nextBim != bim) nextBim.close();
      if (nextOwnership != null && nextOwnership != scriptOwnership) nextOwnership.dispose();
      throw failure;
    }
    final previousMechanical = mechanical;
    invalidateInterference();
    assemblyRefreshError = null;
    designProject = null;
    variant = null;
    mechanical = null;
    savedSource = null;
    linkedLayers = [];
    pendingRefresh = [];
    placementError = null;
    architecture = null;
    var previous = scene;
    var previousSensors = sensors;
    var previousOwnership = scriptOwnership;
    var previousBim = bim;
    var previousRecipe = recipeDocument;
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
    bim = nextBim;
    path = file;
    generation++;
    previous.part?.close();
    previousMechanical?.close();
    previous.dispose();
    previousSensors.dispose();
    if (previousOwnership != null && previousOwnership != nextOwnership) previousOwnership.dispose();
    if (previousBim != nextBim) previousBim.close();
    if (previousRecipe != null) {
      MachineKitRecipes.forget(previousRecipe);
      previousRecipe.close();
    }
  }

  /** Applies a BIM mutation with an explicit inverse on the shared project history. */
  public function applyBimEdit(label:String, change:Void->Void, undo:Void->Void):Bool {
    if (label == null
      || label.length == 0 || change == null || undo == null) throw "BIM edits require a label, mutation, and inverse";
    var model = bim;
    var apply = (action:Void->Void) -> {
      try action() catch (error:Exception) {
        model.cad.clearHistory();
        throw error;
      }
      model.cad.clearHistory();
    };
    return edits.apply(label, () -> apply(change), () -> apply(undo));
  }

  public function extrusionFrameSettings():Null<machinekit.extrusion.ExtrusionFrameBuilder>
    return app.editor.ExtrusionFrameEditing.settings(this);

  public function extrusionFrameProblems(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Array<String>
    return app.editor.ExtrusionFrameEditing.problems(this, proposed);

  public function resizeExtrusionFrame(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Bool
    return app.editor.ExtrusionFrameEditing.resize(this, proposed);

  /** Edit a generated part and rebuild its geometry within the project history. */
  public function applyRecipeEdit(label:String, change:Void->Void):Bool {
    var recipe = recipeDocument;
    if (recipe == null || projectReference == null) throw "This project has no editable recipe document";
    final activeRecipe = recipe;
    var first = true;
    try {
      return edits.apply(label, () -> {
        if (first) {
          change();
          first = false;
        } else if (!activeRecipe.redo()) throw "Recipe redo history is out of sync";
        refreshRecipeScene();
      }, () -> {
        if (!activeRecipe.undo()) throw "Recipe undo history is out of sync";
        refreshRecipeScene();
      });
    } catch (error:Exception) {
      if (!first) {
        activeRecipe.undo();
        try refreshRecipeScene() catch (_:Exception) {
          // `error` is what is reported; the recipe is already back to its last good state.
        }
      }
      throw error;
    }
  }

  function refreshRecipeScene():Void {
    var recipe = recipeDocument, reference = projectReference;
    if (recipe == null || reference == null) throw "This project has no editable recipe document";
    var saved = projectSaveData(path == null ? reference + ".materia" : path);
    var generated = MateriaProjectRunner.loadProject(reference, DocumentCodec.encode(recipe));
    var generatedDefinition = generated.assemblyDefinition;
    var overlaid = overlayDefinition(generatedDefinition, assemblyMates, generated.faceDescriptorsByDefinition);
    generated.assemblyDefinition = overlaid.definition;
    var stateRecord = generated.assemblyState;
    if (saved.record.assemblyState != null
      && generated.assemblyDefinition != null) stateRecord =
      AssemblyDefinitionCodec.decodeState(generated.assemblyDefinition,
      saved.record.assemblyState);
    if (stateRecord != null
      && generated.assemblyDefinition != null) generated = MateriaProjectRunner.evaluateAssemblyState(generated,
      stateRecord);
    var nextPresentation = generated.assemblyDefinition == null
      ? null : PresentationEdits.merge(generated.assemblyDefinition,
      generated.presentation,
      authoredPresentation);
    var diagnostics:Array<String> = [];
    var data = materializeProject(generated.objects, saved.record, saved.authored, diagnostics, customMaterials);
    scene.refreshGenerated(data, generated.geometryBySnapshot, generated.patternTexturesBySnapshot);
    presentationGeometryFingerprint = generated.presentationGeometryFingerprint
      == null ? "" : generated.presentationGeometryFingerprint;
    scene.sourceMap = generated.sourceMap;
    registerGeneratedMetadata(generated);
    navigation = generated.navigation;
    generatedPresentation = generated.presentation;
    presentation = nextPresentation;
    projectBaseline = generated.objects;
    installAssemblyRuntime(generated.assemblyDefinition,
      generated.assemblyDefinition == null ? null : new AssemblyState(generated.assemblyDefinition, stateRecord),
      generated.localCentersByDefinition,
      generated.metresPerUnit,
      saved.record.assemblyDependentJoints,
      generated.faceDescriptorsByDefinition,
      overlaid.overlay,
      generatedDefinition,
      overlaid.problem);
  }

  @:allow(app.SceneDocumentController)
  static function checkedPath(value:String):String {
    if (value.trim().length == 0 || SceneCodec.containsNul(value)) throw "Choose a valid scene filename";
    // fullPath/realpath requires an existing destination; Save As does not.
    return std.fs.Path.of(value).isAbsolute() ? value : std.fs.Files.workingDirectory().toString() + "/" + value;
  }

  function projectSaveData(destination:String):{record:ProjectSceneRecord, authored:Array<SceneObjectData>} {
    var baseline = projectBaseline, reference = projectReference;
    if (baseline == null || reference == null) throw "Generated project has no source baseline";
    var sources = new Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    var present = new Map<String, Bool>();
    var overrides:Array<ProjectFieldOverride> = [], instances:Array<ProjectSceneInstance> = [];
    var authored:Array<SceneObjectData> = [];
    for (item in scene.recordsForSave()) {
      var source = sources.get(item.id);
      if (source != null) {
        if (item.type != source.type || item.meshSnapshot
          != source.meshSnapshot) throw 'Generated geometry for "${item.id}" must come from its project source';
        present.set(item.id, true);
        addDeltas(overrides, item.id, item, source, !assemblyOccurrenceIds.exists(item.id));
      } else if (item.type == "cad-preview") {
        var origin:Null<SceneObjectData> = null;
        for (candidate in baseline) if (candidate.meshSnapshot == item.meshSnapshot) {
          origin = candidate;
          break;
        }
        if (origin == null) throw 'CAD preview "${item.id}" has no project source';
        var deltas:Array<ProjectFieldOverride> = [];
        addDeltas(deltas, item.id, item, origin, true);
        instances.push({sourceId: origin.id, id: item.id, overrides: deltas});
      } else authored.push(item);
    }
    var removed:Array<String> = [];
    for (item in baseline) if (!present.exists(item.id)) removed.push(item.id);
    var stale = staleProjectRecord;
    if (stale != null) {
      for (id in stale.removed) if (!sources.exists(id)) removed.push(id);
      for (edit in stale.overrides) if (!sources.exists(edit.targetId)) overrides.push(edit);
      for (instance in stale.instances) if (!sources.exists(instance.sourceId)) instances.push(instance);
    }
    var savedAssemblyState = projectAssemblyDefinition == null
      || assemblyRuntime == null ? null : AssemblyDefinitionCodec.encodeState(projectAssemblyDefinition,
      initialAssemblyState == null ? assemblyRuntime.record() : initialAssemblyState);
    var record:ProjectSceneRecord = {
      version: 2,
      reference: relativeReference(destination, reference),
      overrides: overrides,
      removed: removed,
      instances: instances,
      assemblyState: savedAssemblyState,
      assemblyDependentJoints: savedDependentJoints()
    };
    if (projectVariant != null) record.variantId = projectVariant;
    if (!assemblyMates.isEmpty()) record.assemblyMates = assemblyMates.encode();
    if (authoredPresentation != null) record.presentation = PresentationEdits.encode(authoredPresentation);
    return {record: record, authored: authored};
  }

  /** The dependent joints to save: null when they are what the definition derives, so later source changes apply. */
  function savedDependentJoints():Null<Array<String>> {
    var runtime = assemblyRuntime;
    if (projectAssemblyDefinition == null || runtime == null) return null;
    var chosen = assemblyDependentJointIds();
    return chosen.join(",") == runtime.dependentJoints().join(",") ? null : chosen;
  }

  function assemblyDependentJointIds():Array<String> {
    var result:Array<String> = [];
    var definition = projectAssemblyDefinition;
    if (definition == null) return result;
    for (joint in definition.joints) if (assemblyDependentJoints.exists(joint.id)) result.push(joint.id);
    return result;
  }

  static function validateAssemblyDependentJoints(definition:Null<AssemblyDefinition>,
      dependentJointIds:Array<String>):Void {
    if (dependentJointIds == null) throw "Assembly dependent-joint list is required";
    if (dependentJointIds.length == 0) return;
    if (definition == null || dependentJointIds.length
      > definition.joints.length) throw "Assembly dependent joints need a matching assembly definition";
    var joints = new Map<String, KinematicJoint>();
    var hasClosure = false;
    for (joint in definition.joints) {
      joints.set(joint.id, joint);
      if (joint.role == AssemblyJointRole.Closure) hasClosure = true;
    }
    if (!hasClosure) throw "Assembly dependent joints require at least one closure";
    var seen = new Map<String, Bool>();
    for (id in dependentJointIds) {
      var joint = joints.get(id);
      if (joint == null
        || seen.exists(id) || joint.role != AssemblyJointRole.Tree
        || !AssemblyDefinitionCodec.hasCoordinate(joint.type))
        throw 'Assembly dependent joint "$id" is missing, duplicated, or not a movable tree joint';
      seen.set(id, true);
    }
  }

  static function assemblyClosuresSatisfied(state:AssemblyState):Bool {
    var positionTolerance = 1e-6 / LengthUnit.metresPerUnit(state.definition.lengthUnit
      == null ? "mm" : state.definition.lengthUnit);
    var angularTolerance = 1e-5;
    var axisTolerance = 1 - Math.cos(angularTolerance);
    var rotationTolerance = 1 - Math.cos(angularTolerance * 0.5);
    for (residual in state.closureResiduals()) if (residual.position > positionTolerance
      || residual.axis > axisTolerance || residual.rotation > rotationTolerance) return false;
    return true;
  }

  static function sameAssemblyState(first:AssemblyStateRecord,
      second:AssemblyStateRecord):Bool return CanonicalJson.write(first) == CanonicalJson.write(second);

  static final EDITABLE_FIELDS:ReadonlyArray<String> = [
    "label",
    "x",
    "y",
    "z",
    "rotation",
    "collisionEnabled",
    "dynamicBody",
    "mass",
    "materialId",
    "visible",
    "hiddenBy"
  ];
  static final VISUAL_FIELDS:ReadonlyArray<String> = [
    "visual.baseColor",
    "visual.finish",
    "visual.metallic",
    "visual.roughness"
  ];

  static function sameValue(property:String, a:Null<Any>, b:Null<Any>):Bool {
    if (property == "rotation") return sameRotation(cast(a, Null<Array<Float>>), cast(b, Null<Array<Float>>));
    if (property == "hiddenBy") return app.editor.SceneVisibility.same(cast(a, Null<Array<String>>),
      cast(b, Null<Array<String>>));
    if (a is Float && b is Float) return Math.abs(a - b) < 1e-6;
    return a == b;
  }

  static function readEditableField(item:SceneObjectData, property:String):Null<Any> return switch property {
    case "label": item.label;
    case "x": item.x;
    case "y": item.y;
    case "z": item.z;
    case "rotation": item.rotation;
    case "collisionEnabled": item.collisionEnabled;
    case "dynamicBody": item.dynamicBody;
    case "mass": item.mass;
    case "materialId": item.materialId;
    case "visible": item.visible;
    case "hiddenBy": item.hiddenBy;
    default: null;
  };

  static function addDeltas(result:Array<ProjectFieldOverride>,
      id:String,
      item:SceneObjectData,
      source:SceneObjectData,
      includePose:Bool):Void {
    for (property in EDITABLE_FIELDS) {
      if (!includePose && ["x", "y", "z", "rotation"].indexOf(property) >= 0) continue;
      var value = readEditableField(item, property);
      if (property == "materialId" && value == null) continue;
      if (sameValue(property, value, readEditableField(source, property))) continue;
      result.push({
        targetId: id,
        property: property,
        kind: property == "hiddenBy" ? "text-list" : property == "rotation" ? "vector" : (value is Bool)
          ? "boolean" : (value is String) ? "text" : "number",
        value: value
      });
    }
    if (Math.abs(item.red - source.red) >= 1e-6
      || Math.abs(item.green - source.green) >= 1e-6 || Math.abs(item.blue - source.blue) >= 1e-6) result.push({
        targetId: id,
        property: "visual.baseColor",
        kind: "vector",
        value: [item.red, item.green, item.blue]
      });
    var appearance = item.appearance == null ? Appearances.neutral() : item.appearance;
    var baselineAppearance = source.appearance == null ? Appearances.neutral() : source.appearance;
    if (appearance.finish != baselineAppearance.finish) result.push({
      targetId: id,
      property: "visual.finish",
      kind: "text",
      value: appearance.finish
    });
    if (Math.abs(appearance.metallic - baselineAppearance.metallic) >= 1e-6) result.push({
      targetId: id,
      property: "visual.metallic",
      kind: "number",
      value: appearance.metallic
    });
    if (Math.abs(appearance.roughness - baselineAppearance.roughness) >= 1e-6) result.push({
      targetId: id,
      property: "visual.roughness",
      kind: "number",
      value: appearance.roughness
    });
  }

  static function materializeProject(baseline:Array<SceneObjectData>,
      project:ProjectSceneRecord,
      authored:Array<SceneObjectData>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):Array<SceneObjectData> {
    var sources = new Map<String, SceneObjectData>();
    for (item in baseline) sources.set(item.id, item);
    var removed = new Map<String, Bool>();
    for (id in project.removed) {
      if (!sources.exists(id)) diagnostics.push("removed:" + id);
      else removed.set(id, true);
    }
    var overrides = new Map<String, Array<ProjectFieldOverride>>();
    for (edit in project.overrides) {
      var id = edit.targetId;
      if (!sources.exists(id)) {
        diagnostics.push("override:" + id);
        continue;
      }
      var list = overrides.get(id);
      if (list == null) {
        list = [];
        overrides.set(id, list);
      }
      list.push(edit);
    }
    var data:Array<SceneObjectData> = [];
    var ids = new Map<String, Bool>();
    for (item in baseline) if (!removed.exists(item.id)) {
      if (ids.exists(item.id)) throw 'Duplicate project part ID: ${item.id}';
      ids.set(item.id, true);
      data.push(applyDeltas(item, item.id, overrides.get(item.id), diagnostics, materials));
    }
    for (instance in project.instances) {
      var source = sources.get(instance.sourceId);
      if (source == null) {
        diagnostics.push("instance:" + instance.id);
        continue;
      }
      if (ids.exists(instance.id)) throw 'Duplicate project object ID: ${instance.id}';
      ids.set(instance.id, true);
      data.push(applyDeltas(source, instance.id, instance.overrides, diagnostics, materials));
    }
    for (item in authored) {
      if (item.type == "cad-preview") throw "Project-owned previews must reference a generated part";
      if (ids.exists(item.id)) throw 'Duplicate project object ID: ${item.id}';
      ids.set(item.id, true);
      data.push(item);
    }
    if (data.length > 10000) throw "Scene documents support at most 10000 objects";
    return data;
  }

  static function expectFloat(value:Null<Any>):Float {
    if (value == null || !(value is Float) || !Math.isFinite(value)) throw "Expected finite number";
    return value;
  }

  static function expectBool(value:Null<Any>):Bool {
    if (!(value is Bool)) throw "Expected boolean";
    return value;
  }

  static function expectString(value:Null<Any>):String {
    if (!(value is String)) throw "Expected text";
    return value;
  }

  static function applyEditableOverride(candidate:SceneObjectData, property:String, raw:Null<Any>):Void {
    var appearance = candidate.appearance == null ? Appearances.neutral() : candidate.appearance;
    candidate.appearance = appearance;
    switch (property) {
      case "visual.baseColor":
        if (raw == null || !(raw is Array)) throw "Expected RGB array";
        var color = cast(raw, Array<Null<Any>>);
        if (color.length != 3) throw "Expected RGB array";
        candidate.red = expectFloat(color[0]);
        candidate.green = expectFloat(color[1]);
        candidate.blue = expectFloat(color[2]);
      case "visual.finish":
        appearance.finish = expectString(raw);
      case "visual.metallic":
        appearance.metallic = expectFloat(raw);
      case "visual.roughness":
        appearance.roughness = expectFloat(raw);
      case "label":
        candidate.label = expectString(raw);
      case "x":
        candidate.x = expectFloat(raw);
      case "y":
        candidate.y = expectFloat(raw);
      case "z":
        candidate.z = expectFloat(raw);
      case "mass":
        candidate.mass = expectFloat(raw);
      case "collisionEnabled":
        candidate.collisionEnabled = expectBool(raw);
      case "dynamicBody":
        candidate.dynamicBody = expectBool(raw);
      case "visible":
        candidate.visible = expectBool(raw);
      case "materialId":
        candidate.materialId = raw == null ? null : expectString(raw);
      case "rotation":
        if (raw == null) candidate.rotation = null;
        else {
          if (raw == null || !(raw is Array)) throw "Expected quaternion array";
          var components = cast(raw, Array<Null<Any>>);
          candidate.rotation = [for (component in components) expectFloat(component)];
        }
      case "hiddenBy":
        if (raw == null) candidate.hiddenBy = null;
        else {
          if (raw == null || !(raw is Array)) throw "Expected string array";
          var masks = cast(raw, Array<Null<Any>>);
          candidate.hiddenBy = [for (mask in masks) expectString(mask)];
        }
      default:
        throw 'Unsupported override property: $property';
    }
  }

  static function applyDeltas(source:SceneObjectData,
      id:String,
      edits:Null<Array<ProjectFieldOverride>>,
      diagnostics:Array<String>,
      materials:Array<MaterialDef>):SceneObjectData {
    var value = withoutMesh(source);
    value.id = id;
    if (edits != null) for (edit in edits) {
      if ((EDITABLE_FIELDS.indexOf(edit.property) < 0
        && VISUAL_FIELDS.indexOf(edit.property) < 0) || edit.targetId != id) {
        diagnostics.push("override:" + id + ":" + edit.property);
        continue;
      }
      var previous = withoutMesh(value);
      try {
        applyEditableOverride(value, edit.property, edit.value);
        decodeProjectObject(value, materials);
      } catch (_:Exception) {
        value = previous;
        diagnostics.push("override:" + id + ":" + edit.property);
      }
    }
    return decodeProjectObject(value, materials, source.meshSnapshot);
  }

  static function decodeProjectObject(value:SceneObjectData, materials:Array<MaterialDef>,
      ?snapshot:String):SceneObjectData {
    var candidate = withoutMesh(value);
    candidate.meshSnapshot = "_";
    var result = SceneCodec.decode(Json.print(DocumentCodec.toJsonValue({
      format: SceneCodec.FORMAT,
      version: SceneCodec.VERSION,
      materials: JsonText.parse(JsonWire.encode(MaterialLibrary.all().concat(materials)), "the material library"),
      objects: [SceneCodec.encodeObject(candidate, materials)]
    })))[0];
    result.meshSnapshot = snapshot;
    return result;
  }

  static function withoutMesh(item:SceneObjectData):SceneObjectData return {
    id: item.id,
    type: item.type,
    label: item.label,
    x: item.x,
    y: item.y,
    z: item.z,
    width: item.width,
    height: item.height,
    depth: item.depth,
    collisionEnabled: item.collisionEnabled,
    dynamicBody: item.dynamicBody,
    mass: item.mass,
    red: item.red,
    green: item.green,
    blue: item.blue,
    appearance: item.appearance == null ? Appearances.neutral() : {
      finish: item.appearance.finish,
      metallic: item.appearance.metallic,
      roughness: item.appearance.roughness
    },
    materialId: item.materialId,
    visible: item.visible,
    hiddenBy: app.editor.SceneVisibility.masks(item.hiddenBy),
    rotation: item.rotation == null ? null : item.rotation.copy(),
    cadGraph: null,
    meshSnapshot: null,
    sketchDraft: null
  };

  static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) if (Math.abs(left[index] - right[index]) >= 1e-6) return false;
    return true;
  }

  static function relativeReference(destination:String, target:String):String {
    var folder = std.fs.Path.of(destination).parent()?.toString() ?? "";
    var from = materia.project.LaunchPaths.normalize(FileAccess.canonical(folder).toString()).split("/");
    var to = materia.project.LaunchPaths.normalize(target).split("/");
    if (from.length == 0 || to.length == 0 || from[0] != to[0]) return target;
    var index = 0;
    while (index < from.length && index < to.length && from[index] == to[index]) index++;
    var result:Array<String> = [];
    for (_ in index...from.length) result.push("..");
    for (part in to.slice(index)) result.push(part);
    return result.length == 0 ? "." : result.join("/");
  }

  function releaseFrameRecipes(except:Null<cadkit.parametric.Document>):Void {
    for (recipe in retainedFrameRecipes) if (recipe != except) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
    }
    retainedFrameRecipes.truncate(0);
  }

  public function dispose():Void {
    scene.part?.close();
    mechanical?.close();
    releaseFrameRecipes(recipeDocument);
    scene.dispose();
    sensors.dispose();
    if (scriptOwnership != null) scriptOwnership.dispose();
    bim.close();
    var recipe = recipeDocument;
    if (recipe != null) {
      MachineKitRecipes.forget(recipe);
      recipe.close();
    }
  }

  static function decodeRecipe(text:Null<String>):Null<cadkit.parametric.Document> {
    if (text == null) return null;
    return MachineKitRecipes.decode(text);
  }

  static function reconcileRecipe(freshText:String, savedText:String, diagnostics:Array<String>):{
    text:String,
    changed:Bool
  } return MachineKitRecipes.reconcile(freshText,
    savedText,
    diagnostics);

  static function createDocument():EditorDocument return new EditorDocument("project",
    new EditHistory(MAX_HISTORY_OPERATIONS, MAX_HISTORY_ESTIMATED_BYTES));
}
