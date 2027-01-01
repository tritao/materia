package materia.cad.ui;

import haxeon.ui.hxon.HxonCodeState;
import std.schema.HxonSourceLinks;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import app.core.editor.ProjectEditCoordinator;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.cad.parametric.DocumentHxon.HxonFaceIndex;
import materia.cad.parametric.DocumentHxon.HxonTimelineStep;
import materia.cad.parametric.HxonReferenceRepair;
import materia.cad.parametric.HxonReferenceRepair.HxonPickTarget;
import materia.cad.parametric.HxonSketchPatch;
import materia.cad.scene.PartSketch;
import materia.cad.sheetmetal.FlatBend;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.ui.HxonDocumentSession.HxonSceneNode;
import materia.cad.ui.HxonPartAuthoring.PickedCylinderInfo;
import materia.cad.ui.HxonPartDraftSupport.PartFailure;
import materia.cad.ui.MechanicalDrawingSession.DrawingSceneSource;
import materia.cad.ui.SheetBendOverlayLayer.SheetBendOverlaySource;
import materia.cad.ui.SheetMetalAuthoring.SheetBendRow;
import app.core.ui.ScenePartDocument;
import haxeon.ui.editing.EditorDocument;
import materia.scene.GeometryData;
import materia.project.scene.SceneObjectData;
import std.async.Scheduler;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** Minimal CAD part scene capability implemented directly by `app.ui.EditorScene`. */
interface CadPartSceneSurface extends SceneSurface, DrawingSceneSource, SheetBendOverlaySource {
  public var partEdgeSegments:Null<Array<Array<Float>>> {
    get;
  }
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

/** Source snapshots belong to the desktop undo stack. A projection owns only the live CAD resources. */
class HxonPartProject implements ScenePartDocument implements std.Observable {
  /** Typed scene extension key storing the open `.part.hxon` project on `SceneSurface.extensions`. */
  public static final SCENE_KEY = ExtensionKey<HxonPartProject>("cad.hxon-part-project",
    raw -> raw as? HxonPartProject);

  /** A part with no features. Its first sketch and pad are drawn in the editor. */
  public static inline final EMPTY_SOURCE:String = 'part "Part" #a0 {\n}\n';

  public private(set) var revision:Int = 0;
  public private(set) var timeline:Array<HxonTimelineStep>;
  public private(set) var shownIndex:Int;
  public private(set) var focusedStep:Null<HxonTimelineStep>;
  /** Currently selected `datumPlane` block `#id` (for datum-plane contextual direct modeling). */
  public private(set) var selectedDatumPlaneId:Null<String> = null;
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

  internal var selectedSketch:Null<PartSketch>;
  var historyPath:Null<PartSketch>;
  public var overlaySketch:Null<PartSketch> {
    get return if (rolledBack) historyPath else if (scene.partEdgeSegments == null
      && (focusedStep == null || focusedStep?.id == activeSketch?.id)) activeSketch else null;
  }
  public var activeSketch:Null<PartSketch> {
    get return (rolledBack || featureDraft != null) ? null : (binding?.view ?? selectedSketch);
  }
  public var creatingSketch:Bool {
    get return binding?.newBlock != null;
  }
  final edits:ProjectEditCoordinator;
  internal var binding:Null<HxonSketchDraft>;
  public var editingSketch:Bool {
    get return binding != null;
  }
  var feedback:String = "";
  var feedbackRevision:Int = -1;
  public var sketchMessage:String {
    get {
      final latest = feedbackRevision == scene.sketchRevision() ? feedback : "";
      return latest == "" ? failureReason : latest;
    }
  }

  // A recoverable file has an authored history but no valid output. Only its support is evaluated.
  internal var recovery:Array<HxonPickTarget> = [];
  public var recovering:Bool {
    get return recovery.length > 0;
  }
  public private(set) var brokenPicks:Array<HxonPickTarget> = [];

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
  /** Number of fast previews that reused ops of the one before in the `ManifoldPreviewSession`. */
  @:unobservable public private(set) var fastTemplateHits:Int = 0;
  /** Number of drafts previewed as their own ops on a mesh of the solid they work on. */
  @:unobservable public private(set) var prefixCacheHits:Int = 0;
  /** Number of fast-preview drag ticks that fell back to exact OCCT evaluation. */
  @:unobservable public private(set) var exactFallbackCount:Int = 0;
  @:unobservable internal final fastPreview = HxonPartFastPreview();

  public var lengthDraft:Null<PartLengthDraft> {
    get return featureDraft?.length;
  }
  public var splitDraft:Null<PartSplitDraft> {
    get return featureDraft?.split;
  }
  public var threadDraft:Null<PartThreadDraft> {
    get return featureDraft?.thread;
  }
  public var sheetFlangeDraft:Null<SheetFlangeDraft> {
    get return featureDraft?.sheetFlange;
  }
  public var mirrorDraft:Null<PartMirrorDraft> {
    get return featureDraft?.mirror;
  }
  public var ribDraft:Null<PartRibDraft> {
    get return featureDraft?.rib;
  }
  public var sheetJogDraft:Null<SheetJogDraft> {
    get return featureDraft?.sheetJog;
  }
  public var sheetHemDraft:Null<SheetHemDraft> {
    get return featureDraft?.sheetHem;
  }
  public var sheetCornerDraft:Null<SheetCornerReliefDraft> {
    get return featureDraft?.sheetCorner;
  }
  public var pushPullDraft:Null<PartPushPullDraft> {
    get return featureDraft?.pushPull;
  }
  public var embossDraft:Null<PartEmbossDraft> {
    get return featureDraft?.emboss;
  }
  public var faceOffsetDraft:Null<PartFaceOffsetDraft> {
    get return featureDraft?.faceOffset;
  }
  public var editingFeature:Bool {
    get return recovering || editingSketch || featureDraft != null;
  }
  public private(set) var failedStep:Null<String>;
  public private(set) var affected:Array<String> = [];
  var previewSerial:Int = 0;
  internal var failedSource:Null<String>;
  /** Why the committed part refused its last edit. Shown whenever there is no newer message. */
  internal var failureReason:String = "";
  /** The failure set aside while a draft is open. Cancelling the draft brings it back. */
  internal var heldFailure:Null<PartFailure>;
  public var pickingReference:Bool {
    get return featureDraft?.replacement?.picking == true;
  }

  /** True when the viewport is displaying the unfolded 3D flat pattern instead of the folded sheet. */
  public private(set) var sheetFlatView:Bool = false;
  /** The text a dimension showed when typing began. */
  @:unobservable internal var typedFrom:String = "";
  /** The draft was opened only to type over one dimension, so finishing the number finishes the draft. */
  internal var dimensionOnly:Bool = false;
  public var editingOnlyDimension:Bool {
    get return editingSketch && dimensionOnly && scene.sketchControllerRef().editingDimension() != null;
  }
  public private(set) var pickingEdges:Bool = false;

  /** The feature whose name is being typed. It lasts only while that feature stays selected. */
  internal var renameStep:Null<HxonTimelineStep>;
  @:unobservable public var renameText:String = "";
  @:unobservable var renameFocus:Bool = false;
  public var renaming:Bool {
    get return renameStep != null && renameStep == focusedStep && !editingFeature && !rolledBack;
  }

  @:unobservable var checkedFace:Int = -1;
  @:unobservable var checkedRevision:Int = -1;
  @:unobservable var checkedFlat:Bool = false;
  @:unobservable var checkedRoundFace:Int = -1;
  @:unobservable var checkedRoundRevision:Int = -1;
  @:unobservable var checkedRoundSides:Null<Array<Int>> = null;
  @:unobservable var blocksFor:String = "";
  @:unobservable var moveBlocks:Array<Null<String>> = [];

  function new(owner:EditorDocument, public private(set) var current:HxonDocumentSession,
      public final scene:CadPartSceneSurface, activeSketch:Null<PartSketch>,
      public final objectId:String, var faces:HxonFaceIndex) {
    this.edits = ProjectEditCoordinator(owner);
    timeline = (current.partDocument ?? throw Exception("Missing part")).timeline();
    shownIndex = timeline.length - 1;
    this.selectedSketch = activeSketch;
    scene.attachPart(this);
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
        HxonPartDraftSupport.openSupport(source, recovery);
    };
    try {
      final preview = HxonPartDraftSupport.project(session, 0, {withSketch: recovery.length == 0});
      final faces = (session.partDocument ?? throw Exception("Missing part")).faceIndex();
      final scene = createScene(preview.item, owner, preview.meshes);
      final part = HxonPartProject(owner, session, scene, preview.activeSketch, preview.item.id, faces);
      if (recovery.length > 0) HxonPartDraftSupport.enterRecovery(part, recovery);
      return {part: part, scene: scene};
    } catch (failure:Exception) {
      session.dispose();
      throw failure;
    }
  }

  // --- Internal state mutators for package collaborators ---

  internal function nextPreviewSerial():Int return ++previewSerial;
  internal function setTimeline(steps:Array<HxonTimelineStep>):Void {
    timeline = steps;
    shownIndex = steps.length - 1;
  }
  internal function setFocusedStep(step:Null<HxonTimelineStep>):Void focusedStep = step;
  internal function setHistoryStep(step:Null<HxonTimelineStep>):Void historyStep = step;
  internal function setFeatureDraft(draft:Null<PartFeatureDraft>):Void featureDraft = draft;
  internal function setBrokenPicks(picks:Array<HxonPickTarget>):Void brokenPicks = picks;
  internal function setFailedStep(id:Null<String>):Void failedStep = id;
  internal function setAffected(ids:Array<String>):Void affected = ids;
  internal function setSheetFlatViewFlag(flat:Bool):Void sheetFlatView = flat;
  internal function setPickingEdges(active:Bool):Void pickingEdges = active;
  internal function setFastPreviewActive(active:Bool):Void fastPreviewActive = active;
  internal function setExactReconciling(active:Bool):Void exactReconciling = active;
  internal function recordPrefixCacheHit():Void prefixCacheHits++;
  internal function recordFastTemplateHit():Void fastTemplateHits++;
  internal function recordExactFallbackCount():Void exactFallbackCount++;
  internal function recordFastPreview():Void {
    fastPreviewActive = true;
    fastPreviewCount++;
  }
  internal function recordExactFallback():Void {
    fastPreviewActive = false;
    exactFallbackCount++;
  }

  internal function releaseDraft():Void {
    fastPreview.clearCache(this);
    pickingEdges = false;
    final previous = featureDraft?.replacement;
    previous?.repair?.close();
    featureDraft = null;
  }

  // --- Public query, timeline, and focus API ---

  public function report(message:String):Void {
    feedbackRevision = scene.sketchRevision();
    feedback = message;
  }

  public function faceName(index:Int):Null<String> return editingFeature ? null : faces.names.get(index);

  public function hasFocusedStep():Bool return focusedStep != null;
  public function focusedStepId():Null<String> return focusedStep?.id;
  public function beginFocusedFeature():Void {
    final step = focusedStep;
    if (step != null) beginFeature(timeline.indexOf(step));
  }
  public function overlaySketchId():Null<String> return overlaySketch?.id;
  public function sketchWantsFaceView():Bool return activeSketch?.onOutput == true && !editingOnlyDimension;
  public function sketchWantsInitialPlaneView():Bool return !hasSolid && !editingOnlyDimension;
  public function hasFeatureDraft():Bool return featureDraft != null;
  public function advanceDraftPreview(now:Float, waiting:() -> Void):Bool {
    final draft = featureDraft;
    if (draft == null || !draft.pending) return false;
    if (!draft.ready(now)) {
      waiting();
      return false;
    }
    previewFeature();
    return true;
  }
  public function offerPreviewScheduler(scheduler:Scheduler):Void {
    if (previewScheduler == null) previewScheduler = scheduler;
  }

  /** A real face pick retains its exact index and hit point for sketch-on-face. */
  public function focusPickedFace(index:Int):Bool {
    if (editingFeature) return false;
    selectedDatumPlaneId = null;
    final id = faces.owners.get(index);
    final step = id == null ? null : timeline.find(item -> id == item.id);
    if (step == focusedStep) return false;
    renameStep = null;
    focusedStep = step;
    return true;
  }

  /** Select an authored `datumPlane` block `#id` (or pass `null` to clear datum selection). */
  public function selectDatumPlane(id:Null<String>):Bool {
    if (editingFeature || current.isDisposed) return false;
    if (id == null) {
      if (selectedDatumPlaneId == null) return false;
      selectedDatumPlaneId = null;
      scene.partFocusChanged();
      return true;
    }
    final doc = current.partDocument;
    if (doc == null || doc.datumPlane(id) == null) return false;
    selectedDatumPlaneId = id;
    focusedStep = null;
    renameStep = null;
    scene.partFocusChanged();
    return true;
  }

  public function focusStep(index:Int):Bool {
    if (editingFeature || index < -1 || index > shownIndex || current.isDisposed) return false;
    final step = index < 0 ? null : timeline[index];
    if (!rolledBack && step != null && step.active && step.kind == "constrained"
      && !HxonPartSketchSync.activateSketch(this, step.id)) {
      return false;
    }
    selectedDatumPlaneId = null;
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
    if (codeState != null) return codeState.focusLocation(current.previewSource, loc);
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
      final preview = HxonPartDraftSupport.project(current, revision, {withSketch: false});
      final nextFaces = part.faceIndex();
      final guide = end ? null : HxonPartDraftSupport.solvedFeature(current, timeline[index].id);
      final path = (guide != null && guide.openPath)
        ? PartSketch.fromFeature(timeline[index].id, guide, part.part.length_unit, revision)
        : null;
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

  // --- Reference repair, failure, and draft lifecycle ---

  public function referenceTargets():Array<HxonPickTarget>
    return HxonPartDraftSupport.referenceTargets(this);

  /** Retain the failed upstream edit in the replacement trial. Apply publishes both together. */
  public function beginReferenceRepair(id:String):Bool
    return HxonPartDraftSupport.beginReferenceRepair(this, id);

  public function previewReplacement():Bool
    return HxonPartDraftSupport.previewReplacement(this);

  public function repickReference():Void
    HxonPartDraftSupport.repickReference(this);

  /** Drops a refused edit and its repairs. The committed part never contained it. */
  public function discardFailure():Void {
    if (!editingFeature) HxonPartDraftSupport.clearFailure(this);
  }

  /** Why the step `id` is marked failed, without its name; null when it is not. */
  public function stepFailure(id:String):Null<String>
    return HxonPartDraftSupport.stepFailure(this, id);

  public function canEditFeature(step:HxonTimelineStep):Bool
    return !editingFeature && HxonPartDraftSupport.editingBlock(this, step) == null;

  /** Opens a step's draft. A step that cannot be edited now says why. */
  public function beginFeature(index:Int):Bool
    return HxonPartDraftSupport.beginFeature(this, index);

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

  /** 60 fps Manifold live-drag preview for `.part.hxon` feature drafts. */
  public function previewFeatureFast():Bool
    return fastPreview.previewFast(this);

  /** Reconcile the open feature draft to exact OCCT B-Rep geometry asynchronously when scheduled. */
  public function previewFeatureAsync(?onDone:(Bool) -> Void):Void
    fastPreview.previewAsync(this, onDone);

  public function previewFeature():Bool
    return HxonPartDraftSupport.previewFeature(this);

  public function applyFeature():Result<Bool, String>
    return HxonPartDraftSupport.applyFeature(this);

  /** Whether the open draft holds work that closing it would lose. */
  public var hasDraftChanges:Bool {
    get return HxonPartSketchSync.hasDraftChanges(this);
  }

  /** What the open draft edits, for prompts. Null when no draft is open. */
  public function draftLabel():Null<String>
    return HxonPartSketchSync.draftLabel(this);

  /** Publishes the open draft, including a dimension that is still being typed. */
  public function applyDraft():Result<Bool, String>
    return HxonPartDraftSupport.applyDraft(this);

  public function cancelFeature():Void
    HxonPartDraftSupport.cancelFeature(this);

  // --- Sketch editing & dimension API ---

  public function sketches():Array<HxonSceneNode>
    return HxonPartSketchSync.sketches(this);

  public function selectSketch(id:String):Bool
    return HxonPartSketchSync.selectSketch(this, id);

  public function beginPath(plane:String):Bool
    return HxonPartSketchSync.beginPlaneSketch(this, plane, true);

  /** Draw a closed profile on a principal plane. It needs no solid, so it can start a part. */
  public function beginProfile(plane:String):Bool
    return HxonPartSketchSync.beginPlaneSketch(this, plane, false);

  /** Open a new constrained sketch directly on an authored datum plane. */
  public function beginDatumPlaneSketch(datumId:String, openPath:Bool = false):Bool
    return HxonPartSketchSync.beginDatumPlaneSketch(this, datumId, openPath);

  public function beginFaceSketch(index:Int):Bool
    return HxonPartSketchSync.beginFaceSketch(this, index);

  /** Opens the active sketch at its own step of the history, as a double click on that step does. */
  public function editActiveSketch():Bool
    return HxonPartSketchSync.editActiveSketch(this);

  public function beginSketch():Bool
    return HxonPartSketchSync.beginSketch(this);

  public function beginDimension(id:String):Bool
    return HxonPartSketchSync.beginDimension(this, id);

  /** Ends a draft opened to type over one dimension. A refused number or rebuild keeps it open. */
  public function finishDimension(apply:Bool):Void
    HxonPartSketchSync.finishDimension(this, apply);

  public function cancelSketch():Void
    HxonPartSketchSync.cancelSketch(this);

  public function applySketch():Result<Bool, String>
    return HxonPartSketchSync.applySketch(this);

  // --- Datum planes & sheet-metal API ---

  /** Active datum planes authored in this `.part.hxon` document. */
  public function datumPlanes():Array<HxonSceneNode>
    return HxonPartAuthoring.datumPlanes(this);

  /** Insert an offset datum plane relative to XY/XZ/YZ as one undoable edit. */
  public function addDatumPlane(base:String, offsetMm:Float = 10.0):Result<Bool, String>
    return HxonPartAuthoring.addDatumPlane(this, base, offsetMm);

  /** Insert an offset datum plane parallel to a picked planar face on the current solid. */
  public function addFaceDatumPlane(index:Int, offsetMm:Float = 10.0):Result<Bool, String>
    return HxonPartAuthoring.addFaceDatumPlane(this, index, offsetMm);

  /** Whether the current `.part.hxon` output is a sheet-metal solid. */
  public var isSheetPart:Bool {
    get return HxonPartSheetAuthoring.isSheetPart(this);
  }

  /** Developed 2D flat pattern for the active sheet-metal output, or null for solid parts. */
  public function sheetFlatPattern():Null<FlatPattern>
    return HxonPartSheetAuthoring.sheetFlatPattern(this);

  /** Developed bend lines for the bend table and viewport flat overlay. */
  public function sheetBends():ReadonlyArray<FlatBend>
    return HxonPartSheetAuthoring.sheetBends(this);

  /** The sheet-metal bend table (allowance, deduction, K-factor and flat length per bend); empty for other parts. */
  public function bendTable():Array<SheetBendRow> {
    final doc = current.partDocument;
    return doc == null || !isSheetPart ? [] : SheetMetalAuthoring.bendTable(doc);
  }

  /** Toggle between folded sheet metal and unfolded flat pattern preview without editing source. */
  public function setSheetFlatView(flat:Bool):Bool
    return HxonPartSheetAuthoring.setSheetFlatView(this, flat);

  /** Export the unfolded flat pattern of a sheet-metal `.part.hxon` as DXF or SVG text. */
  public function exportSheetFlat(svg:Bool = false):Result<String, String>
    return HxonPartSheetAuthoring.exportSheetFlat(this, svg);

  public function canAddSheetBase():Bool
    return HxonPartSheetAuthoring.canAddSheetBase(this);

  /** Convert the active closed sketch into a `sheetBase` feature in `.part.hxon`. */
  public function addSheetBase(thicknessMm:Float = 2.0, material:String = "steel.mild",
      kFactor:Float = 0.4):Result<Bool, String>
    return HxonPartSheetAuthoring.addSheetBase(this, thicknessMm, material, kFactor);

  public function canAddSheetFlange():Bool
    return HxonPartSheetAuthoring.canAddSheetFlange(this);

  /** Append a `sheetFlange` on the picked straight wall-side face. */
  public function addSheetFlange(lengthMm:Float = 25.0, angleDeg:Float = 90.0,
      radiusMm:Float = 2.0):Result<Bool, String>
    return HxonPartSheetAuthoring.addSheetFlange(this, lengthMm, angleDeg, radiusMm);

  /** Append a `sheetHem` on the picked straight wall-side face. */
  public function addSheetHem(lengthMm:Float = 8.0, gapMm:Float = 1.0, type:String = "open"):Result<Bool, String>
    return HxonPartSheetAuthoring.addSheetHem(this, lengthMm, gapMm, type);

  // --- Feature authoring API ---

  /** Whether the part shows a solid, rather than nothing or only sketches. */
  public var hasSolid:Bool {
    get {
      final doc = current.partDocument;
      return doc != null && doc.document.outputFeatureOrNull()?.currentShape()?.hasSolidBoundary() == true;
    }
  }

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

  /** Whether the picked face lies between two parallel side faces, which a full round can replace it with. */
  public var fullRoundPicked:Bool {
    get {
      if (!flatFacePicked) return false;
      final index = scene.pickedFaceInfo()?.index ?? -1;
      if (checkedRoundFace != index || checkedRoundRevision != revision) {
        checkedRoundSides = HxonPartFaceAuthoring.fullRoundSides(this, index);
        checkedRoundFace = index;
        checkedRoundRevision = revision;
      }
      return checkedRoundSides != null;
    }
  }

  /** Whether a face of the finished solid is picked, flat or curved, that an edit can work on. */
  public var solidFacePicked:Bool {
    get return (scene.pickedFaceInfo()?.index ?? -1) >= 0 && !editingFeature && !rolledBack && hasSolid
      && !sheetFlatView;
  }

  /** Remove the picked face and close the solid over it, as one undoable edit. */
  public function deleteFace():Bool
    return HxonPartFaceAuthoring.deleteFace(this);

  /** Round the picked face away between its two parallel sides, as one undoable edit. */
  public function fullRoundFillet():Bool
    return HxonPartFaceAuthoring.fullRoundFillet(this);

  /** Open a live `PartBrepEditDraft` that stretches the picked flat face. */
  public function beginStretchFace():Bool
    return HxonPartFaceAuthoring.beginStretchFace(this);

  /** Open a live `PartBrepEditDraft` for a fillet of the edge whose radius varies along it. */
  public function beginVariableFillet(edgeIndex:Int):Bool
    return HxonPartFaceAuthoring.beginVariableFillet(this, edgeIndex);

  /** Why the active sketch cannot be padded or pocketed now, or null when it can. */
  public function extrusionBlock(operation:String):Null<String>
    return HxonPartAuthoring.extrusionBlock(this, operation);

  /** Opens a pad or pocket of the active sketch as a draft with a preview. */
  public function beginExtrusion(operation:String):Bool
    return HxonPartAuthoring.beginExtrusion(this, operation);

  /** Adds a pad or pocket of the active sketch at once, without a draft. */
  public function extrudeSketch(operation:String, text:String):Result<Bool, String>
    return HxonPartAuthoring.extrudeSketch(this, operation, text);

  /** Convert the hit from the centred viewport mesh into CadKit's hole workplane. */
  public function beginHole():Bool
    return HxonPartAuthoring.beginHole(this);

  /** Inspect cylindrical/conical geometry on the picked face (or explicit `faceIndex`), or null. */
  public function pickedCylinderInfo(?faceIndex:Int):Null<PickedCylinderInfo>
    return HxonPartAuthoring.pickedCylinderInfo(this, faceIndex);

  /** Open a live `PartSplitDraft` positioned on the picked planar face. */
  public function beginFaceSplit():Bool
    return HxonPartAuthoring.beginFaceSplit(this);

  /** Open a live `PartSplitDraft` referencing an authored datum plane (`plane = #<datumId>`). */
  public function beginDatumPlaneSplit(datumId:String):Bool
    return HxonPartAuthoring.beginDatumPlaneSplit(this, datumId);

  /** Open a live `PartThreadDraft` auto-inferred from the picked cylindrical/conical face. */
  public function beginThread():Bool
    return HxonPartAuthoring.beginThread(this);

  /** Whether a coaxial hole can be placed on an end face of the picked cylindrical/conical face. */
  public function canBeginCoaxialHole(?faceIndex:Int):Bool
    return HxonPartAuthoring.canBeginCoaxialHole(this, faceIndex);

  /** Open a live `PartHoleDraft` locked coaxially to the picked cylinder axis on its end face. */
  public function beginCoaxialHole():Bool
    return HxonPartAuthoring.beginCoaxialHole(this);

  /** Whether a live `SheetFlangeDraft` can start from the picked sheet-metal edge or wall-side face. */
  public function canBeginSheetFlange(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.canBeginSheetFlange(this, edgeIndex);

  /** Open a live `SheetFlangeDraft` anchored to the picked sheet edge (or wall-side face). */
  public function beginSheetFlange(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.beginSheetFlange(this, edgeIndex);

  /** Open a live `PartMirrorDraft` across the picked planar face. */
  public function beginFaceMirror():Bool
    return HxonPartAuthoring.beginFaceMirror(this);

  /** Open a live `PartMirrorDraft` across an authored datum plane. */
  public function beginDatumPlaneMirror(datumId:String):Bool
    return HxonPartAuthoring.beginDatumPlaneMirror(this, datumId);

  /** Open a live `PartMirrorDraft` across a canonical `XY` / `XZ` / `YZ` plane. */
  public function beginPlaneMirror(plane:String, offsetMm:Float = 0.0):Bool
    return HxonPartAuthoring.beginPlaneMirror(this, plane, offsetMm);

  /** Open a live `PartRibDraft` standing on the picked planar face. */
  public function beginRib():Bool
    return HxonPartAuthoring.beginRib(this);

  /** Open a live `PartPushPullDraft` on the picked planar face. */
  public function beginPushPull():Bool
    return HxonPartFaceAuthoring.beginPushPull(this);

  /** Open live emboss or engrave lettering on the picked planar face. */
  public function beginEmbossText():Bool
    return HxonPartFaceAuthoring.beginEmbossText(this);

  /** Open a live `PartFaceOffsetDraft` on the picked planar face. */
  public function beginFaceOffset():Bool
    return HxonPartFaceAuthoring.beginFaceOffset(this);

  /** Open a live `SheetJogDraft` on the picked free sheet edge (or wall-side face). */
  public function beginSheetJog(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.beginSheetJog(this, edgeIndex);

  /** Open a live `SheetHemDraft` on the picked free sheet edge (or wall-side face). */
  public function beginSheetHem(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.beginSheetHem(this, edgeIndex);

  /** Whether the picked edge or bend face lies at a corner between two flanges. */
  public function canBeginSheetCorner(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.canBeginSheetCorner(this, edgeIndex);

  /** Open a live `SheetCornerReliefDraft` at the flange corner nearest the picked edge or bend face. */
  public function beginSheetCorner(?edgeIndex:Int):Bool
    return HxonPartSheetAuthoring.beginSheetCorner(this, edgeIndex);

  public function hasSweepEdge():Bool
    return HxonPartAuthoring.hasSweepEdge(this);

  public function canAddSolid(kind:String):Bool
    return HxonPartAuthoring.canAddSolid(this, kind);

  public function beginSolid(kind:String):Bool
    return HxonPartAuthoring.beginSolid(this, kind);

  public function editEdges():Bool
    return HxonPartFaceAuthoring.editEdges(this);

  public function previewEdges():Bool
    return HxonPartFaceAuthoring.previewEdges(this);

  public function beginEdgeFeature(kind:String, index:Int):Bool
    return HxonPartFaceAuthoring.beginEdgeSet(this, kind, [index]);

  public function beginEdgeSet(kind:String, indices:Array<Int>):Bool
    return HxonPartFaceAuthoring.beginEdgeSet(this, kind, indices);

  // --- Direct edits, timeline mutations, and document persistence ---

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

  public function toggleStep(id:String, expected:Int):Result<Bool, String> {
    final doc = current.partDocument;
    if (doc == null || revision != expected || editingFeature || rolledBack) {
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
    if (doc == null || revision != expected || editingFeature || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final step = timeline.find(item -> item.id == id);
    if (step == null) return Err("Unknown feature");
    final source = try doc.deleteSource(id);
    return publish("Delete " + step.label, source, null, id);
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
    if (doc == null || revision != expected || editingFeature || rolledBack) {
      return Err("Part history is read only or stale");
    }
    final step = timeline.find(item -> item.id == id);
    if (step == null) return Err("Unknown feature");
    final source = try doc.renameSource(id, name);
    // The order is unchanged. Giving it keeps a renamed sketch active.
    return publish("Rename " + step.label, source, null, id, timeline.map(item -> item.id));
  }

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
    if (doc == null || revision != expected || editingFeature || rolledBack) {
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

  internal function publishEdit(label:String, after:String, ?preview:HxonSketchPatch, ?focus:String,
      ?order:Array<String>):Result<Bool, String>
    return publish(label, after, preview, focus, order);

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
      if (!editingFeature && failedStep != null && failureReason == "") {
        failureReason = HxonPartDraftSupport.describeFailure(this, failure.message);
      }
      return Err(failure.message);
    }
  }

  function install(source:String, preferred:Null<String>, ?patch:HxonSketchPatch, ?order:Array<String>,
      ?issues:Array<HxonPickTarget>):Void {
    final partial = issues != null && issues.length > 0;
    final next = issues != null && partial
      ? HxonPartDraftSupport.openSupport(source, issues)
      : HxonPartDraftSupport.loadPart(source, id -> {
        HxonPartDraftSupport.markFailure(this, id);
        if (patch == null && order == null && featureDraft?.replacement == null) {
          HxonPartDraftSupport.rememberFailure(this, source);
        }
      });
    try {
      if (patch != null) {
        final view = activeSketch ?? throw Exception("Missing active sketch");
        final actual = HxonPartDraftSupport.solvedFeature(next, view.id)?.solvedSketch();
        if (actual == null || !patch.matches(actual)) {
          throw Exception("The saved sketch would differ from the preview");
        }
      }
      final preview = HxonPartDraftSupport.project(next, revision + 1, {
        preferred: preferred,
        withSketch: !partial
      });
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
      HxonPartDraftSupport.clearFailure(this);
      timeline = steps;
      shownIndex = steps.length - 1;
      focusedStep = null;
      if (selectedDatumPlaneId != null && candidate.datumPlane(selectedDatumPlaneId) == null) {
        selectedDatumPlaneId = null;
      }
      selectedSketch = preview.activeSketch;
    } catch (failure:Exception) {
      next.dispose();
      throw failure;
    }
    final previous = current;
    current = next;
    recovery = [];
    if (issues != null && partial) HxonPartDraftSupport.enterRecovery(this, issues);
    revision++;
    previous.dispose();
  }

  public function close():Void {
    fastPreview.close();
    historyStep = null;
    releaseDraft();
    cancelSketch();
    current.dispose();
  }
}
