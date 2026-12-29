package materia.sim.blueprint.ui;

import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.ui.SceneSurface;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.ui.HxonDocumentSession;
import materia.cad.ui.ModelessFaceSketchController.ExternalSnapPoint;
import materia.cad.ui.PartPushPullDraft;
import materia.component.Blueprint.BlueprintPose;
import materia.project.authoring.ComponentAssembly.ResolvedOccurrence;
import materia.sim.blueprint.ui.BlueprintMoveCopyController.MoveCopyRay;
import materia.sim.blueprint.ui.BlueprintNeighbourContext.CoaxialSnap;
import materia.sim.blueprint.ui.BlueprintNeighbourContext.SolidBody;
import materia.sim.blueprint.ui.BlueprintNeighbourContext.SolidFaceMesh;
import materia.sim.blueprint.ui.BlueprintNeighbourContext.SolidSnapGeometry;
import materia.spatial.SpatialInference3D;
import materia.spatial.SpatialInference3D.DragInferenceResult;
import materia.spatial.SpatialInference3D.InferenceLock;
import materia.spatial.SpatialInference3D.InferenceResult;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/** The part an occurrence is an instance of. */
private typedef EditablePart = {
  /** Registry ID of the whole part, without a `#body`. */
  final id:String;
  final source:String;
}

/** The edited part as this occurrence builds it, with the occurrence's own inputs applied. */
private class EditedSolid implements std.Disposable {
  var picker:Null<SolidFaceMesh> = null;

  public function new(public final document:HxonDocumentSession, public final body:SolidBody) {}

  /** `ray` in the part's own frame (mm). */
  public function pick(ray:MoveCopyRay):Int {
    var mesh = picker;
    if (mesh == null) {
      mesh = SolidFaceMesh(body);
      picker = mesh;
    }
    return mesh.pick(ray.origin, ray.direction)?.faceIndex ?? -1;
  }

  public function dispose():Void document.dispose();
}

/** A Push/Pull being dragged: `measured` follows the solid on screen and `written` edits the shared part. */
private class ActivePull {
  public var shownMm:Float = 0.0;

  /** `shared` is the part without this occurrence's inputs, or null when it has none of its own. */
  public function new(public final measured:PartPushPullDraft, public final written:PartPushPullDraft,
      public final shared:Null<HxonDocumentSession>) {}
}

/**
 * Edits the `.part.hxon` behind one occurrence in its place in the assembly. The edited source is previewed on every
 * occurrence of the part, and `exit` writes it into the assembly session as a single undoable revision.
 *
 * Units: `worldPose` and every `...Mm` argument are millimetres; viewport rays are world metres.
 */
class BlueprintInContextEdit implements ViewportToolHandle {
  public static inline final ID:String = "materia.sim.blueprint-in-context-edit";
  static inline final METRES_PER_MM:Float = CadSceneGeometry.METRES_PER_MILLIMETRE;
  static inline final INDEX_PREFIX:String = "index:";

  public private(set) var active:Bool = false;
  public private(set) var occurrenceId:Null<String> = null;
  /** Component reference of the edited occurrence; `box#lid` for one body of a multi-body part. */
  public private(set) var componentId:Null<String> = null;
  public private(set) var bodyName:Null<String> = null;
  /** Part frame to assembly frame, translation in millimetres. */
  public private(set) var worldPose:Transform3 = Transform3.identity();
  public private(set) var originalPartSource:String = "";
  public private(set) var workingPartSource:String = "";
  /** Why the last action was refused, or `""`. */
  public private(set) var message:String = "";
  public private(set) var revision:Int = 0;

  /** The face sketch drawn on the edited part, or null while none is. */
  public private(set) var sketch:Null<BlueprintInContextSketch> = null;

  public var dirty:Bool {
    get return active && workingPartSource != originalPartSource;
  }
  /** Edits made since entering that `undoInContext` can take back. */
  public var editCount:Int {
    get return undoStack.length;
  }
  public var canRedo:Bool {
    get return redoStack.length > 0;
  }

  var partId:String = "";
  var undoStack:Array<String> = [];
  var redoStack:Array<String> = [];
  var solid:Null<EditedSolid> = null;
  var context:Null<BlueprintNeighbourContext> = null;
  var geometryCache:Map<String, SolidSnapGeometry> = Map();
  var pull:Null<ActivePull> = null;
  var scene:Null<SceneSurface> = null;
  /** Set while this edit itself changes the session, so that it does not react to its own change. */
  var settling:Bool = false;

  public function new(final session:BlueprintAssemblySession) {}

  // --- Entering and leaving --------------------------------------------------------------------

  /** Whether `id` is an occurrence `enter` can be expected to accept. */
  public function canEdit(id:Null<String>):Bool {
    final occurrence = id == null ? null : session.evaluated()?.occurrence(id);
    return occurrence != null && partOf(occurrence).isOk();
  }

  /**
   * Start editing the part behind `#id`. Drafts, previews and the exploded view are ended first, so that the part is
   * shown where it really is. With `scene`, its drafts are cancelled and the occurrence is selected there.
   */
  public function enter(id:String, ?scene:SceneSurface):Result<Void, String> {
    if (active) return occurrenceId == id ? Ok() : refuse('Finish editing "#$occurrenceId" first');
    final known = session.evaluated()?.occurrence(id);
    if (session.closed || known == null) return refuse('Unknown occurrence "#$id"');
    if (partOf(known) is Err(reason)) return refuse(reason);
    endDrafts(scene);
    final occurrence = session.evaluated()?.occurrence(id);
    if (occurrence == null) return refuse('Unknown occurrence "#$id"');
    final part = switch partOf(occurrence) {
      case Ok(found): found;
      case Err(reason): return refuse(reason);
    };
    final opened = switch openSolid(occurrence) {
      case Ok(value): value;
      case Err(reason): return refuse('Occurrence "#$id" has no editable .part.hxon source: $reason');
    };
    solid = opened;
    partId = part.id;
    occurrenceId = id;
    componentId = occurrence.componentId;
    bodyName = occurrence.blueprint?.hxonSource()?.bodyName;
    originalPartSource = part.source;
    workingPartSource = part.source;
    message = "";
    this.scene = scene;
    active = true;
    locate(occurrence);
    if (scene != null) _ = scene.select(BlueprintScene.objectId(id));
    changed();
    ghostOthers();
    return Ok();
  }

  /**
   * Stop editing. `commit` writes the part into the assembly as one undoable revision and returns whether there was
   * anything to write; otherwise every edit is dropped. A refused commit keeps the edit open.
   */
  public function exit(commit:Bool = true):Result<Bool, String> {
    if (!active) return Ok(false);
    if (pull != null) {
      final settled = finishPull(commit);
      if (commit) _ = try settled;
    }
    final written = commit && dirty;
    if (written) {
      settling = true;
      final committed = session.commitInContextPartEdit(partId, workingPartSource, 'Edit $componentId in context');
      settling = false;
      if (committed is Err(reason)) return refuse(reason);
    }
    discard();
    session.cancelParameterPreview();
    return Ok(written);
  }

  /** Forget the edit without touching the session, whose assembly is closing or has been replaced. */
  internal function discard():Void {
    if (!active) return;
    final shown = scene;
    dropPull();
    dropSketch();
    solid?.dispose();
    solid = null;
    context = null;
    geometryCache = Map();
    undoStack = [];
    redoStack = [];
    active = false;
    occurrenceId = null;
    componentId = null;
    bodyName = null;
    worldPose = Transform3.identity();
    originalPartSource = "";
    workingPartSource = "";
    partId = "";
    message = "";
    scene = null;
    changed();
    session.notifyInContextEditChanged();
    if (shown != null) BlueprintScene.clearInContextGhostHighlights(shown, session);
  }

  /**
   * Follow a change made to the assembly from outside, such as an undo or a parameter edit: preview the edited part on it
   * again, or stop when the part itself is no longer the one that was opened.
   */
  internal function assemblyChanged():Void {
    if (!active || settling) return;
    final occurrence = current();
    final part = occurrence == null ? null : switch partOf(occurrence) {
      case Ok(found): found;
      case Err(_): null;
    };
    if (part == null || part.id != partId || part.source != originalPartSource || show(workingPartSource).isErr()) {
      discard();
      return;
    }
    changed();
    ghostOthers();
  }

  public function id():String return ID;

  public function isActive():Bool return active;

  /** A refused commit keeps the edit open, with the reason in `message`. */
  public function deactivate(commit:Bool):Void _ = exit(commit);

  public function statusSummary():Null<String> return summary();

  function endDrafts(scene:Null<SceneSurface>):Void {
    if (scene != null) session.bindViewportTools(scene).activate(this);
    session.cancelMateMode();
    if (session.jointGizmo.isDragging()) _ = session.jointGizmo.cancelDrag();
    session.cancelConstrainedDrag();
    session.cancelParameterPreview();
    session.setExplodeFactor(0.0);
  }

  // --- The part --------------------------------------------------------------------------------

  /** The shared part source: an occurrence's own blueprint already has its inputs written in, so that cannot be used. */
  function partOf(occurrence:ResolvedOccurrence):Result<EditablePart, String> {
    final hxon = occurrence.blueprint?.hxonSource();
    if (hxon == null || occurrence.sourceKind == PinnedAsset)
      return Err('Occurrence "#${occurrence.id}" has no editable .part.hxon source');
    if (mirrored(occurrence.pose))
      return Err('Occurrence "#${occurrence.id}" is a mirrored copy; edit the original component instead');
    final latest = session.synthesizedPartSource(hxon.documentId);
    if (latest != null) return Ok({id: hxon.documentId, source: latest});
    final descriptor = try session.registry.resolve(hxon.documentId, occurrence.version);
    final shared = (try descriptor.build(Map())).hxonSource();
    if (shared == null) return Err('Occurrence "#${occurrence.id}" has no editable .part.hxon source');
    return Ok({id: hxon.documentId, source: shared.source});
  }

  static function mirrored(pose:BlueprintPose):Bool
    return Vec3(pose.xx, pose.xy, pose.xz).cross(Vec3(pose.yx, pose.yy, pose.yz))
      .dot(Vec3(pose.zx, pose.zy, pose.zz)) < 0.0;

  function current():Null<ResolvedOccurrence> {
    final id = occurrenceId;
    return id == null ? null : session.evaluated()?.occurrence(id);
  }

  function openSolid(occurrence:ResolvedOccurrence):Result<EditedSolid, String> {
    final hxon = occurrence.blueprint?.hxonSource();
    if (hxon == null) return Err("the component is not a part file");
    final document = try session.openPartDocument(hxon.source);
    final live = document.partDocument;
    final name = hxon.bodyName;
    final shape = if (name == null) live?.document?.outputFeatureOrNull()?.currentShape()
      else live?.bodies?.find(body -> body.name == name)?.output?.currentShape();
    if (live == null || shape == null) {
      document.dispose();
      return Err(name == null ? "the part has no solid" : 'the part has no body "$name"');
    }
    return Ok(EditedSolid(document, {shape: shape, mmPerUnit: live.document.metresPerUnit * 1000.0}));
  }

  /** Read the pose and the neighbours again: mates may have moved either. */
  function locate(occurrence:ResolvedOccurrence):Void {
    worldPose = occurrence.pose.toTransform3();
    final own = solid?.body;
    final hash = occurrence.hash;
    context = BlueprintNeighbourContext({session: session,
      editedId: occurrence.id,
      editedPose: worldPose,
      bodyOf: other -> {
        // While previewed, the compiled solid of another instance of this part is the one from before the edit.
        if (session.previewMesh(other.id) != null) return hash != null && other.hash == hash ? own : null;
        final compiled = session.compiled(other.id);
        return compiled == null ? null : {shape: compiled.part.shape, mmPerUnit: 1.0};
      },
        cache: geometryCache});
  }

  /** Occurrences of the edited part, this one included. */
  public function sharedInstanceCount():Int {
    if (!active) return 0;
    var count = 0;
    for (occurrence in session.evaluated()?.resolved ?? []) {
      if (occurrence.blueprint?.hxonSource()?.documentId == partId) count++;
    }
    return count;
  }

  public function summary():String {
    if (!active) return "";
    final dragged = pull?.measured;
    var status = "";
    if (dragged != null) {
      final cue = dragged.snapCue;
      status = ' · Push/Pull ${dragged.text()}' + (cue == null ? "" : ' ($cue)');
    }
    final drawing = sketch?.controller;
    if (drawing != null) {
      final name = drawing.tool;
      status += name == null ? ' · Face sketch: drag a region to pull it' : ' · Face sketch ($name)';
      if (drawing.message != "") status += ': ${drawing.message}';
    }
    return 'Editing $occurrenceId ($componentId) · ${sharedInstanceCount()} shared instances · '
      + '${neighbourSnapTargets().length} neighbour snap targets$status';
  }

  // --- Edits ----------------------------------------------------------------------------------

  /** Show `source` on every occurrence of the part; nothing changes when it cannot be built. */
  function show(source:String):Result<Void, String> {
    // A drawing is bound to the faces of the part as it was.
    dropSketch();
    settling = true;
    defer settling = false;
    final outcome = session.previewInContextPart(partId, source);
    if (outcome.isErr()) return outcome;
    final occurrence = current();
    if (occurrence == null) return Err('Occurrence "#$occurrenceId" is gone');
    final opened = try openSolid(occurrence);
    solid?.dispose();
    solid = opened;
    locate(occurrence);
    return Ok();
  }

  /** `show`, going back to the working source when `source` is refused after it was already previewed. */
  function replace(source:String):Result<Void, String> {
    final shown = show(source);
    if (shown is Err(reason)) {
      _ = show(workingPartSource);
      return refuse(reason);
    }
    workingPartSource = source;
    message = "";
    changed();
    return Ok();
  }

  /** Make `nextSource` the edited part, as one in-context undo step. An invalid part is refused and changes nothing. */
  public function applyPartSource(nextSource:String, label:String):Result<Void, String> {
    if (!active) return Err("No part is being edited in context");
    dropPull();
    if (nextSource == workingPartSource) return Ok();
    final before = workingPartSource;
    if (replace(nextSource) is Err(reason)) return Err('$label: $reason');
    undoStack.push(before);
    redoStack = [];
    return Ok();
  }

  /**
   * Push (`deltaMm < 0`) or pull a flat face, named by its persistent element name or as `index:<n>`. `throughCut` cuts
   * through the wall behind it instead. Returns the edited part source.
   */
  public function applyPushPull(faceName:String, deltaMm:Float, throughCut:Bool = false):Result<String, String> {
    if (!active) return Err("No part is being edited in context");
    final document = switch session.openPartDocument(workingPartSource) {
      case Ok(opened): opened;
      case Err(reason): return refuse(reason);
    };
    defer document.dispose();
    final draft = switch openPull(document, faceName) {
      case Ok(opened): opened;
      case Err(reason): return refuse(reason);
    };
    if (!throughCut) draft.setDistance(deltaMm);
    else if (!draft.cutThrough()) return refuse("Nothing lies behind this face to cut through to");
    final next = switch candidateOf(draft, document) {
      case Ok(source): source;
      case Err(reason): return refuse(reason);
    };
    try applyPartSource(next, "Push/Pull");
    return Ok(next);
  }

  function openPull(document:HxonDocumentSession, faceName:String):Result<PartPushPullDraft, String> {
    final live = document.partDocument;
    if (live == null) return Err("Missing part");
    final name = bodyName;
    if (name != null && live.bodies.find(body -> body.name == name)?.output != live.document.outputFeature())
      return Err('Push/Pull edits the part\'s output body, which "$name" is not');
    final index = faceName.startsWith(INDEX_PREFIX)
      ? Int.parse(faceName.removePrefix(INDEX_PREFIX)).mapErr(_ -> 'Invalid face "$faceName"')
      : FaceTopologyQuery.resolveFace(live.result(), ByName(faceName));
    return PartPushPullDraft.open(document, try index);
  }

  static function candidateOf(draft:PartPushPullDraft, document:HxonDocumentSession):Result<String, String> {
    final live = document.partDocument;
    return live == null ? Err("Missing part") : draft.candidate(live);
  }

  public function undoInContext():Bool return step(undoStack, redoStack);

  public function redoInContext():Bool return step(redoStack, undoStack);

  function step(from:Array<String>, to:Array<String>):Bool {
    if (!active) return false;
    dropPull();
    final target = from.pop();
    if (target == null) return false;
    final before = workingPartSource;
    if (replace(target).isErr()) {
      from.push(target);
      return false;
    }
    to.push(before);
    return true;
  }

  // --- Sketching on a face --------------------------------------------------------------------

  /**
   * Draw on a flat face of the edited part with the quick tool `tool`, lined up with the neighbours. A region pulled
   * from the drawing is applied as one in-context edit, which ends the sketch.
   */
  public function beginSketch(tool:String):Result<Void, String> {
    if (!active) return Err("No part is being edited in context");
    dropPull();
    var drawing = sketch;
    if (drawing == null) {
      final document = solid?.document?.partDocument;
      final name = bodyName;
      if (name != null
        && document?.bodies?.find(body -> body.name == name)?.output != document?.document?.outputFeature()) {
        return refuse('A face sketch edits the part\'s output body, which "$name" is not');
      }
      try {
        drawing = BlueprintInContextSketch({
          source: workingPartSource,
          pose: worldPose,
          snaps: exportNeighbourSnapPointsForSketch(),
          settle: settleSketch
        });
      } catch (problem:Exception) {
        return refuse(problem.message);
      }
      sketch = drawing;
    }
    message = "";
    return drawing.begin(tool) ? Ok() : refuse('Cannot draw with "$tool" on this part');
  }

  /** Put the drawing away; strokes that were not pulled are dropped. */
  public function endSketch():Void {
    if (sketch == null) return;
    dropSketch();
    changed();
  }

  function dropSketch():Void {
    final drawing = sketch;
    sketch = null;
    drawing?.dispose();
  }

  /** Take over what the drawing did to its part, and put it away once it is left. */
  function settleSketch():Void {
    final drawing = sketch;
    if (drawing == null) return;
    final next = drawing.part.current.source;
    if (next != workingPartSource) {
      if (applyPartSource(next, "Face sketch") is Err(reason)) {
        dropSketch();
        message = reason;
        changed();
      }
      return;
    }
    if (drawing.controller.tool == null && !drawing.controller.drawing) dropSketch();
    changed();
  }

  // --- Dragging a face ------------------------------------------------------------------------

  public function isPulling():Bool return pull != null;

  /** The drag's cue in world metres, ready for `ViewportInferenceOverlay`. */
  public function pullInference():Null<DragInferenceResult> {
    final cue = pull?.measured?.inference;
    if (cue == null) return null;
    final start = cue.guideStart;
    final end = cue.guideEnd;
    return DragInferenceResult(cue.value, worldMetres(cue.point), cue.kind, start == null ? null : worldMetres(start),
      end == null ? null : worldMetres(end), cue.label, cue.colorHex);
  }

  public function pullText():Null<String> return pull?.measured?.text();

  /** Grab the flat face of the edited part under a world ray. The ghosts in front of it do not get in the way. */
  public function beginPull(ray:MoveCopyRay):Bool {
    final shown = solid;
    if (!active || shown == null) return false;
    dropPull();
    final index = shown.pick(localRay(ray));
    if (index < 0) return false;
    final opened = switch openPull(shown.document, INDEX_PREFIX + index) {
      case Ok(measured): sharedPull(measured, shown.document, index);
      case Err(reason): Err(reason);
    };
    switch opened {
      case Ok(started):
        pull = started;
        message = "";
        changed();
        return true;
      case Err(reason):
        message = reason;
        revision++;
        session.notifyAuthoringToolChanged();
        return false;
    }
  }

  /** Pair a draft on this occurrence's solid with one on the shared part, where the edit has to be written. */
  function sharedPull(measured:PartPushPullDraft, document:HxonDocumentSession,
      index:Int):Result<ActivePull, String> {
    if (document.source == workingPartSource) return Ok(ActivePull(measured, measured, null));
    final shared = try session.openPartDocument(workingPartSource);
    return switch openPull(shared, measured.face.profile.elementName ?? INDEX_PREFIX + index) {
      case Ok(written): Ok(ActivePull(measured, written, shared));
      case Err(reason):
        shared.dispose();
        Err(reason);
    };
  }

  /** Follow the cursor, flush to whatever neighbour geometry is under it, and preview the result on every instance. */
  public function updatePull(ray:MoveCopyRay, gridMetres:Float = 0.0):Void {
    final dragged = pull;
    if (dragged == null) return;
    final local = localRay(ray);
    dragged.measured.updateFromDragRay(local.origin, local.direction, targetsUnder(local), local.tolerance,
      gridMetres / METRES_PER_MM);
    final distance = dragged.measured.signedDistanceMm;
    if (Math.abs(distance - dragged.shownMm) > 1e-6) {
      message = switch pulledSource(dragged) {
        case Ok(source):
          settling = true;
          final outcome = session.previewInContextPart(partId, source);
          settling = false;
          switch outcome {
            case Ok(): "";
            case Err(reason): reason;
          }
        case Err(reason): reason;
      };
      dragged.shownMm = distance;
    }
    changed();
  }

  function pulledSource(dragged:ActivePull):Result<String, String> {
    final distance = dragged.measured.signedDistanceMm;
    final document = dragged.shared ?? solid?.document;
    if (document == null) return Err("Missing part");
    // A press that has not moved is not an edit.
    if (Math.abs(distance) < 1e-4) return Ok(workingPartSource);
    if (dragged.written != dragged.measured) {
      if (dragged.measured.throughAll) _ = dragged.written.cutThrough();
      else dragged.written.setDistance(distance);
    }
    return candidateOf(dragged.written, document);
  }

  /** End the drag, keeping its result as one in-context undo step or going back to the part before it. */
  public function finishPull(commit:Bool):Result<Bool, String> {
    final dragged = pull;
    if (dragged == null) return Ok(false);
    final source = commit ? pulledSource(dragged) : Ok(workingPartSource);
    dropPull();
    switch source {
      case Ok(next) if (next != workingPartSource):
        try applyPartSource(next, "Push/Pull");
        return Ok(true);
      case Ok(_):
        _ = replace(workingPartSource);
        return Ok(false);
      case Err(reason):
        _ = replace(workingPartSource);
        return refuse(reason);
    }
  }

  function dropPull():Void {
    pull?.shared?.dispose();
    pull = null;
  }

  // --- Snapping to neighbours -----------------------------------------------------------------

  /** Everything around the part that can be snapped to, in the part's own frame (mm). */
  public function neighbourSnapTargets():ReadonlyArray<SnapFeature> return context?.targets ?? [];

  /** The neighbours' points for `ModelessFaceSketchController.externalSnapPoints`, in the part's own frame (mm). */
  public function exportNeighbourSnapPointsForSketch():Array<ExternalSnapPoint> return context?.sketchPoints() ?? [];

  function targetsUnder(local:MoveCopyRay):Array<SnapFeature>
    return context?.targetsUnder(local.origin, local.direction) ?? [];

  /** A world ray and tolerance (metres) in the part's own frame (mm). */
  public function localRay(world:MoveCopyRay):MoveCopyRay {
    final inverse = worldPose.inverse();
    return MoveCopyRay(inverse.transformPointVec(world.origin.scale(1.0 / METRES_PER_MM)),
      inverse.transformVectorVec(world.direction).normalized(), world.tolerance / METRES_PER_MM);
  }

  /** A point of the part (mm) in the scene (metres). */
  public function worldMetres(pointMm:Vec3):Vec3 return worldPose.transformPointVec(pointMm).scale(METRES_PER_MM);

  /** Resolve a ray in the part's own frame (mm) against the neighbours, as an on-face sketch does. */
  public function resolveInferencePoint(local:MoveCopyRay, anchorMm:Null<Vec3>, lock:InferenceLock):InferenceResult
    return SpatialInference3D.resolvePoint(local.origin, local.direction, anchorMm, lock, targetsUnder(local),
      local.tolerance);

  /** How far to pull a face so that it is flush with the neighbour height nearest to the cursor, or null without one. */
  public function snapFlushHeightMm(faceOriginMm:Vec3, faceNormalMm:Vec3, cursorPointMm:Vec3,
      toleranceMm:Float = 2.0):Null<DragInferenceResult>
    return context?.flushHeight(faceOriginMm, faceNormalMm, cursorPointMm, toleranceMm);

  /** The neighbour bore or port axis passing nearest to the cursor, or null without one. */
  public function snapCoaxialAxisMm(cursorPointMm:Vec3, toleranceMm:Float = 2.0):Null<CoaxialSnap>
    return context?.coaxialAxis(cursorPointMm, toleranceMm);

  // --- Notifications --------------------------------------------------------------------------

  function refuse<T>(reason:String):Result<T, String> {
    message = reason;
    revision++;
    session.notifyAuthoringToolChanged();
    return Err(reason);
  }

  function changed():Void {
    revision++;
    session.notifyAuthoringToolChanged();
  }

  function ghostOthers():Void {
    session.notifyInContextEditChanged();
    final shown = scene;
    final id = occurrenceId;
    if (active && shown != null && id != null) BlueprintScene.applyInContextGhostHighlights(shown, session, id);
  }
}
