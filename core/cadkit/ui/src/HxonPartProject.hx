package cadkit.ui;

import app.core.hxon.HxonCodeState;
import app.core.hxon.HxonSourceLinks;
import app.core.hxon.HxonSourceLinks.HxonSourceLocation;
import app.core.project.ProjectEditCoordinator;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import cadkit.modeling.Vector;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.DocumentHxon.HxonFaceIndex;
import cadkit.parametric.DocumentHxon.HxonTimelineStep;
import cadkit.parametric.FeatureGraphLowerer;
import cadkit.parametric.FeatureGraphLowerer.SolvedSketchProfile;
import cadkit.parametric.HxonBlockWriter;
import cadkit.parametric.HxonFaceSupport;
import cadkit.parametric.HxonReferenceRepair;
import cadkit.parametric.HxonReferenceRepair.HxonPickTarget;
import cadkit.parametric.HxonSketchPatch;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.PreparedManifoldGraph;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.scene.CadSceneGeometry;
import cadkit.scene.PartSketch;
import cadkit.sheetmetal.SheetHxon;
import cadkit.sketch.FaceWorkplane;
import cadkit.sketch.edit.DimensionInput;
import cadkit.ui.FastPreviewController.LatestWinsAsyncWorker;
import cadkit.ui.MechanicalDrawingSession.DrawingSceneSource;
import cadkit.ui.SheetBendOverlayLayer.SheetBendOverlaySource;
import haxeon.ui.editing.EditorDocument;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import std.async.Scheduler;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Minimal CAD part scene capability implemented directly by `app.ui.EditorScene`. */
interface CadPartSceneSurface extends SceneSurface, DrawingSceneSource, SheetBendOverlaySource {
  public private(set) var partEdgeSegments:Null<Array<Array<Float>>>;
  public var selectedCadEdgeIndex:Int {
    get;
  }
  public var onSketchRefused:Null<(String) -> Void>;

  public function attachPart(part:HxonPartProject):Void;
  public function activePart():Null<HxonPartProject>;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}>;
  public function partEdgeSelection():Array<Int>;
  public function showPartEdges(id:String, indices:Array<Int>):Void;
  public function partFocusChanged():Void;
  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void;
  public function createCadPart():Bool;
  public function canCreateSketch():Bool;
  public function createSketch():Bool;
  public function canCreateFaceSketch():Bool;
  public function createFaceSketch():Bool;
  public function canBeginSelectedSketchEdit():Bool;
  public function beginSelectedSketchEdit():Bool;
  public function canRepairSelectedSketchSupportFace():Bool;
  public function repairSelectedSketchSupportFace():Bool;
  public function canApplySelectedSketchEdit():Bool;
  public function applySelectedSketchEdit():Bool;
  public function cancelSelectedSketchEdit():Bool;
  public function hasActiveSketchEdit():Bool;
  public function sketchControllerRef():SketchEditController;
  public function sketchRevision():Int;
  public function sketchKey(name:String):Bool;
  public function sketchInput(name:String):Bool;
  public function sketchCommand(name:String, argument:String = ""):Bool;
  public function sketchSelectConstraint(id:String, additive:Bool = false):Bool;
  public function previewPattern(group:String, command:String, key:String, text:Null<String>):Void;
}

private typedef FastTemplateSpec = {
  final draftId:String;
  final draftKind:String;
  final prepared:PreparedManifoldGraph;
  final toolOpIndex:Int;
  final isPrefixCache:Bool;
  final symmetric:Bool;
  final planeOrigin:Vector;
  final planeNormal:Vector;
  final nudge:Float;
}

private typedef PartProjectionOptions = {
  ?preferred:String,
  ?withSketch:Bool,
  ?historyId:String,
  ?serial:Int,
  ?support:cadkit.parametric.DocumentHxon,
  ?overrideShape:cadkit.Shape
}

/** Cached reusable Manifold op template for zero-reparse live drag ticks. */
private class CachedFastTemplate {
  public final draftId:String;
  public final draftKind:String;
  public final prepared:PreparedManifoldGraph;
  public final toolOpIndex:Int;
  public final isPrefixCache:Bool;
  public final symmetric:Bool;
  public final planeOrigin:Vector;
  public final planeNormal:Vector;
  public final nudge:Float;

  public function new(spec:FastTemplateSpec) {
    draftId = spec.draftId;
    draftKind = spec.draftKind;
    prepared = spec.prepared;
    toolOpIndex = spec.toolOpIndex;
    isPrefixCache = spec.isPrefixCache;
    symmetric = spec.symmetric;
    planeOrigin = spec.planeOrigin;
    planeNormal = spec.planeNormal;
    nudge = spec.nudge;
  }
}

/** A refused edit, kept until it is repaired, replaced or discarded. */
private class PartFailure {

  public function new(public final step:String, public final reason:String, public final source:Null<String>,
      public final picks:Array<HxonPickTarget>,
      public final affected:Array<String>) {}
}

/** Source snapshots belong to the desktop undo stack. A projection owns only the live CAD resources. */
class HxonPartProject implements std.Observable {
  /** Typed scene extension key storing the open `.part.hxon` project on `SceneSurface.extensions`. */
  public static final SCENE_KEY = ExtensionKey<HxonPartProject>("cad.hxon-part-project",
    raw -> raw as? HxonPartProject);

  public private(set) var revision:Int = 0;
  public private(set) var timeline:Array<HxonTimelineStep>;
  public private(set) var shownIndex:Int;
  public private(set) var focusedStep:Null<HxonTimelineStep>;
  public var rolledBack:Bool {
    get return shownIndex < timeline.length - 1;
  }

  public var highlightedFaces:Array<Int> {
    get {
      final pick = scene.pickedFaceInfo();
      if (pickingReference && pick != null) return [pick.index];
      final step = focusedStep;
      if (editingFeature || step == null || !step.active) return [];
      return faces.byStep.get(step.id) ?? [];
    }
  }

  public function faceName(index:Int):Null<String> return editingFeature ? null : faces.names.get(index);

  /** A real face pick retains its exact index and hit point for sketch-on-face. */
  public function focusPickedFace(index:Int):Bool {
    if (editingFeature) return false;
    final id = faces.owners.get(index);
    final step = id == null ? null : timeline.find(item -> id == item.id);
    if (step == focusedStep) return false;
    renameStep = null;
    focusedStep = step;
    return true;
  }

  public function focusStep(index:Int):Bool {
    if (editingFeature || index < -1 || index > shownIndex || current.isDisposed) return false;
    final step = index < 0 ? null : timeline[index];
    if (!rolledBack && step != null && step.active && step.kind == "constrained"
      && !activateSketch(step.id)) {
      return false;
    }
    renameStep = null;
    focusedStep = step;
    scene.partFocusChanged();
    return true;
  }

  /** Resolve exact HXON source location for a sketch, feature, constraint, or parameter `#id` in this part. */
  public function sourceLocation(id:String):Null<HxonSourceLocation>
    return current.sourceLocation(id);

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line` in this part, or null. */
  public function blockIdAtLine(line:Int):Null<String>
    return current.blockIdAtLine(line);

  /** Focus a sketch, feature, or parameter `#id` in the part timeline and optionally in `codeState`. */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final loc = sourceLocation(id);
    if (loc == null) return false;
    final stepIndex = timeline.findIndex(step -> step.id == loc.blockId);
    if (stepIndex >= 0 && stepIndex <= shownIndex && !editingFeature) _ = focusStep(stepIndex);
    if (codeState != null) return HxonSourceLinks.focusLocation(codeState, current.previewSource, loc);
    return true;
  }

  /** Navigate evaluated shapes without publishing a source edit or changing the output. */
  public function showStep(index:Int):Bool {
    if (editingFeature || index < 0 || index >= timeline.length || current.isDisposed) return false;
    if (index == shownIndex) return true;
    final part = current.partDocument;
    if (part == null) return false;
    final previous = part.document.rollbackIndex;
    final end = index == timeline.length - 1;
    try {
      part.document.rollTo(end ? -1 : timeline[index].nativeIndex);
      final preview = project(current, revision, {withSketch: false});
      final nextFaces = part.faceIndex();
      final guide = end ? null : solvedFeature(current, timeline[index].id);
      final path = (guide != null
        && guide.openPath) ? PartSketch.fromFeature(timeline[index].id, guide, part.part.length_unit, revision) : null;
      scene.replacePartGeometry(preview.item, preview.meshes);
      fastPreviewActive = false;
      sheetFlatView = false;
      faces = nextFaces;
      historyPath = path;
    } catch (failure:Exception) {
      part.document.rollTo(previous);
      report(failure.message);
      return false;
    }
    sheetFlatView = false;
    shownIndex = index;
    renameStep = null;
    focusedStep = end ? null : timeline[index];
    scene.partFocusChanged();
    report("");
    return true;
  }

  var selectedSketch:Null<PartSketch>;
  var historyPath:Null<PartSketch>;
  public var overlaySketch:Null<PartSketch> {
    get return if (rolledBack) historyPath else if (scene.partEdgeSegments == null
      && (focusedStep == null || focusedStep?.id == activeSketch?.id)) activeSketch else null;
  }
  public var activeSketch:Null<PartSketch> {
    get return (rolledBack
      || featureDraft != null) ? null : (binding?.view ?? selectedSketch);
  }
  public var creatingSketch:Bool {
    get return binding?.newBlock != null;
  }
  final edits:ProjectEditCoordinator;
  var binding:Null<HxonSketchDraft>;
  public var editingSketch:Bool {
    get return binding != null;
  }
  /** The depth a new pad or pocket starts with. */
  static inline final EXTRUSION_DEPTH:String = "5 mm";
  var feedback:String = "";
  var feedbackRevision:Int = -1;
  public var sketchMessage:String {
    get {
      final latest = feedbackRevision == scene.sketchRevision() ? feedback : "";
      return latest == "" ? failureReason : latest;
    }
  }

  public function report(message:String):Void {
    feedbackRevision = scene.sketchRevision();
    feedback = message;
  }

  @:processWide("composition-root factory creating the host scene for HxonPartProject.open")
  static var sceneFactory:Null<(SceneObjectData, EditorDocument, Map<String, GeometryData>) -> CadPartSceneSurface> =
    null;

  /** Wire the host scene factory used by `HxonPartProject.open`. */
  public static function setSceneFactory(escaping factory:(SceneObjectData, EditorDocument,
    Map<String, GeometryData>) -> CadPartSceneSurface):Void
    sceneFactory = factory;

  function new(owner:EditorDocument, public private(set) var current:HxonDocumentSession,
      public final scene:CadPartSceneSurface, activeSketch:Null<PartSketch>,
      public final objectId:String, var faces:HxonFaceIndex) {
    this.edits = ProjectEditCoordinator(owner);
    timeline = (current.partDocument ?? throw Exception("Missing part")).timeline();
    shownIndex = timeline.length - 1;
    this.selectedSketch = activeSketch;
    scene.attachPart(this);
  }

  /** A part with no features. Its first sketch and pad are drawn in the editor. */
  public static inline final EMPTY_SOURCE:String = 'part "Part" #a0 {\n}\n';

  /** The side of the square a view frames while a part has no geometry, in metres. */
  static inline final EMPTY_VIEW_SIZE:Float = 0.1;

  static function loadPart(source:String, ?onFailure:(String) -> Void):HxonDocumentSession {
    return switch HxonDocumentSession.openPart(source, onFailure:) {
      case Ok(session): session;
      case Err(reason): throw Exception(reason);
    };
  }

  public static function open(source:String, owner:EditorDocument):HxonPartProject {
    final factory = sceneFactory;
    if (factory == null) throw Exception("HxonPartProject scene factory is not installed");
    return openWith(source, owner, factory).part;
  }

  public static function openWith<S:CadPartSceneSurface>(source:String, owner:EditorDocument,
      createScene:(SceneObjectData, EditorDocument, Map<String, GeometryData>) -> S):{
        part:HxonPartProject,
        scene:S
      } {
    var failed:Null<String> = null;
    var recovery:Array<HxonPickTarget> = [];
    final session = switch HxonDocumentSession.openPart(source, onFailure: id -> failed = id) {
      case Ok(value): value;
      case Err(reason):
        if (failed == null) throw Exception(reason);
        recovery = HxonReferenceRepair.broken(source, HxonDocumentSession.activePartExtensions());
        if (recovery.find(target -> target.owner == failed) == null) throw Exception(reason);
        openSupport(source, recovery);
    };
    try {
      final preview = project(session, 0, {withSketch: recovery.length == 0});
      final faces = (session.partDocument ?? throw Exception("Missing part")).faceIndex();
      final scene = createScene(preview.item, owner, preview.meshes);
      final part = HxonPartProject(owner, session, scene, preview.activeSketch, preview.item.id, faces);
      if (recovery.length > 0) part.enterRecovery(recovery);
      return {part: part, scene: scene};
    } catch (failure:Exception) {
      session.dispose();
      throw failure;
    }
  }

  static function openSupport(source:String, issues:Array<HxonPickTarget>):HxonDocumentSession {
    final support = switch HxonReferenceRepair.preview(source, issues[0].producer,
      HxonDocumentSession.activePartExtensions()) {
        case Ok(part): part;
        case Err(reason): throw Exception('Could not open the part before ${issues[0].producer}: $reason');
      };
    return HxonDocumentSession.adoptPart(support);
  }

  // A recoverable file has an authored history but no valid output. Only its support is evaluated.
  var recovery:Array<HxonPickTarget> = [];
  public var recovering:Bool {
    get return recovery.length > 0;
  }
  public private(set) var brokenPicks:Array<HxonPickTarget> = [];

  function enterRecovery(issues:Array<HxonPickTarget>):Void {
    recovery = issues;
    final doc = current.partDocument ?? throw Exception("Missing support");
    final steps:Array<HxonTimelineStep> = [];
    function add(block:std.document.Block):Void {
      final id = block.id ?? doc.hxon.blockPath(block);
      final active = block.field("active") == null
        || !doc.hxon.model.resolve(doc.hxon.blockPath(block) + ".active").match(Ok(Boolean(false)));
      steps.push({id: id, label: block.labels[0] ?? id, kind: block.kind, active: active, nativeIndex: -1});
    }
    for (block in doc.hxon.binding.document.roots[0].children) {
      if (block.kind == "body") {
        for (child in block.children) add(child);
      }
      else if (block.kind != "param") add(block);
    }
    timeline = steps;
    shownIndex = steps.length - 1;
    resetRecovery();
  }

  function resetRecovery():Void {
    focusedStep = null;
    brokenPicks = recovery.copy();
    failedSource = current.source;
    failedStep = recovery[0].owner;
    report("Repair named references to restore the part");
  }

  static function solvedFeature(session:HxonDocumentSession, id:String):Null<ConstrainedSketchFeature> {
    final feature = session.partDocument?.featureByBlockId(id);
    if (!(feature is ConstrainedSketchFeature) || !feature.active) return null;
    return feature.solvedSketch() == null ? null : feature;
  }

  public function sketches():Array<cadkit.ui.HxonDocumentSession.HxonSceneNode>
    return current.sceneTree().filter(node -> node.kind == "constrained" && solvedFeature(current, node.id) != null);

  public function selectSketch(id:String):Bool {
    if (rolledBack || editingFeature || !activateSketch(id)) return false;
    if (focusedStep != null && focusedStep?.id != id) {
      focusedStep = timeline.find(step -> step.id == id);
      scene.partFocusChanged();
    }
    return true;
  }

  function activateSketch(id:String):Bool {
    final part = current.partDocument;
    final feature = solvedFeature(current, id);
    if (feature == null || part == null) return false;
    if (activeSketch?.id == id) return true;
    report("");
    final next = PartSketch.fromFeature(id, feature, part.part.length_unit, revision);
    selectedSketch = next;
    return true;
  }

  static function meshCenter(shape:cadkit.Shape):Array<Float> {
    final bounds = shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return [(low.get_x() + high.get_x()) / 2, (low.get_y() + high.get_y()) / 2, (low.get_z() + high.get_z()) / 2];
  }

  static function project(session:HxonDocumentSession, revision:Int, ?options:PartProjectionOptions) {
    final preferred = options?.preferred;
    final withSketch = options?.withSketch ?? true;
    final historyId = options?.historyId;
    final serial = options?.serial ?? 0;
    final support = options?.support;
    final overrideShape = options?.overrideShape;
    final part = support ?? session.partDocument ?? throw Exception("Missing part projection");
    final root = session.sceneTree()[0];
    final id = "part:" + root.id;
    final key = id + ":" + revision + ":" + part.document.rollbackIndex + ":" + serial;
    if (overrideShape == null && part.document.featureCount() == 0) {
      final empty = SceneObjectData {
        id, label = root.label, type = "cad-preview", meshSnapshot = key, x = 0.0, y = 0.0, z = 0.0,
        width = EMPTY_VIEW_SIZE, height = EMPTY_VIEW_SIZE, depth = CadSceneGeometry.MIN_SCENE_SIZE,
        red = 0.54, green = 0.62, blue = 0.71, visible = false, mass = 0.0, dynamicBody = false,
        collisionEnabled = false
      };
      return {item: empty, meshes: [key => GeometryData()], activeSketch: null};
    }
    var visible = true;
    final shape = if (overrideShape != null) overrideShape else {
      var feature = historyId == null ? part.document.displayedFeature() : part.featureByBlockId(historyId);
      if (historyId != null && feature is ConstrainedSketchFeature) {
        // The shared sketch editor draws the evolving profile. Only show its supporting geometry.
        visible = feature.support != null;
        feature = feature.support ?? feature;
      }
      feature?.currentShape() ?? throw Exception("Feature has no evaluated shape");
    };
    final scale = part.document.metresPerUnit;
    final center = meshCenter(shape);
    final size = CadSceneGeometry.dimensionsOf(shape, scale);
    final meshes = Map<String, GeometryData>();
    // A guide has no triangles. Its exact sketch curves are drawn by the shared overlay.
    final wire = shape.kind() == CadKit.ShapeKind.Wire;
    if (wire) visible = false;
    meshes.set(key, wire ? GeometryData() : CadSceneGeometry.fromMesh(shape.tessellate(0.00008 / scale, 0.4), shape,
      center, scale));
    final item = SceneObjectData {
      id, label = root.label, type = "cad-preview", meshSnapshot = key,
      x = center[0] * scale, y = center[1] * scale, z = center[2] * scale,
      width = size.width, height = size.height, depth = size.depth,
      red = 0.54, green = 0.62, blue = 0.71, visible, mass = 0.0, dynamicBody = false, collisionEnabled = false
    };
    var activeSketch:Null<PartSketch> = null;
    if (withSketch) {
      for (node in session.sceneTree()) {
        if (node.kind != "constrained" || (preferred != null && preferred != node.id)) continue;
        final solved = solvedFeature(session, node.id);
        if (solved == null) continue;
        activeSketch = PartSketch.fromFeature(node.id, solved, part.part.length_unit, revision);
        break;
      }
    }
    if (preferred != null && activeSketch == null) throw Exception("The active sketch is no longer solved");
    return {item: item, meshes: meshes, activeSketch: activeSketch};
  }

  public private(set) var historyStep:Null<HxonTimelineStep>;
  public private(set) var featureDraft:Null<PartFeatureDraft>;
  /** Optional UI scheduler for off-thread Manifold fast previews & serialized background OCCT commits. */
  @:unobservable public var previewScheduler:Null<Scheduler> = null;
  /** True while the active viewport mesh is rendered from the 60 fps Manifold fast-preview backend. */
  public private(set) var fastPreviewActive:Bool = false;
  /** True while exact OCCT reconciliation is running on the serialized background worker. */
  public private(set) var exactReconciling:Bool = false;
  /** Number of Manifold fast-preview ticks served for this part session (for telemetry & tests). */
  @:unobservable public private(set) var fastPreviewCount:Int = 0;
  /** Number of drag ticks served via zero-reparse `PreparedManifoldGraph` mutation (zero HXON parse). */
  @:unobservable public private(set) var fastTemplateHits:Int = 0;
  /** Number of drafts accelerated via `OP_MESH_INPUT` frozen-parent prefix caching downstream of B-Rep ops. */
  @:unobservable public private(set) var prefixCacheHits:Int = 0;
  /** Number of fast-preview drag ticks that fell back to exact OCCT evaluation. */
  @:unobservable public private(set) var exactFallbackCount:Int = 0;
  @:unobservable final fastWorker = LatestWinsAsyncWorker<Result<FastPreviewMesh, String>>();
  @:unobservable final occtWorker = LatestWinsAsyncWorker<Result<HxonDocumentSession, String>>();
  @:unobservable var cachedTemplate:Null<CachedFastTemplate> = null;
  @:unobservable var cachedSolvedProfiles:Null<Map<String, SolvedSketchProfile>> = null;
  @:unobservable var cachedSolvedProfilesRevision:Int = -1;
  public var lengthDraft:Null<PartLengthDraft> {
    get return featureDraft?.length;
  }
  public var editingFeature:Bool {
    get return recovering || editingSketch || featureDraft != null;
  }
  public private(set) var failedStep:Null<String>;
  public private(set) var affected:Array<String> = [];
  var previewSerial:Int = 0;
  var failedSource:Null<String>;
  /** Why the committed part refused its last edit. Shown whenever there is no newer message. */
  var failureReason:String = "";
  /** The failure set aside while a draft is open. Cancelling the draft brings it back. */
  var heldFailure:Null<PartFailure>;
  public var pickingReference:Bool {
    get return featureDraft?.replacement?.picking == true;
  }

  public function referenceTargets():Array<HxonPickTarget> {
    if (rolledBack || editingSketch || featureDraft?.pending == true || pickingReference) return [];
    if (brokenPicks.length > 0) return brokenPicks;
    if (featureDraft?.replacement != null) return [];
    final id = if (failedSource != null) failedStep else if (editingFeature) null else focusedStep?.id;
    final doc = current.partDocument;
    if (doc == null || id == null) return [];
    final block = doc.blockById(id);
    return block == null ? [] : HxonReferenceRepair.targets(block);
  }

  function showReferenceSource(input:PartReferenceDraft):Void {
    final preview = project(current, revision, {
      withSketch: false,
      serial: ++previewSerial,
      support: input.repair.support
    });
    scene.replacePartGeometry(preview.item, preview.meshes);
    input.index = -1;
    input.picking = true;
    brokenPicks = input.before;
    failedStep = brokenPicks.length == 0 ? null : input.id;
    failedSource = null;
    failureReason = "";
    report("");
  }

  /** Retain the failed upstream edit in the replacement trial. Apply publishes both together. */
  public function beginReferenceRepair(id:String):Bool {
    final target = referenceTargets().find(t -> t.id == id);
    if (target == null) return false;
    final repair = switch HxonReferenceRepair.open(failedSource ?? current.source, target.owner, id,
      HxonDocumentSession.activePartExtensions()) {
        case Ok(value): value;
        case Err(reason): report(reason);
          return false;
      };
    final input = PartReferenceDraft(repair, brokenPicks);
    final kept = featureDraft == null ? currentFailure() : heldFailure;
    try showReferenceSource(input) catch (problem:Exception) {
      repair.close();
      report(problem.message);
      return false;
    }
    releaseDraft();
    heldFailure = kept;
    historyStep = timeline.find(step -> step.id == target.owner);
    focusedStep = historyStep;
    featureDraft = PartFeatureDraft(input);
    scene.partFocusChanged();
    return true;
  }

  public function previewReplacement():Bool {
    final input = featureDraft?.replacement;
    if (input == null || !input.picking || scene.selectedId != objectId) return false;
    input.index = input.repair.edge ? scene.selectedCadEdgeIndex : (scene.pickedFaceInfo()?.index ?? -1);
    return previewFeature();
  }

  public function repickReference():Void {
    final draft = featureDraft;
    final input = draft?.replacement;
    if (draft == null || input == null || input.picking) return;
    showReferenceSource(input);
    draft.validSource = null;
  }

  function clearFastPreviewCache():Void {
    fastWorker.cancel();
    occtWorker.cancel();
    cachedTemplate = null;
    exactReconciling = false;
  }

  function releaseDraft():Void {
    clearFastPreviewCache();
    pickingEdges = false;
    final previous = featureDraft?.replacement;
    previous?.repair?.close();
    featureDraft = null;
  }

  function rememberFailure(source:String):Void {
    failedSource = source;
    brokenPicks = HxonReferenceRepair.broken(source, HxonDocumentSession.activePartExtensions());
  }

  function clearFailure():Void {
    brokenPicks = [];
    failedSource = null;
    failedStep = null;
    failureReason = "";
    affected = [];
    report("");
  }

  function currentFailure():Null<PartFailure> {
    final step = failedStep;
    return step == null ? null : PartFailure(step, failureReason, failedSource, brokenPicks, affected);
  }

  /** A draft reports its own failures. Set the committed part's aside until the draft ends. */
  function holdFailure():Void {
    renameStep = null;
    if (heldFailure == null) heldFailure = currentFailure();
    clearFailure();
  }

  function restoreFailure():Void {
    final held = heldFailure;
    if (held == null) return;
    heldFailure = null;
    failedStep = held.step;
    failureReason = held.reason;
    failedSource = held.source;
    brokenPicks = held.picks;
    affected = held.affected;
  }

  /** Drops a refused edit and its repairs. The committed part never contained it. */
  public function discardFailure():Void {
    if (!editingFeature) clearFailure();
  }

  function markFailure(id:String):Void {
    failedStep = id;
    failureReason = "";
    affected = current.partDocument?.affectedSteps(id) ?? [];
  }

  function failEdit(id:String, reason:String):Void {
    if (failedStep == null) markFailure(id);
    report(describeFailure(reason));
  }

  /** Why the step `id` is marked failed, without its name; null when it is not. */
  public function stepFailure(id:String):Null<String> {
    final picks = brokenPicks.filter(pick -> pick.owner == id);
    if (failedStep != id && picks.length == 0) return null;
    // Recovery reports what to do in general; the picks say what this step lost.
    final reason = if (failedStep != id
      || recovering) "" else if (failureReason == "") sketchMessage else failureReason;
    if (reason != "") {
      final step = timeline.find(step -> step.id == id);
      final prefix = step == null ? "" : step.label + " • ";
      return prefix != "" && reason.startsWith(prefix) ? reason.removePrefix(prefix) : reason;
    }
    return picks.length == 0 ? "This feature could not be rebuilt"
      : "Lost reference: " + picks.map(pick -> pick.label).join(", ");
  }

  function describeFailure(reason:String):String {
    final failed = timeline.find(step -> failedStep == step.id);
    return failed == null ? reason : failed.label + " • " + reason;
  }

  /** Only the mesh is temporary. Keep the live CAD document and undo stack at the committed tip. */
  function showFeature(session:HxonDocumentSession, id:String):Void {
    final preview = project(session, revision, {withSketch: false, historyId: id, serial: ++previewSerial});
    scene.replacePartGeometry(preview.item, preview.meshes);
  }

  public function canEditFeature(step:HxonTimelineStep):Bool
    return !editingFeature && editingBlock(step) == null;

  /** Why the step has no draft to open now, or null when it has one. */
  function editingBlock(step:HxonTimelineStep):Null<String> {
    if (rolledBack) return "Return to the end of history to edit " + step.label;
    if (!step.active) return "Restore " + step.label + " to edit it";
    if (PartSolidDraft.title(step.kind) != "") return null;
    return switch step.kind {
      case "constrained", "extrude", "pad", "pocket", "fillet", "chamfer", "hole": null;
      default: step.label + " has no edit form • change its dimensions in the Inspector";
    };
  }

  /** Opens a step's draft. A step that cannot be edited now says why. */
  public function beginFeature(index:Int):Bool {
    if (editingFeature || index < 0 || index >= timeline.length || current.isDisposed) return false;
    final step = timeline[index];
    final blocked = editingBlock(step);
    if (blocked != null) {
      report(blocked);
      return false;
    }
    if (!focusStep(index)) return false;
    holdFailure();
    try {
      if (step.kind == "constrained") {
        showFeature(current, step.id);
        historyStep = step;
        if (!beginSketch()) {
          cancelFeature();
          return false;
        }
      } else {
        final draft = if (step.kind == "hole") PartFeatureDraft(PartHoleDraft(current, step.id),
          current.source) else if (PartSolidDraft.title(step.kind) != "") PartFeatureDraft(PartSolidDraft(current,
          timeline, step.id, step.kind),
          current.source) else PartFeatureDraft(PartLengthDraft(current, step.id, step.kind), current.source);
        showFeature(current, step.id);
        historyStep = step;
        featureDraft = draft;
      }
      return true;
    } catch (failure:Exception) {
      if (historyStep != null) cancelFeature();
      restoreFailure();
      report(failure.message);
      return false;
    }
  }

  public function previewLength(text:String, reversed:Bool, fast:Bool = false):Bool {
    final length = lengthDraft;
    if (length == null) return false;
    length.setInput(text, reversed);
    return fast ? previewFeatureFast() : previewFeature();
  }

  /** Set final length input and refine exact OCCT preview asynchronously when a UI scheduler is attached. */
  public function previewLengthAsync(text:String, reversed:Bool, ?onDone:(Bool) -> Void):Void {
    final length = lengthDraft;
    if (length == null) {
      if (onDone != null) onDone(false);
      return;
    }
    length.setInput(text, reversed);
    previewFeatureAsync(onDone);
  }

  function solvedProfilesForFastPreview():Map<String, SolvedSketchProfile> {
    if (cachedSolvedProfiles != null && cachedSolvedProfilesRevision == revision)
      return cachedSolvedProfiles;
    final doc = current.partDocument;
    final profiles = doc != null
      ? FeatureGraphLowerer.solvedProfilesFromDocument(doc, 32)
      : Map<String, SolvedSketchProfile>();
    cachedSolvedProfiles = profiles;
    cachedSolvedProfilesRevision = revision;
    return profiles;
  }

  function tryPreparePrefixCache(doc:cadkit.parametric.DocumentHxon, draft:PartFeatureDraft):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length == null || (length.kind != "pad" && length.kind != "pocket")) return null;
    final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
    if (!parsed.ok || !Math.isFinite(parsed.canonical) || parsed.canonical <= 0.0) return null;
    var sketchId:Null<String> = null;
    final block = doc.blockById(length.id);
    if (block != null) {
      final srcField = block.field("source");
      if (srcField != null) {
        sketchId = switch srcField.expression {
          case Text(s): s;
          case Reference(ref): ref;
          default: null;
        };
      }
    }
    if (sketchId == null) sketchId = activeSketch?.id ?? selectedSketch?.id;
    if (sketchId == null) return null;
    final sketchFeat = doc.featureByBlockId(sketchId) as? ConstrainedSketchFeature;
    if (sketchFeat == null || sketchFeat.support == null) return null;
    final parentShape = sketchFeat.support.currentShape();
    if (parentShape == null) return null;
    final solvedProf = FeatureGraphLowerer.profileFromSolvedSketch(sketchFeat, null,
      FastPreviewController.MOVING_CIRCULAR_SEGMENTS);
    if (solvedProf == null) return null;
    var parentMesh:Null<cadkit.Mesh> = null;
    try parentMesh = parentShape.tessellate(0.12, 0.45) catch (_:Exception) return null;
    if (parentMesh == null) return null;
    final isPocket = length.kind == "pocket";
    final prepared = switch PreparedManifoldGraph.forPrefixExtrude(objectId, parentMesh, solvedProf.profile,
      parsed.canonical, isPocket, length.reversed, false) {
        case Ok(p): p;
        case Err(_): return null;
      };
    prefixCacheHits++;
    final lp = solvedProf.profile.plane;
    return CachedFastTemplate({
      draftId: length.id,
      draftKind: length.kind,
      prepared: prepared,
      toolOpIndex: 1,
      isPrefixCache: true,
      symmetric: false,
      planeOrigin: Vector(lp.ox, lp.oy, lp.oz),
      planeNormal: Vector(lp.nx, lp.ny, lp.nz),
      nudge: isPocket ? 0.02 : 0.01
    });
  }

  function tryCacheLoweredTemplate(doc:cadkit.parametric.DocumentHxon, draft:PartFeatureDraft,
      prepared:PreparedManifoldGraph):Null<CachedFastTemplate> {
    final length = draft.length;
    if (length == null || (length.kind != "extrude" && length.kind != "pad" && length.kind != "pocket")) return null;
    final isPadOrPocket = length.kind == "pad" || length.kind == "pocket";
    final toolIdx = isPadOrPocket ? prepared.opIndex(length.id + "__tool") : prepared.opIndex(length.id);
    if (toolIdx < 0 || prepared.ops[toolIdx].get_opcode() != PreparedManifoldGraph.OP_EXTRUDE) return null;
    final ext = doc.featureByBlockId(length.id) as? ExtrudeFeature;
    final symmetric = ext != null && ext.symmetric;
    final nudge = if (length.kind == "pocket") 0.02 else if (length.kind == "pad") 0.01 else 0.0;
    final op = prepared.ops[toolIdx];
    final normVec = op.get_c();
    final normal = Vector(normVec.get_x(), normVec.get_y(), normVec.get_z()).normalized();
    final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
    final amt = parsed.ok && Math.isFinite(parsed.canonical) ? parsed.canonical : Math.abs(op.get_p0());
    final sign = (length.kind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
    final opOrig = op.get_a();
    final opOriginVec = Vector(opOrig.get_x(), opOrig.get_y(), opOrig.get_z());
    final baseOrigin = symmetric
      ? opOriginVec.add(normal.scale(amt * 0.5))
      : opOriginVec.add(normal.scale(sign * nudge));
    return CachedFastTemplate({
      draftId: length.id,
      draftKind: length.kind,
      prepared: prepared,
      toolOpIndex: toolIdx,
      isPrefixCache: false,
      symmetric: symmetric,
      planeOrigin: baseOrigin,
      planeNormal: normal,
      nudge: nudge
    });
  }

  function applyFastPreviewResult(result:Result<FastPreviewMesh, String>, draft:PartFeatureDraft,
      candidateSource:Null<String>):Bool {
    if (featureDraft != draft) return false;
    switch result {
      case Ok(fp):
        final root = current.sceneTree()[0];
        final key = objectId + ":fast:" + revision + ":" + (++previewSerial);
        final built = FastPreviewController.buildScenePreview(objectId, root.label, key, fp,
          scene.sceneObject(objectId),
          spatialkit.LengthUnit.METRES_PER_MM);
        scene.replacePartGeometry(built.item, [key => built.geometry]);
        if (candidateSource != null) draft.validSource = candidateSource;
        else draft.queue(0.0);
        fastPreviewActive = true;
        fastPreviewCount++;
        return true;
      case Err(_):
        fastPreviewActive = false;
        exactFallbackCount++;
        return previewFeature();
    }
  }

  /**
   * 60 fps Manifold live-drag preview for `.part.hxon` feature drafts (`extrude`/`pad`/`pocket`,
   * `revolve`, `hole`, `linearPattern`, `circularPattern`, `boolean`).
   *
   * Uses three layers of acceleration:
   *  1. Zero-reparse `PreparedManifoldGraph` template mutation on drag ticks #2..#N.
   *  2. `OP_MESH_INPUT` frozen-parent prefix caching for pads/pockets downstream of B-Rep ops.
   *  3. Latest-wins off-thread `LatestWinsAsyncWorker` execution when `previewScheduler != null`.
   */
  public function previewFeatureFast():Bool {
    final draft = featureDraft;
    final doc = current.partDocument;
    if (draft == null || doc == null || pickingEdges || draft.replacement != null) return previewFeature();
    if (doc.part.length_unit != "mm") {
      exactFallbackCount++;
      return previewFeature();
    }
    clearFailure();
    occtWorker.cancel();
    exactReconciling = false;

    // 1. Zero-reparse fast path: mutate scalar op slot in-place without rewriting/re-parsing HXON!
    final length = draft.length;
    final tmpl = cachedTemplate;
    if (length != null && tmpl != null && tmpl.draftId == length.id) {
      final parsed = DimensionInput.parse(length.text, ParameterKind.Length, doc.part.length_unit);
      if (parsed.ok && Math.isFinite(parsed.canonical) && parsed.canonical > 0.0) {
        final amt = parsed.canonical;
        final sign = (tmpl.draftKind == "pocket" ? -1.0 : 1.0) * (length.reversed ? -1.0 : 1.0);
        final origin = tmpl.symmetric
          ? tmpl.planeOrigin.add(tmpl.planeNormal.scale(-amt * 0.5))
          : tmpl.planeOrigin.add(tmpl.planeNormal.scale(-sign * tmpl.nudge));
        final height = tmpl.symmetric ? amt : (amt + tmpl.nudge) * sign;
        if (tmpl.prepared.setExtrudeDepth(tmpl.toolOpIndex, height, origin)) {
          fastTemplateHits++;
          final snapshot = tmpl.prepared.clone();
          var syncOk = true;
          fastWorker.submit(previewScheduler,
            () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
            res -> syncOk = applyFastPreviewResult(res, draft, null),
            null, "manifold-preview");
          return syncOk;
        }
      }
    }

    // 2. Cold path: lower graph once into PreparedManifoldGraph (or prefix-cache downstream of B-Rep ops).
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        failEdit(draft.input.id, reason);
        return false;
    };
    var prepared:Null<PreparedManifoldGraph> = null;
    final lowered = switch FeatureGraphLowerer.tryLowerSource(source, solvedProfilesForFastPreview(), draft.input.id) {
      case Ok(l): l;
      case Err(_): null;
    };
    if (lowered != null) {
      if (BlueprintCompiler.prepareLoweredFastPreview(objectId, lowered,
        FastPreviewController.MOVING_CIRCULAR_SEGMENTS, false) is Ok(p)) {
        prepared = p;
        cachedTemplate = tryCacheLoweredTemplate(doc, draft, p);
      }
    } else {
      final prefix = tryPreparePrefixCache(doc, draft);
      if (prefix != null) {
        cachedTemplate = prefix;
        prepared = prefix.prepared;
      }
    }

    if (prepared == null) {
      fastPreviewActive = false;
      exactFallbackCount++;
      return previewFeature();
    }
    final snapshot = prepared.clone();
    var syncOk = true;
    fastWorker.submit(previewScheduler,
      () -> snapshot.execute(FastPreviewController.MOVING_CIRCULAR_SEGMENTS),
      res -> syncOk = applyFastPreviewResult(res, draft, source),
      null, "manifold-preview");
    return syncOk;
  }

  /**
   * Reconcile the open feature draft to exact OCCT B-Rep geometry without blocking the UI thread
   * when `previewScheduler != null`. Keeps displaying the Manifold mesh until OCCT finishes on the
   * serialized background worker, then swaps cleanly on the UI scheduler.
   */
  public function previewFeatureAsync(?onDone:(Bool) -> Void):Void {
    final draft = featureDraft;
    final doc = current.partDocument;
    if (draft == null || doc == null || pickingEdges) {
      if (onDone != null) onDone(false);
      return;
    }
    if (previewScheduler == null) {
      final ok = previewFeature();
      if (onDone != null) onDone(ok);
      return;
    }
    fastWorker.cancel();
    clearFailure();
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        brokenPicks = draft.replacement?.before ?? [];
        failEdit(draft.input.id, reason);
        if (onDone != null) onDone(false);
        return;
    };
    exactReconciling = true;
    occtWorker.submit(previewScheduler,
      () -> try Ok(loadPart(source)) catch (failure:Exception) Err(failure.message),
      outcome -> {
        exactReconciling = false;
        switch outcome {
          case Ok(trial):
            defer trial.dispose();
            if (featureDraft != draft) {
              if (onDone != null) onDone(false);
              return;
            }
            try {
              final solid = draft.solid;
              solid?.validate(trial.partDocument ?? throw Exception("Missing preview"));
              showFeature(trial, draft.input.id);
              draft.validSource = source;
              fastPreviewActive = false;
              if (onDone != null) onDone(true);
            } catch (failure:Exception) {
              failEdit(draft.input.id, failure.message);
              if (onDone != null) onDone(false);
            }
          case Err(reason):
            if (featureDraft == draft) failEdit(draft.input.id, reason);
            if (onDone != null) onDone(false);
        }
      },
        null, "occt-reconcile");
  }

  public function previewFeature():Bool {
    fastWorker.cancel();
    occtWorker.cancel();
    exactReconciling = false;
    fastPreviewActive = false;
    final draft = featureDraft;
    final doc = current.partDocument;
    if (draft == null || doc == null || pickingEdges) return false;
    clearFailure();
    final source = switch draft.candidate(doc) {
      case Ok(value): value;
      case Err(reason):
        brokenPicks = draft.replacement?.before ?? [];
        failEdit(draft.input.id, reason);
        return false;
    };
    try {
      final trial = loadPart(source, markFailure);
      defer trial.dispose();
      final solid = draft.solid;
      solid?.validate(trial.partDocument ?? throw Exception("Missing preview"));
      final replacement = draft.replacement;
      if (replacement == null) {
        showFeature(trial, draft.input.id);
      }
      else {
        final preview = project(trial, revision, {withSketch: false, serial: ++previewSerial});
        scene.replacePartGeometry(preview.item, preview.meshes);
        replacement.picking = false;
      }
      draft.validSource = source;
      return true;
    } catch (failure:Exception) {
      final replacement = draft.replacement;
      if (failedStep != null && replacement == null) rememberFailure(source);
      if (replacement != null) {
        final remaining = HxonReferenceRepair.broken(source, HxonDocumentSession.activePartExtensions());
        if (remaining.find(t -> t.owner == failedStep) != null
          && remaining.find(t -> t.id == replacement.repair.target.id) == null) {
          // Other picks on this same feature can still prevent even a partial preview.
          final shown = showRepairedFeature(source, replacement.id);
          brokenPicks = remaining;
          failedSource = source;
          replacement.picking = false;
          report((shown ? "Feature preview" : "Showing support") + " • " + remaining.length + " remaining");
          return true;
        }
        brokenPicks = replacement.before;
      }
      failEdit(draft.input.id, failure.message);
      return false;
    }
  }

  function showRepairedFeature(source:String, id:String):Bool {
    final part = switch HxonReferenceRepair.preview(source, id, HxonDocumentSession.activePartExtensions()) {
      case Ok(value): value;
      case Err(_): return false;
    };
    defer part.close();
    try {
      final preview = project(current, revision, {withSketch: false, serial: ++previewSerial, support: part});
      scene.replacePartGeometry(preview.item, preview.meshes);
      return true;
    } catch (_:Exception) return false;
  }

  public function applyFeature():Result<Bool, String> {
    final draft = featureDraft;
    if (draft == null) return Err("No feature draft");
    if (draft.pending) previewFeature();
    final source = draft.validSource;
    if (source == null) return Err(sketchMessage);
    final label = if (draft.replacement == null)(if (historyStep == null) "Add " else "Edit ")
      + draft.input.kind else "Replace reference";
    final result = publish(label, source, null, draft.input.id);
    switch result {
      case Ok(false): cancelFeature();
      case Ok(true): clearFailure();
      case Err(reason): failEdit(draft.input.id, reason);
    }
    return result;
  }

  function restoreOutput():Void {
    clearFastPreviewCache();
    fastPreviewActive = false;
    if (historyStep == null && featureDraft == null) return;
    final preview = project(current, revision, {preferred: null, withSketch: false});
    scene.replacePartGeometry(preview.item, preview.meshes);
    historyStep = null;
    releaseDraft();
    clearFailure();
    restoreFailure();
  }

  /** Whether the open draft holds work that closing it would lose. */
  public var hasDraftChanges:Bool {
    get {
      final feature = featureDraft;
      if (feature != null) return feature.pending || feature.validSource != current.source;
      if (!editingSketch) return false;
      // The sketch editor changes in place. Subscribe views to its revision.
      final _ = scene.sketchRevision();
      final controller = scene.sketchControllerRef();
      return controller.editor()?.canUndo() == true
        || (controller.editingDimension() != null && controller.dimensionText() != typedFrom);
    }
  }

  /** What the open draft edits, for prompts. Null when no draft is open. */
  public function draftLabel():Null<String> {
    final sketch = binding;
    final feature = featureDraft;
    if (sketch == null && feature == null) return null;
    final step = sketch == null ? historyStep : timeline.find(item -> item.id == sketch.view.id);
    if (step != null) return step.label;
    return feature == null ? "new sketch" : "new " + feature.input.kind;
  }

  /** Publishes the open draft, including a dimension that is still being typed. */
  public function applyDraft():Result<Bool, String> {
    if (editingSketch) {
      if (!commitDimension()) return Err(scene.sketchControllerRef().dimensionError());
      return applySketch();
    }
    return switch applyFeature() {
      case Err(""): Err("Finish or cancel this edit first");
      case result: result;
    };
  }

  public function cancelFeature():Void {
    if (editingSketch) cancelSketch();
    else restoreOutput();
    if (recovering) resetRecovery();
  }

  public function beginPath(plane:String):Bool return beginPlaneSketch(plane, true);

  /** Draw a closed profile on a principal plane. It needs no solid, so it can start a part. */
  public function beginProfile(plane:String):Bool return beginPlaneSketch(plane, false);

  function beginPlaneSketch(plane:String, openPath:Bool):Bool {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack) return false;
    final frame = switch plane {
      case "XY": cadkit.modeling.Plane.XY();
      case "XZ": cadkit.modeling.Plane.XZ();
      case "YZ": cadkit.modeling.Plane.YZ();
      default: return false;
    };
    final label = openPath ? "Path" : "Sketch";
    final labels = current.sceneTree().map(n -> n.label);
    final alloc = HxonBlockWriter.nextId(doc, "f", labels, label);
    final w = HxonBlockWriter.block("constrained", '$label ${alloc.number}', alloc.id);
    if (openPath) w.bool("open_path", true);
    final block = w.text("plane", plane).build(true);
    final view = PartSketch(alloc.id, cadkit.sketch.ConstrainedSketch(frame), doc.part.length_unit, revision,
      false, openPath:);
    return openDraft(HxonSketchDraft(this, view, block));
  }

  /** Active datum planes authored in this `.part.hxon` document. */
  public function datumPlanes():Array<cadkit.ui.HxonDocumentSession.HxonSceneNode> {
    final doc = current.partDocument;
    if (doc == null) return [];
    return current.sceneTree().filter(node -> node.kind == "datumPlane" && doc.datumPlane(node.id) != null);
  }

  /** Insert an offset datum plane relative to XY/XZ/YZ as one undoable edit. */
  public function addDatumPlane(base:String, offsetMm:Float = 10.0):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack) return Err("Part is not ready for a datum plane");
    if (base != "XY" && base != "XZ" && base != "YZ") return Err("Choose XY, XZ, or YZ as base plane");
    if (!Math.isFinite(offsetMm)) return Err("Offset must be finite");
    final alloc = HxonBlockWriter.nextId(doc, "dp", current.sceneTree().map(n -> n.label), "Plane");
    final block = HxonBlockWriter.block("datumPlane", 'Plane ${alloc.number}', alloc.id)
      .text("mode", "offset").text("base", base).lengthMm("offset", offsetMm).build(true);
    final staged = try doc.hxon.restructure([std.document.StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
    return publish("Add datum plane", staged.source, null, alloc.id);
  }

  /** Insert an offset datum plane parallel to a picked planar face on the current solid. */
  public function addFaceDatumPlane(index:Int, offsetMm:Float = 10.0):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack || index < 0) return Err("Pick a flat face first");
    if (!Math.isFinite(offsetMm)) return Err("Offset must be finite");
    try {
      final output = doc.document.outputFeature();
      final nodes = current.sceneTree();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) return Err("Give the supporting solid a persistent ID first");
      final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
      final alloc = HxonBlockWriter.nextId(doc, "dp", nodes.map(n -> n.label), "Plane");
      final block = HxonBlockWriter.block("datumPlane", 'Plane ${alloc.number}', alloc.id)
        .text("mode", "offset").ref("support", node.id).rawFields(support.fields())
        .lengthMm("offset", offsetMm).build(true);
      final staged = try doc.hxon.restructure([std.document.StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
      return publish("Add offset datum plane", staged.source, null, alloc.id);
    } catch (problem:Exception) {
      report(problem.message);
      return Err(problem.message);
    }
  }

  /** Open a new constrained sketch directly on an authored datum plane. */
  public function beginDatumPlaneSketch(datumId:String, openPath:Bool = false):Bool {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack) return false;
    final frame = doc.datumPlane(datumId);
    if (frame == null) return false;
    final label = openPath ? "Path" : "Sketch";
    final alloc = HxonBlockWriter.nextId(doc, "f", current.sceneTree().map(n -> n.label), label);
    final w = HxonBlockWriter.block("constrained", '$label ${alloc.number}', alloc.id);
    if (openPath) w.bool("open_path", true);
    final block = w.ref("datum_plane", datumId).build(true);
    final view = PartSketch(alloc.id, cadkit.sketch.ConstrainedSketch(frame), doc.part.length_unit, revision,
      false, openPath:);
    return openDraft(HxonSketchDraft(this, view, block));
  }

  /** Whether the current `.part.hxon` output is a sheet-metal solid. */
  public var isSheetPart:Bool {
    get {
      final doc = current.partDocument;
      return doc != null && SheetHxon.sheetFeature(doc) != null;
    }
  }

  /** True when the viewport is displaying the unfolded 3D flat pattern instead of the folded sheet. */
  public private(set) var sheetFlatView:Bool = false;

  /** Developed 2D flat pattern for the active sheet-metal output, or null for solid parts. */
  public function sheetFlatPattern():Null<cadkit.sheetmetal.FlatPattern> {
    final doc = current.partDocument;
    return doc == null ? null : SheetHxon.flatPattern(doc);
  }

  /** Developed bend lines for the bend table and viewport flat overlay. */
  public function sheetBends():ReadonlyArray<cadkit.sheetmetal.FlatBend> {
    final pattern = sheetFlatPattern();
    return pattern == null ? [] : pattern.bends();
  }

  /** Toggle between folded sheet metal and unfolded flat pattern preview without editing source. */
  public function setSheetFlatView(flat:Bool):Bool {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack || !isSheetPart) return false;
    if (sheetFlatView == flat) return true;
    try {
      if (flat) {
        final flatShape = SheetHxon.flatShape(doc);
        if (flatShape == null) return false;
        defer flatShape.close();
        final preview = project(current, revision, {
          withSketch: false,
          serial: ++previewSerial,
          overrideShape: flatShape
        });
        scene.replacePartGeometry(preview.item, preview.meshes);
      } else {
        final preview = project(current, revision, {withSketch: false, serial: ++previewSerial});
        scene.replacePartGeometry(preview.item, preview.meshes);
      }
      sheetFlatView = flat;
      scene.partFocusChanged();
      report("");
      return true;
    } catch (failure:Exception) {
      report(failure.message);
      return false;
    }
  }

  /** Export the unfolded flat pattern of a sheet-metal `.part.hxon` as DXF or SVG text. */
  public function exportSheetFlat(svg:Bool = false):Result<String, String> {
    final doc = current.partDocument;
    if (doc == null || !isSheetPart) return Err("Current part is not a sheet-metal part");
    return try Ok(SheetHxon.exportFlat(doc, svg)) catch (failure:Exception) Err(failure.message);
  }

  public function canAddSheetBase():Bool
    return !editingFeature && !rolledBack && !hasSolid && selectedSketch != null && !selectedSketch.openPath;

  /** Convert the active closed sketch into a `sheetBase` feature in `.part.hxon`. */
  public function addSheetBase(thicknessMm:Float = 2.0, material:String = "steel.mild",
      kFactor:Float = 0.4):Result<Bool, String> {
    final doc = current.partDocument;
    final view = selectedSketch;
    if (doc == null || view == null || !canAddSheetBase()) return Err("Draw a closed profile sketch first");
    if (!Math.isFinite(thicknessMm) || thicknessMm <= 0) return Err("Thickness must be positive");
    final alloc = HxonBlockWriter.nextId(doc, "sh", current.sceneTree().map(n -> n.label), "Sheet Base");
    final block = HxonBlockWriter.block("sheetBase", 'Sheet Base ${alloc.number}', alloc.id)
      .ref("source", view.id).text("material", material).lengthMm("thickness", thicknessMm)
      .float("k_factor", kFactor).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return publish("Add sheet base", source, null, alloc.id);
  }

  public function canAddSheetFlange():Bool
    return !editingFeature && !rolledBack && isSheetPart && !sheetFlatView && scene.selectedId == objectId
      && scene.pickedFaceInfo() != null;

  function pickedSheetEdge():Result<{sourceId:String, ref:cadkit.sheetmetal.SheetEdgeReference}, String> {
    final doc = current.partDocument;
    final pick = scene.pickedFaceInfo();
    if (doc == null || pick == null || !isSheetPart || sheetFlatView)
      return Err("Pick a straight wall-side face on the folded sheet");
    final sheet = SheetHxon.sheetFeature(doc);
    if (sheet == null) return Err("Current part has no sheet-metal output");
    final nodes = current.sceneTree();
    final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == sheet);
    if (node == null) return Err("Give the sheet output feature a persistent ID first");
    final shape = doc.result();
    if (pick.index < 0 || pick.index >= shape.subshapeCount(CadKit.ShapeKind.Face))
      return Err("Picked face is out of range");
    final face = shape.subshape(CadKit.ShapeKind.Face, pick.index);
    defer face.close();
    return try Ok({sourceId: node.id, ref: cadkit.sheetmetal.SheetEdgeReference.fromFace(sheet.sheet(), face)})
      catch (failure:Exception) Err(failure.message);
  }

  /** Append a `sheetFlange` on the picked straight wall-side face. */
  public function addSheetFlange(lengthMm:Float = 25.0, angleDeg:Float = 90.0,
      radiusMm:Float = 2.0):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || !canAddSheetFlange()) return Err("Pick a straight wall-side face on the folded sheet");
    final picked = switch pickedSheetEdge() {
      case Ok(v): v;
      case Err(reason): report(reason);
        return Err(reason);
    };
    final alloc = HxonBlockWriter.nextId(doc, "fl", current.sceneTree().map(n -> n.label), "Flange");
    final block = HxonBlockWriter.block("sheetFlange", 'Flange ${alloc.number}', alloc.id)
      .ref("source", picked.sourceId).int("wall", picked.ref.wall).text("edge_id", picked.ref.identity)
      .lengthMm("length", lengthMm).angleDeg("angle", angleDeg).lengthMm("radius", radiusMm).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return publish("Add sheet flange", source, null, alloc.id);
  }

  /** Append a `sheetHem` on the picked straight wall-side face. */
  public function addSheetHem(lengthMm:Float = 8.0, gapMm:Float = 1.0, type:String = "open"):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || !canAddSheetFlange()) return Err("Pick a straight wall-side face on the folded sheet");
    final picked = switch pickedSheetEdge() {
      case Ok(v): v;
      case Err(reason): report(reason);
        return Err(reason);
    };
    final alloc = HxonBlockWriter.nextId(doc, "hm", current.sceneTree().map(n -> n.label), "Hem");
    final block = HxonBlockWriter.block("sheetHem", 'Hem ${alloc.number}', alloc.id)
      .ref("source", picked.sourceId).int("wall", picked.ref.wall).text("edge_id", picked.ref.identity)
      .text("type", type).lengthMm("length", lengthMm).lengthMm("gap", gapMm).build(true);
    final source = try appendOutput(doc, alloc.id, block);
    return publish("Add sheet hem", source, null, alloc.id);
  }

  public function beginFaceSketch(index:Int):Bool {
    final doc = current.partDocument;
    if (doc == null || rolledBack || editingFeature || index < 0) return false;
    try {
      final output = doc.document.outputFeature();
      final node = current.sceneTree().find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final support = HxonFaceSupport(doc, index, FaceWorkplane.xForNormal);
      final alloc = HxonBlockWriter.nextId(doc, "f", current.sceneTree().map(n -> n.label), "Face sketch");
      final block = HxonBlockWriter.block("constrained", 'Face sketch ${alloc.number}', alloc.id)
        .ref("support", node.id).rawFields(support.fields()).build(true);
      final view = PartSketch(alloc.id, cadkit.sketch.ConstrainedSketch(support.plane), doc.part.length_unit,
        revision, true);
      return openDraft(HxonSketchDraft(this, view, block, node.id));
    } catch (problem:Exception) {
      report(problem.message);
      return false;
    }
  }

  /** Opens the active sketch at its own step of the history, as a double click on that step does. */
  public function editActiveSketch():Bool {
    final sketch = activeSketch;
    return sketch != null && beginFeature(timeline.map(step -> step.id).indexOf(sketch.id));
  }

  public function beginSketch():Bool {
    final view = activeSketch;
    if (view == null || view.revision != revision) return false;
    if (binding != null) return true;
    return openDraft(HxonSketchDraft(this, view));
  }

  function openDraft(next:HxonSketchDraft):Bool {
    if (sheetFlatView) setSheetFlatView(false);
    holdFailure();
    if (scene.partEdgeSegments != null) scene.partFocusChanged();
    final space = next.view.space;
    scene.sketchControllerRef().open(next.draft, () -> space);
    binding = next;
    report("");
    return true;
  }

  /** The text a dimension showed when typing began. */
  @:unobservable var typedFrom:String = "";
  /** The draft was opened only to type over one dimension, so finishing the number finishes the draft. */
  var dimensionOnly:Bool = false;
  public var editingOnlyDimension:Bool {
    get return editingSketch && dimensionOnly && scene.sketchControllerRef().editingDimension() != null;
  }

  public function beginDimension(id:String):Bool {
    final view = activeSketch;
    if (view == null) return false;
    final node = current.sceneNode(id);
    if (node != null) {
      final field = cadkit.parametric.HxonSketch.dimensionField(node.kind);
      if (node.parentId != view.id || field == null) return false;
      if (current.isReferenceDimension(id)) {
        report("Reference dimensions are measured");
        return false;
      }
      if (current.inspectorRow(id, field)?.isEditableLiteral != true) {
        report(current.drivenDimensionProblem());
        return false;
      }
    } else if (binding == null) return false;
    report("");
    final idle = binding == null;
    if (!beginSketch()) return false;
    if (!scene.sketchControllerRef().beginDimensionEdit(id)) {
      if (idle) cancelSketch();
      return false;
    }
    dimensionOnly = idle;
    typedFrom = scene.sketchControllerRef().dimensionText();
    return true;
  }

  /** Enters the number being typed, if any. False leaves it open with the reason in `sketchDimensionError`. */
  function commitDimension():Bool {
    final controller = scene.sketchControllerRef();
    if (controller.editingDimension() == null) return true;
    if (controller.dimensionText() == typedFrom) scene.sketchKey("Escape");
    else scene.sketchKey("Enter");
    return controller.editingDimension() == null;
  }

  /** Ends a draft opened to type over one dimension. A refused number or rebuild keeps it open. */
  public function finishDimension(apply:Bool):Void {
    if (!editingOnlyDimension) return;
    if (!apply) cancelSketch();
    else if (commitDimension()) _ = applySketch();
  }

  public function cancelSketch():Void {
    if (binding == null) return;
    scene.sketchControllerRef().close();
    binding = null;
    dimensionOnly = false;
    clearFailure();
    restoreOutput();
    restoreFailure();
  }

  public function applySketch():Result<Bool, String> {
    final pending = binding;
    if (pending == null) return Err("No sketch draft");
    clearFailure();
    final result = switch pending.patch(this) {
      case Ok(patch): publish(if (creatingSketch)(if (pending.view.openPath) "Sketch path" else if (pending.view
        .onOutput) "Sketch on face" else "Sketch profile") else "Edit sketch", patch.source, patch);
      case Err(reason): Err(reason);
    };
    switch result {
      case Ok(_): cancelSketch();
      case Err(reason): failEdit(pending.view.id, reason);
        final refused = scene.onSketchRefused;
        if (refused != null) refused(sketchMessage);
    }
    return result;
  }

  public function editDimension(sketchId:String, id:String, text:String, expected:Int):Result<Bool, String> {
    if (expected != revision) return Err("The part changed while editing");
    final value = try current.sketchDimensionEdit(sketchId, id, text, current.revision);
    return edit(id, value.field, value.value, expected);
  }

  public function edit(id:String, field:String, value:Value, expected:Int):Result<Bool, String> {
    if (rolledBack) return Err("Return to the end of history to edit");
    if (editingFeature) return Err("Apply or cancel feature edits first");
    if (expected != revision || current.isDisposed) return Err("The part changed while editing");
    if (current.isReferenceDimension(id)) return Err("Reference dimensions are measured");
    final row = current.inspectorRow(id, field);
    if (row == null || !row.isEditableLiteral) return Err(current.drivenDimensionProblem());
    final part = current.partDocument;
    if (part == null) return Err("Missing part");
    if (field == "angle" && part.blockById(id)?.kind == "revolve") {
      switch value {
        case Number(amount, _) if (!PartSolidDraft.validAngle(amount)): return Err("Choose a nonzero angle up to 360°");
        default:
      }
    }
    final after = (try part.hxon.editField(id, field, value)).source;
    return publish("Edit part " + field, after);
  }

  /** Whether the part shows a solid, rather than nothing or only sketches. */
  public var hasSolid:Bool {
    get {
      final doc = current.partDocument;
      return doc != null && doc.document.outputFeatureOrNull()?.currentShape()?.hasSolidBoundary() == true;
    }
  }

  @:unobservable var checkedFace:Int = -1;
  @:unobservable var checkedRevision:Int = -1;
  @:unobservable var checkedFlat:Bool = false;
  /** Whether the picked face of the finished solid can carry a sketch, hole, shell or draft: only a flat one can. */
  public var flatFacePicked:Bool {
    get {
      final index = scene.pickedFaceInfo()?.index ?? -1;
      final doc = current.partDocument;
      if (index < 0 || doc == null || editingFeature || rolledBack || !hasSolid) return false;
      if (checkedFace != index || checkedRevision != revision) {
        final shape = doc.result();
        checkedFlat = false;
        if (index < shape.subshapeCount(CadKit.ShapeKind.Face)) {
          final face = shape.subshape(CadKit.ShapeKind.Face, index);
          defer face.close();
          checkedFlat = face.surfaceKind() == CadKit.SurfaceKind.Plane;
        }
        checkedFace = index;
        checkedRevision = revision;
      }
      return checkedFlat;
    }
  }

  /**
   * Why the active sketch cannot be padded or pocketed now, or null when it can. A pad or pocket needs a profile on
   * the current solid. Without a solid, a pad makes the first one.
   */
  public function extrusionBlock(operation:String):Null<String> {
    if (rolledBack) return "Return to the end of history to edit";
    if (editingFeature) return "Finish the current edit before extruding";
    final view = selectedSketch;
    if (view == null) return "Draw a closed sketch first";
    if (view.openPath) return "The active sketch is an open path • choose a closed one";
    if (view.onOutput) return null;
    if (hasSolid) return "Choose a sketch on the current solid, or pick a flat face and use Sketch on face";
    return operation == "pocket" ? "A pocket needs a solid to cut" : null;
  }

  /** Opens a pad or pocket of the active sketch as a draft with a preview. */
  public function beginExtrusion(operation:String):Bool {
    final blocked = extrusionBlock(operation);
    final view = selectedSketch;
    final doc = current.partDocument;
    if (blocked != null || view == null || doc == null || view.revision != revision) {
      report(blocked ?? "Choose a sketch on the current solid");
      return false;
    }
    try {
      final original:cadkit.parametric.DocumentHxon = doc;
      final feature = newExtrusion(original, view, operation);
      final draft = PartLengthDraft(current, feature.id, operation,
        amount -> appendOutput(original, feature.id, feature.block(amount)));
      draft.setInput(EXTRUSION_DEPTH, false);
      focusStep(-1);
      holdFailure();
      featureDraft = PartFeatureDraft(draft);
      previewFeature();
      return true;
    } catch (problem:Exception) {
      report(problem.message);
      return false;
    }
  }

  /** Adds a pad or pocket of the active sketch at once, without a draft. */
  public function extrudeSketch(operation:String, text:String):Result<Bool, String> {
    final result = addExtrusion(operation, text);
    switch result {
      case Ok(_): report("");
      case Err(reason): report(reason);
    }
    return result;
  }

  function addExtrusion(operation:String, text:String):Result<Bool, String> {
    if (operation != "pad" && operation != "pocket") return Err("Unknown extrusion operation");
    final blocked = extrusionBlock(operation);
    if (blocked != null) return Err(blocked);
    final view = selectedSketch;
    final doc = current.partDocument;
    if (doc == null || view == null || view.revision != revision) return Err("Choose a sketch on the current solid");
    final depth = DimensionInput.parse(text, cadkit.parametric.ParameterKind.Length,
      doc.part.length_unit);
    if (!depth.ok || depth.name != null || !Math.isFinite(depth.canonical) || depth.canonical <= 0)
      return Err("Enter a positive extrusion depth");
    final feature = newExtrusion(doc, view, operation);
    final source = try appendOutput(doc, feature.id, feature.block(depth.canonical));
    return publish((operation == "pad" ? "Pad" : "Pocket") + " sketch", source);
  }

  /** The ID of a new pad or pocket of `view`, and its HXON block for a depth in millimetres. */
  function newExtrusion(doc:cadkit.parametric.DocumentHxon, view:PartSketch,
      operation:String):{
        id:String,
        block:(Float) -> String
      } {
    final label = operation == "pad" ? "Pad" : "Pocket";
    final alloc = HxonBlockWriter.nextId(doc, "b", current.sceneTree().map(n -> n.label), label);
    final id = alloc.id;
    final name = label + " " + alloc.number;
    // A profile on a face extrudes along that face. A first solid states its plane's normal, without negative zeros.
    final normal = view.sketch.plane.normal;
    final profile = view.id;
    return {id: id,
      block: amount -> {
        final w = HxonBlockWriter.block("extrude", name, id).ref("source", profile);
        if (view.onOutput) w.text("operation", operation);
        else w.listFloats("direction", [normal.x, normal.y, normal.z]);
        return w.lengthMm("amount", amount).build();
      }
    };
  }

  static function appendOutput(doc:cadkit.parametric.DocumentHxon, id:String, block:String):Result<String, String> {
    var staged = try doc.hxon.restructure([std.document.StructureEdit.Insert(doc.hxon.document.roots[0], block)]);
    final output = staged.document.roots[0].field("output");
    if (output != null) {
      switch output.expression {
        case Text(_), Reference(_): staged = try staged.edit([{field: output, value: Value.Text(id)}]);
        default: return Err("Edit the part output expression before adding a feature");
      }
    }
    return Ok(staged.source);
  }

  /** Convert the hit from the centred viewport mesh into CadKit's hole workplane. */
  public function beginHole():Bool {
    final doc = current.partDocument;
    final pick = scene.pickedFaceInfo();
    final point = pick?.pointMm;
    if (doc == null || editingFeature || rolledBack || pick == null || point == null
      || scene.selectedId != objectId) {
      return false;
    }
    try {
      final shape = doc.result();
      final support = HxonFaceSupport(doc, pick.index, cadkit.parametric.DocumentHxon.holeXDirection);
      final mm = doc.document.metresPerUnit * 1000;
      final center = meshCenter(shape);
      final local = support.plane.toLocal(Vector(center[0] + point[0] / mm, center[1] + point[1] / mm,
        center[2] + point[2] / mm));
      final nodes = current.sceneTree();
      final output = doc.document.outputFeature();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final alloc = HxonBlockWriter.nextId(doc, "b", nodes.map(n -> n.label), "Hole");
      final id = alloc.id;
      final number = alloc.number;
      final target = node.id;
      final original:cadkit.parametric.DocumentHxon = doc;
      final attachment = support.fields();
      final hole = PartHoleDraft(current, id, fields -> {
        final block = HxonBlockWriter.block("hole", 'Hole $number', id)
          .ref("target", target).rawFields(attachment).rawFields(fields).build();
        return appendOutput(original, id, block);
      }, (local.x * mm).roundTo(3), (local.y * mm).roundTo(3));
      focusStep(-1);
      holdFailure();
      featureDraft = PartFeatureDraft(hole);
      previewFeature();
      return true;
    } catch (problem:Exception) {
      report(problem.message);
      return false;
    }
  }

  public function hasSweepEdge():Bool return scene.selectedId == objectId && scene.partEdgeSelection().length == 1;

  public function canAddSolid(kind:String):Bool {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack || PartSolidDraft.title(kind) == "") return false;
    if (PartSolidDraft.needsFace(kind)) return scene.selectedId == objectId && flatFacePicked;
    if (kind == "sweep" && !hasSweepEdge() && PartSolidDraft.inputs(doc, timeline, "guide").length < 2) return false;
    final pair = kind == "boolean" || kind == "loft";
    return PartSolidDraft.inputs(doc, timeline, kind).length >= (pair ? 2 : 1);
  }

  public function beginSolid(kind:String):Bool {
    if (!canAddSolid(kind)) return false;
    try {
      final doc = current.partDocument ?? throw Exception("Missing part");
      final label = PartSolidDraft.title(kind);
      final alloc = HxonBlockWriter.nextId(doc, "b", timeline.map(step -> step.label), label);
      final id = alloc.id;
      final number = alloc.number;
      final preferred = focusedStep?.id ?? (if (kind == "revolve" || kind == "sweep") activeSketch?.id else null);
      var attachment = "";
      var support:Null<HxonFaceSupport> = null;
      var edgeSource:Null<HxonTimelineStep> = null;
      if (kind == "sweep" && hasSweepEdge()) {
        final output = doc.document.outputFeature();
        final source = timeline.find(step -> doc.featureByBlockId(step.id) == output)
          ?? throw Exception("Assign a persistent ID to the path solid first");
        edgeSource = source;
        final shape = doc.result();
        final edge = shape.subshape(CadKit.ShapeKind.Edge, scene.partEdgeSelection()[0]);
        defer edge.close();
        attachment = 'path = "${source.id}" ${cadkit.parametric.HxonEdgeSelector.fields(shape, edge)} ';
      } else if (PartSolidDraft.needsFace(kind)) {
        final output = doc.document.outputFeature();
        final source = timeline.find(step -> doc.featureByBlockId(step.id) == output)
          ?? throw Exception("Assign a persistent ID to the supporting solid first");
        support = HxonFaceSupport(doc, scene.pickedFaceInfo()?.index ?? -1, FaceWorkplane.xForNormal);
        attachment = 'source = "${source.id}" ${support.fields()} ';
      }
      final input = PartSolidDraft(current, timeline, id, kind, {
        create: fields -> appendOutput(doc, id,
          HxonBlockWriter.block(kind, '$label $number', id).rawFields(attachment).rawFields(fields).build()),
        preferred: preferred,
        support: support,
        edgeSource: edgeSource
      });
      focusStep(-1);
      holdFailure();
      featureDraft = PartFeatureDraft(input);
      previewFeature();
      return true;
    } catch (problem:Exception) {
      report(problem.message);
      return false;
    }
  }

  public private(set) var pickingEdges:Bool = false;

  public function editEdges():Bool {
    final draft = featureDraft;
    final picks = draft?.length?.picks;
    if (draft == null || picks == null || pickingEdges) return false;
    if (draft.pending) previewFeature();
    showFeature(current, picks.producer);
    scene.showPartEdges(objectId, picks.indices);
    draft.validSource = null;
    pickingEdges = true;
    clearFailure();
    return true;
  }

  public function previewEdges():Bool {
    final picks = featureDraft?.length?.picks;
    if (!pickingEdges || picks == null) return false;
    try picks.select(scene.partEdgeSelection()) catch (problem:Exception) {
      report(problem.message);
      return false;
    }
    pickingEdges = false;
    return previewFeature();
  }

  public function beginEdgeFeature(kind:String, index:Int):Bool return beginEdgeSet(kind, [index]);

  public function beginEdgeSet(kind:String, indices:Array<Int>):Bool {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack || indices.length == 0
      || (kind != "fillet" && kind != "chamfer")) {
      return false;
    }
    try {
      final output = doc.document.outputFeature();
      final nodes = current.sceneTree();
      final node = nodes.find(n -> n.hasExplicitId && doc.featureByBlockId(n.id) == output);
      if (node == null) throw Exception("Give the supporting solid a persistent ID first");
      final picks = cadkit.parametric.HxonEdgePicks(doc, node.id, []);
      picks.select(indices);
      final label = kind == "fillet" ? "Fillet" : "Chamfer";
      final field = kind == "fillet" ? "radius" : "distance";
      final alloc = HxonBlockWriter.nextId(doc, "b", nodes.map(n -> n.label), label);
      final id = alloc.id;
      final number = alloc.number;
      final sourceId = node.id;
      final original:cadkit.parametric.DocumentHxon = doc;
      final draft = PartLengthDraft(current, id, kind, amount -> {
        final block = HxonBlockWriter.block(kind, '$label $number', id)
          .ref("source", sourceId).lengthMm(field, amount).rawFields(picks.source()).build();
        return appendOutput(original, id, block);
      }, picks);
      focusStep(-1);
      holdFailure();
      featureDraft = PartFeatureDraft(draft);
      previewFeature();
      return true;
    } catch (problem:Exception) {
      report(problem.message);
      return false;
    }
  }

  public function toggleStep(id:String, expected:Int):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || revision != expected || editingFeature
      || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final step = timeline.find(item -> item.id == id);
    if (step == null) return Err("Unknown feature");
    final source = try doc.toggleSource(id);
    return publish((step.active ? "Suppress " : "Restore ") + step.label, source, null, id);
  }

  /** Removes a step nothing else uses, as one undoable edit. Otherwise says which steps still need it. */
  public function deleteStep(id:String, expected:Int):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || revision != expected || editingFeature
      || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final step = timeline.find(item -> item.id == id);
    if (step == null) return Err("Unknown feature");
    final source = try doc.deleteSource(id);
    return publish("Delete " + step.label, source, null, id);
  }

  /** The feature whose name is being typed. It lasts only while that feature stays selected. */
  var renameStep:Null<HxonTimelineStep>;
  @:unobservable public var renameText:String = "";
  @:unobservable var renameFocus:Bool = false;
  public var renaming:Bool {
    get return renameStep != null && renameStep == focusedStep && !editingFeature && !rolledBack;
  }

  /** Starts typing a new name for the selected feature. */
  public function beginRename():Void {
    final step = focusedStep;
    if (step == null || editingFeature || rolledBack) return;
    if (failedStep == null) report("");
    renameText = step.label;
    renameFocus = true;
    renameStep = step;
  }

  /** True once after `beginRename`, for the name field to take the keyboard. */
  public function takeRenameFocus():Bool {
    final wanted = renameFocus;
    renameFocus = false;
    return wanted;
  }

  public function cancelRename():Void {
    renameStep = null;
    if (failedStep == null) report("");
  }

  /** Applies the typed name. A refused one stays open with its reason. */
  public function finishRename():Void {
    final step = renameStep;
    if (step == null || !renaming) return;
    switch renameFeature(step.id, renameText, revision) {
      case Ok(_): cancelRename();
      case Err(reason): report(reason);
    }
  }

  /** Renames a feature as one undoable edit. */
  public function renameFeature(id:String, name:String, expected:Int):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || revision != expected || editingFeature
      || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final step = timeline.find(item -> item.id == id);
    if (step == null) return Err("Unknown feature");
    final source = try doc.renameSource(id, name);
    // The order is unchanged. Giving it keeps a renamed sketch active.
    return publish("Rename " + step.label, source, null, id, timeline.map(item -> item.id));
  }

  @:unobservable var blocksFor:String = "";
  @:unobservable var moveBlocks:Array<Null<String>> = [];
  /** Why the step cannot move one place earlier (-1) or later (1), or null when it can. */
  public function moveBlock(id:String, direction:Int):Null<String> {
    final doc = current.partDocument;
    if (doc == null || editingFeature || rolledBack) return "Part history is read only";
    final key = revision + ":" + id;
    if (blocksFor != key) {
      moveBlocks = doc.moveTargets(id);
      blocksFor = key;
    }
    final to = timeline.map(step -> step.id).indexOf(id) + direction;
    if (to < 0) return "This is the first step";
    if (to >= timeline.length) return "This is the last step";
    return moveBlocks[to];
  }

  public function moveStep(id:String, direction:Int, expected:Int):Result<Bool, String> {
    if (direction != -1 && direction != 1) return Err("Choose an adjacent step");
    return moveStepTo(id, timeline.map(step -> step.id).indexOf(id) + direction, expected);
  }

  public function moveStepTo(id:String, destination:Int, expected:Int):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || revision != expected || editingFeature
      || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final edit = try doc.moveSource(id, destination);
    return publish("Move feature", edit.source, null, id, edit.order);
  }

  /** Apply a validated source-level interface edit (e.g. `PartComponent.setInterface`) as one undoable edit. */
  public function applySource(label:String, after:String):Result<Bool, String> {
    if (rolledBack) return Err("Return to the end of history to edit");
    if (editingFeature) return Err("Apply or cancel feature edits first");
    if (current.isDisposed) return Err("Part is closed");
    return publish(label, after);
  }

  function publish(label:String, after:String, ?preview:HxonSketchPatch, ?focus:String,
      ?order:Array<String>):Result<Bool, String> {
    final before = current.source;
    if (before == after) return Ok(false);
    try {
      final beforeIssues = recovery.copy();
      final beforeId = selectedSketch?.id;
      final preferred = activeSketch?.id ?? beforeId;
      final afterId = preferred == focus && focus != null && order == null ? null : preferred;
      final accepted = edits.apply(label, () -> {
        install(after, afterId, preview, order);
        if (focus != null) focusedStep = timeline.find(step -> focus == step.id);
        scene.partFocusChanged();
        order = null;
        preview = null; // Undo history retains source snapshots only.
      }, () -> {
        install(before, beforeId, null, null, beforeIssues);
        scene.partFocusChanged();
      },
        before.byteLength() + after.byteLength());
      return accepted ? Ok(true) : Err("Part edit exceeds the undo history budget");
    } catch (failure:Exception) {
      if (!editingFeature && failedStep != null && failureReason == "")
        failureReason = describeFailure(failure.message);
      return Err(failure.message);
    }
  }

  function install(source:String, preferred:Null<String>, ?patch:HxonSketchPatch, ?order:Array<String>,
      ?issues:Array<HxonPickTarget>):Void {
    final partial = issues != null && issues.length > 0;
    final next = issues != null && partial ? openSupport(source, issues) : loadPart(source, id -> {
      markFailure(id);
      if (patch == null && order == null && featureDraft?.replacement == null) rememberFailure(source);
    });
    try {
      if (patch != null) {
        final view = activeSketch ?? throw Exception("Missing active sketch");
        final actual = solvedFeature(next, view.id)?.solvedSketch();
        if (actual == null
          || !patch.matches(actual)) {
          throw Exception("The saved sketch would differ from the preview");
        }
      }
      final preview = project(next, revision + 1, {preferred: preferred, withSketch: !partial});
      final candidate = next.partDocument ?? throw Exception("Missing part");
      final steps = candidate.timeline();
      if (order != null) {
        if (steps.length != order.length) throw Exception("Feature count changed");
        for (i in 0...steps.length) {
          if (steps[i].id != order[i]) throw Exception("Dependencies require a different evaluation order");
        }
        final previous = current.partDocument ?? throw Exception("Missing part");
        final output = previous.document.outputFeature();
        for (step in timeline) {
          if (previous.featureByBlockId(step.id) == output
            && candidate.featureByBlockId(step.id) != candidate.document.outputFeature()) {
            throw Exception("Set an explicit output before changing the final solid");
          }
        }
      }
      final nextFaces = candidate.faceIndex();
      scene.replacePartGeometry(preview.item, preview.meshes);
      fastPreviewActive = false;
      sheetFlatView = false;
      faces = nextFaces;
      historyStep = null;
      renameStep = null;
      releaseDraft();
      heldFailure = null;
      clearFailure();
      timeline = steps;
      shownIndex = steps.length - 1;
      focusedStep = null;
      selectedSketch = preview.activeSketch;
    } catch (failure:Exception) {
      next.dispose();
      throw failure;
    }
    final previous = current;
    current = next;
    recovery = [];
    if (issues != null && partial) enterRecovery(issues);
    revision++;
    previous.dispose();
  }

  public function close():Void {
    fastWorker.cancel();
    occtWorker.cancel();
    historyStep = null;
    releaseDraft();
    cancelSketch();
    current.dispose();
  }
}
