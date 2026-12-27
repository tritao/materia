package app.model;

import CadKit;
import app.core.editor.ObjectKindRegistry;
import app.editor.SelectionReference;
import app.editor.SelectionReference.PickedFace;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.EditorSceneCadSupport;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyResolver;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.scene.CadGeometryData;
import cadkit.scene.SketchDraftCodec;
import cadkit.scene.SketchDraftCodec.SketchDraftRecord;
import cadkit.sketch.ConstrainedSketch;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadFeatureEditing;
import cadkit.ui.CadSketchEditSession;
import haxeon.ui.editing.EditHistory.EditOperation;
import machinekit.process.cnc.StockSimulationSession;
import nativekit.scene.PerspectiveCamera.PerspectiveRay;
import nativekit.scene.PickResult;
import nativekit.scene.SceneView;
import projectkit.scene.SceneObjectData;

/** Ray picking, hover, face/edge selection, CAD history rollback, and sketch-draft lifecycle for `EditorScene`. */
class ScenePickingAndSketch {
  public static function runCadEdit(s:EditorScene,
      id:String, edit:(CadDocumentSession) -> Void, rollback:(CadDocumentSession) -> Void):Void {
    final session = s.requireCadSession(id);
    session.perform(edit);
    try syncCadSession(s, id) catch (error:Exception) {
      try {
        session.perform(rollback);
        syncCadSession(s, id);
      } catch (_:Exception) {
        // `error` is what is reported.
      }
      throw error;
    }
  }

  public static function applyConstrainedSketchSnapshot(session:CadDocumentSession,
      featureId:Int, sketch:ConstrainedSketch):Void {
    final candidate = session.document.featureById(featureId);
    final feature = candidate as? ConstrainedSketchFeature
      ?? throw Exception("constrained sketch feature is no longer available");
    feature.replaceSketch(sketch);
    session.document.recompute();
  }

  public static function syncCadSession(s:EditorScene, id:String):Void {
    final item = s.requiredObject(id);
    final session = s.requireCadSession(id);
    s.presentation.faceHoverIndexes.remove(id);
    s.setGeometryData(s.runtimeFor(id).geometry, session.geometry());
    final values = session.model.sceneDimensions();
    // Scene persistence requires strictly positive authored dimensions, while a
    // valid CAD result can be planar or have kernel-scale numerical thickness.
    item.width = Math.max(Math.abs(values.width), 0.000001);
    item.height = Math.max(Math.abs(values.height), 0.000001);
    item.depth = Math.max(Math.abs(values.depth), 0.000001);
    final fingerprint = s.selectedCadFaceFingerprint;
    if (id == s.selectedId && fingerprint != null) {
      final priorIndex = s.selectedCadFaceIndex;
      var index = -1;
      try index = remapSelectedCadFace(s, session,
        s.selectedCadFace, fingerprint) catch (_:Exception) clearSelectedCadFace(s);
      if (index < 0) clearSelectedCadFace(s);
      if (priorIndex != index) {
        s.selection.changed(s);
      }
    }
    s.publish();
  }

  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public static function advanceCadMeshRefinement(s:EditorScene):Bool {
    var requestFrame = false;
    final refined:Array<String> = [];
    for (id => value in s.cadSessions) {
      final session = value;
      if (session == null || !session.needsGeometryRefinement()) continue;
      if (session.requestRefinementFrame()) {
        requestFrame = true;
      } else if (session.refinePublishedGeometry()) {
        refined.push(id);
      }
    }
    for (id in refined) syncCadSession(s, id);
    return requestFrame;
  }

  /** Find the selected face again after a recompute: by its topological name, then its geometry (TopologyResolver). */
  public static function remapSelectedCadFace(s:EditorScene,
      session:CadDocumentSession,
      priorFace:Null<Shape>, fingerprint:TopologyFingerprint):Int {
    if (priorFace == null) return -1;
    final output = session.document.outputFeatureOrNull();
    final resultShape = output?.currentShape();
    if (resultShape == null) return -1;
    var index = -1;
    final resolution = TopologyResolver.resolve(resultShape, fingerprint, CadKit.ShapeKind.Face, priorFace);
    if (resolution.state == ReferenceState.Resolved) index = resolution.index;
    if (index < 0) return -1;
    final currentFace = resultShape.subshape(CadKit.ShapeKind.Face, index);
    try {
      final currentFingerprint = session.model.faceFingerprint(index);
      final previousFace = s.selectedCadFace;
      previousFace?.close();
      s.selection.selectedCadFace = currentFace;
      s.selection.selectedCadFaceIndex = index;
      s.selection.selectedCadFaceFingerprint = currentFingerprint;
      session.selectedTopology = currentFingerprint;
      return index;
    } catch (error:Exception) {
      currentFace.close();
      throw error;
    }
  }

  static function installSelectedCadFace(s:EditorScene,
      session:CadDocumentSession, face:Shape, index:Int, x:Float, y:Float):Void {
    try {
      final fingerprint = session.model.faceFingerprint(index);
      final previousFace = s.selectedCadFace;
      previousFace?.close();
      s.selection.selectedCadFace = face;
      s.selection.selectedCadFaceIndex = index;
      s.selection.selectedCadFaceFingerprint = fingerprint;
      s.selection.selectedCadFaceX = x;
      s.selection.selectedCadFaceY = y;
      session.selectedTopology = fingerprint;
    } catch (error:Exception) {
      face.close();
      throw error;
    }
  }

  public static function clearSelectedCadFace(s:EditorScene):Void {
    s.setPartEdgeSelection([], null);
    s.selection.selectedCadEdgeIndex = -1;
    final session = s.cadSessions.get(s.selectedId);
    if (session != null) session.selectedTopology = null;
    final previousFace = s.selectedCadFace;
    previousFace?.close();
    s.selection.selectedCadFace = null;
    s.selection.selectedCadFaceIndex = -1;
    s.selection.selectedCadFaceFingerprint = null;
    s.selection.selectedCadFaceX = 0.0;
    s.selection.selectedCadFaceY = 0.0;
    s.selection.pickedFace = null;
  }

  public static function cadFeatureNames(s:EditorScene, id:String):Array<String> {
    final item = s.object(id);
    if (item == null || !EditorScene.isCadKind(item.kind)) return [];
    return s.requireCadSession(id).model.featureNames();
  }

  public static function cadFeatureCount(s:EditorScene, id:String):Int {
    final item = s.object(id);
    return item == null || !EditorScene.isCadKind(item.kind) ? 0 : s.requireCadSession(id).document.featureCount();
  }

  /** A tree row's text: the feature's label (or its type), led by its group; suppressed and rolled-back steps say so. */
  public static function cadFeatureNameAt(s:EditorScene, id:String, index:Int):String {
    final item = s.object(id);
    if (item == null || !EditorScene.isCadKind(item.kind)) return "Feature";
    final document = s.requireCadSession(id).document;
    final feature = document.featureAt(index);
    var name = feature.label != "" ? feature.label : feature.serializationType();
    if (feature.group != "") name = feature.group + " · " + name;
    if (!feature.active) return "Inactive · " + name;
    return document.rollbackIndex >= 0 && index > document.rollbackIndex ? "Rolled back · " + name : name;
  }

  /** The history row selected in the tree for CAD object `id`, or -1. */
  static function selectedCadFeatureIndex(s:EditorScene, id:String):Int {
    final key = s.selectedFeatureKey;
    if (s.selectedId != id || key == null) return -1;
    final pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return -1;
    final index = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    final count = s.requireCadSession(id).document.featureCount();
    return index == null || index < 0 || index >= count ? -1 : index;
  }

  /** A generated part's step, from its source id (`occurrence#featureId`): the scene object and the document feature. */
  static function historyStep(s:EditorScene,
      sourceId:String):Null<{object:String, occurrence:String, featureId:Int}> {
    final map = s.sourceMap;
    if (map == null) return null;
    for (feature in map.features) {
      if (feature.id != sourceId) continue;
      final objectId = "project:" + feature.occurrence, pair = sourceId.splitOnceLast("#");
      final featureId = pair == null ? null : (switch Int.parse(pair.after.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (featureId == null || !s.histories.has(objectId) || s.object(objectId) == null) return null;
      return {object: objectId, occurrence: feature.occurrence, featureId: featureId};
    }
    return null;
  }

  /** Whether the generated part owning step `sourceId` can be shown as it stood after that step. */
  public static function canRollBackToStep(s:EditorScene, sourceId:String):Bool {
    final step = historyStep(s, sourceId);
    if (step == null) return false;
    final index = s.histories.featureIndex(step.object, step.featureId);
    return index >= 0 && index != s.histories.shownIndex(step.object);
  }

  /** Show the part as it stood after step `sourceId`. View state: no undo entry, nothing saved. */
  public static function rollBackToStep(s:EditorScene, sourceId:String):Bool {
    final step = historyStep(s, sourceId);
    if (step == null || !canRollBackToStep(s, sourceId)) return false;
    s.histories.session(step.object).rollTo(s.histories.featureIndex(step.object, step.featureId));
    showHistory(s, step.object, step.occurrence);
    return true;
  }

  public static function rollHistoryForward(s:EditorScene, objectId:String):Bool {
    if (!s.isHistoryRolledBack(objectId)) return false;
    s.histories.session(objectId).rollTo(-1);
    showHistory(s, objectId, objectId.removePrefix("project:"));
    return true;
  }

  static function showHistory(s:EditorScene, objectId:String, occurrence:String):Void {
    final session = s.histories.session(objectId);
    s.presentation.faceHoverIndexes.remove(objectId);
    s.setGeometryData(s.runtimeFor(objectId).geometry, session.geometry());
    if (s.selectedId == objectId) clearSelectedCadFace(s);
    final map = s.sourceMap;
    if (map != null) s.histories.restyleSteps(objectId, occurrence, map);
    s.publish();
  }

  /** A history row other than the one the view already ends at is selected. */
  public static function canRollBackToSelectedFeature(s:EditorScene):Bool {
    final item = s.object(s.selectedId);
    if (item == null || item.kind != "cad-part" || s.activeSketchEdit != null) return false;
    final index = selectedCadFeatureIndex(s, s.selectedId);
    if (index < 0) return false;
    final document = s.requireCadSession(s.selectedId).document;
    return index != (document.rollbackIndex < 0 ? document.featureCount() - 1 : document.rollbackIndex);
  }

  /** Show the part as it stood after the selected feature. View state: it adds nothing to undo history and is not saved. */
  public static function rollBackToSelectedFeature(s:EditorScene):Bool {
    if (!canRollBackToSelectedFeature(s)) return false;
    final id = s.selectedId;
    s.requireCadSession(id).rollTo(selectedCadFeatureIndex(s, id));
    syncCadSession(s, id);
    return true;
  }

  public static function canRollForward(s:EditorScene):Bool {
    final item = s.object(s.selectedId);
    return item != null && item.kind == "cad-part"
      && s.activeSketchEdit == null && s.requireCadSession(s.selectedId).document.rollbackIndex >= 0;
  }

  public static function rollForward(s:EditorScene):Bool {
    if (!canRollForward(s)) return false;
    final id = s.selectedId;
    s.requireCadSession(id).rollTo(-1);
    syncCadSession(s, id);
    return true;
  }

  /** Start a blank sketch draft without adding an unevaluated feature to the document. */
  public static function createSketch(s:EditorScene):Bool {
    if (!s.canCreateSketch()) return false;
    final id = s.selectedId;
    final session = s.requireCadSession(id);
    clearSelectedCadFace(s);
    s.selection.selectedFeatureKey = null;
    final plane = Plane.XY();
    openCadSketch(s, id, session.beginNewSketchEdit(plane, "mm"), plane);
    s.refreshSelectionRevision();
    return true;
  }

  /**
   * Starts dragging sketch point `pointId` of the active draft (plan C5.3); false when there is no draft or no
   * such point. `dragSketchDraftPoint` previews, `endSketchDraftPointDrag` keeps the result or restores the draft.
   */
  public static function beginSketchDraftPointDrag(s:EditorScene, pointId:String):Bool {
    final draft = s.activeSketchEdit;
    if (draft == null) return false;
    for (point in draft.sketch.snapshot().points()) {
      if (point.id == pointId) {
        s.sketchPointDrag = pointId;
        return true;
      }
    }
    return false;
  }

  /** Pulls the dragged sketch point towards (x, y) on the sketch plane, as far as the draft's constraints allow. */
  public static function dragSketchDraftPoint(s:EditorScene, x:Float, y:Float):Bool {
    final draft = s.activeSketchEdit;
    final pointId = s.sketchPointDrag;
    if (draft == null || pointId == null || !Math.isFinite(x) || !Math.isFinite(y)) return false;
    final moved = draft.sketch.dragPreview([pointId => [x, y]]);
    s.sketchController.changed();
    return moved;
  }

  /** Ends a sketch point drag: `keep` makes the dragged shape the draft's, otherwise the draft is restored. */
  public static function endSketchDraftPointDrag(s:EditorScene, keep:Bool):Void {
    final draft = s.activeSketchEdit;
    if (s.sketchPointDrag == null) return;
    s.sketchPointDrag = null;
    if (draft != null) {
      if (keep) draft.sketch.commitDrag();
      else draft.sketch.cancelDrag();
    }
    s.sketchController.changed();
  }

  /** The draft point nearest (x, y) on the sketch plane within `radius`, from the current solution; null if none. */
  public static function sketchDraftPointNear(s:EditorScene, x:Float, y:Float, radius:Float):Null<String> {
    final sketch = s.sketchController.snapshot();
    if (sketch == null) return null;
    final solution = s.sketchController.solution();
    var best:Null<String> = null;
    var bestDistance = radius;
    for (point in sketch.points()) {
      var at = [point.x, point.y];
      if (solution != null) {
        try at = solution.point(point.id) catch (_:Exception) {
          // A point the solution does not hold is picked where the sketch has it.
        }
      }
      final d = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
      if (d <= bestDistance) {
        best = point.id;
        bestDistance = d;
      }
    }
    return best;
  }

  public static function canBeginSelectedSketchEdit(s:EditorScene):Bool {
    final key = s.selectedFeatureKey;
    if (s.activeSketchEdit != null || key == null) return false;
    final pair = key.splitOnce(":feature:");
    if (pair == null) return false;
    final index = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return false;
    try {
      final feature = s.requireCadSession(s.selectedId).document.featureAt(index);
      return feature.active && (feature is ConstrainedSketchFeature);
    } catch (_:Exception) {
      return false;
    }
  }

  public static function beginSelectedSketchEdit(s:EditorScene):Bool {
    if (!canBeginSelectedSketchEdit(s)) return false;
    final key = s.selectedFeatureKey;
    if (key == null) return false;
    final pair = key.splitOnce(":feature:");
    if (pair == null) return false;
    final index = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return false;
    final draft = s.requireCadSession(s.selectedId).beginSketchEdit(index);
    final feature = draft.feature ?? throw "Sketch draft has no constrained sketch feature";
    openCadSketch(s, s.selectedId, draft, feature.workplane());
    s.refreshSelectionRevision();
    return true;
  }

  public static function openCadSketch(s:EditorScene, id:String, session:CadSketchEditSession, plane:Plane):Void {
    final units = session.draft.editor.peek().units;
    s.sketchController.open(session.draft, () -> {
      final item = s.object(id);
      var rotation:Null<Array<Float>> = item?.rotation;
      if (rotation != null && rotation.length != 4) rotation = null;
      return cadkit.sketch.edit.SketchSpace(plane, units,
        item == null ? null : Vector(item.x, item.y, item.z), rotation);
    });
    s.activeSketchEdit = session;
    s.activeSketchObjectId = id;
  }

  public static function closeCadSketch(s:EditorScene):Void {
    s.sketchController.close();
    s.activeSketchEdit = null;
    s.activeSketchObjectId = null;
    s.sketchPointDrag = null;
  }

  public static function restoreSketchDraft(s:EditorScene, owner:SceneObjectData):Void {
    final encoded = owner.sketchDraft;
    if (encoded == null) return;
    final restored:SketchDraftRecord = SketchDraftCodec.decode(encoded);
    final session = s.requireCadSession(owner.id);
    if (restored.featureIndex < 0) {
      if (!ObjectKindRegistry.require(owner.type).supportsSketchEdit())
        throw "new sketch drafts require a generic CAD part";
      openCadSketch(s, owner.id, session.beginNewSketchEdit(restored.sketch.plane, restored.sketch.units,
        restored.sketch),
        restored.sketch.plane);
      s.selection.selectedFeatureKey = null;
    } else {
      if (restored.featureIndex >= session.document.featureCount()) throw "sketch draft references a missing feature";
      final feature = session.document.featureAt(restored.featureIndex);
      final sketchFeature = feature as? ConstrainedSketchFeature;
      if (sketchFeature == null
        || !sketchFeature.active) {
        throw "sketch draft must reference an active constrained sketch feature";
      }
      openCadSketch(s, owner.id, session.beginSketchEdit(restored.featureIndex, restored.sketch),
        sketchFeature.workplane());
      s.selection.selectedFeatureKey = owner.id + ":feature:" + restored.featureIndex;
    }
    s.selection.selectedId = owner.id;
    s.savedSketchDraftRevision = s.sketchController.sketchDraftRevision;
    s.savedSketchDraftPresent = true;
    s.refreshSelectionRevision();
  }

  public static function sketchDraftFeatureIndex(s:EditorScene, draft:CadSketchEditSession):Int {
    if (draft.feature == null) return -1;
    final ownerId = s.activeSketchObjectId;
    if (ownerId == null) throw "sketch draft has no owning CAD object";
    final session = s.requireCadSession(ownerId);
    for (index in 0...session.document.featureCount()) {
      if (session.document.featureAt(index)
        == draft.feature) {
        return index;
      }
    }
    throw "sketch draft feature is no longer in its document";
  }

  public static function cancelSelectedSketchEdit(s:EditorScene):Bool {
    final project = s.part;
    if (project != null && project.editingSketch) {
      project.cancelSketch();
      return true;
    }
    if (s.activeSketchEdit == null) return false;
    closeCadSketch(s);
    s.refreshSelectionRevision();
    return true;
  }

  public static function applySelectedSketchEdit(s:EditorScene):Bool {
    final project = s.part;
    if (project != null) {
      return switch project.applySketch() {
        case Ok(_): true;
        case Err(_): false;
      };
    }
    final draft = s.activeSketchEdit;
    if (draft == null) return false;
    final id = s.activeSketchObjectId;
    if (id == null || s.object(id) == null) throw "sketch draft owner is no longer in the scene";
    final ownerId = id;
    if (!s.canApplySelectedSketchEdit()) throw "sketch draft needs a solved, closed profile before it can be applied";

    final existingFeature = draft.feature;
    if (existingFeature == null) {
      final feature = ConstrainedSketchFeature(draft.sketch.snapshot());
      if (!CadFeatureEditing.addCadFeature(s, ownerId, "Create constrained sketch", feature)) return false;
      CadFeatureEditing.selectCadFeature(s, ownerId, feature);
      closeCadSketch(s);
      s.refreshSelectionRevision();
      return true;
    }

    final beforeSketch = existingFeature.sketch();
    final afterSketch = draft.sketch.snapshot();
    final featureId = existingFeature.id.toInt();
    final operation = EditOperation("Edit constrained sketch", () -> {
      runCadEdit(s, ownerId,
        session -> applyConstrainedSketchSnapshot(session, featureId, afterSketch),
        session -> applyConstrainedSketchSnapshot(session, featureId, beforeSketch));
    }, () -> {
      runCadEdit(s, ownerId,
        session -> applyConstrainedSketchSnapshot(session, featureId, beforeSketch),
        session -> applyConstrainedSketchSnapshot(session, featureId, afterSketch));
    });
    s.document.apply(operation);
    closeCadSketch(s);
    s.refreshSelectionRevision();
    return true;
  }

  /**
   * World point (metres) where a ray first meets any displayed surface, selectable
   * or not (generated children, presentation-only nodes), or null on a miss.
   */
  public static function surfaceHitRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay):Null<Array<Float>> {
    s.refreshPresentationIfStale();
    final hit = s.spatial.pickRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY,
      ray.directionZ);
    final x = hit.worldX();
    final y = hit.worldY();
    final z = hit.worldZ();
    if (hit.node().stableValue() == 0 || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    return [x, y, z];
  }

  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public static function pickHitRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay, edgeAngularTolerance:Float = 0):{
        edge:Bool,
        face:Int,
        id:String,
        x:Float,
        y:Float,
        z:Float
      } {
    s.refreshPresentationIfStale();
    final hit = edgeAngularTolerance > 0 ? s.spatial.pickRayWithViewEdges(view, {
      originX: ray.originX,
      originY: ray.originY,
      originZ: ray.originZ,
      directionX: ray.directionX,
      directionY: ray.directionY,
      directionZ: ray.directionZ
    }, edgeAngularTolerance) : s.spatial.pickRayWithView(view,
      ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY, ray.directionZ);
    final edge = hit.subelement() >= 0 && (hit.subelement() & 0x40000000) != 0;
    return {
      edge: edge,
      face: edge ? -1 : hit.subelement(),
      id: idForHit(s, hit),
      x: hit.worldX(),
      y: hit.worldY(),
      z: hit.worldZ()
    };
  }

  public static function selectRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0, toggle:Bool = false):String {
    s.refreshPresentationIfStale();
    return selectHit(s, edgeAngularTolerance > 0.0 ? s.spatial.pickRayWithViewEdges(view, {
      originX: ray.originX,
      originY: ray.originY,
      originZ: ray.originZ,
      directionX: ray.directionX,
      directionY: ray.directionY,
      directionZ: ray.directionZ
    }, edgeAngularTolerance) : s.spatial.pickRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ), toggle);
  }

  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public static function selectPickedRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String {
    s.refreshPresentationIfStale();
    final hit = edgeAngularTolerance > 0.0 ? s.spatial.pickRayWithViewEdges(view, {
      originX: ray.originX,
      originY: ray.originY,
      originZ: ray.originZ,
      directionX: ray.directionX,
      directionY: ray.directionY,
      directionZ: ray.directionZ
    }, edgeAngularTolerance) : s.spatial.pickRayWithView(view,
      ray.originX, ray.originY, ray.originZ, ray.directionX, ray.directionY, ray.directionZ);
    final id = idForHit(s, hit);
    s.select(id);
    final previous = s.selection.pickedFace;
    final overlay = s.presentation.sourceFaces.face(hit.node());
    s.selection.pickedFace = pickedFaceOf(s, id, s.object(id), hit, overlay >= 0 ? overlay : hit.subelement());
    final focused = syncPartPick(s, id);
    if (focused || !samePickedFace(previous, s.selection.pickedFace)) s.selection.changed(s);
    return id;
  }

  public static function pickRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String {
    s.refreshPresentationIfStale();
    return idForHit(s, edgeAngularTolerance > 0.0 ? s.spatial.pickRayWithViewEdges(view, {
      originX: ray.originX,
      originY: ray.originY,
      originZ: ray.originZ,
      directionX: ray.directionX,
      directionY: ray.directionY,
      directionZ: ray.directionZ
    }, edgeAngularTolerance) : s.spatial.pickRayWithView(view,
      ray.originX,
      ray.originY,
      ray.originZ,
      ray.directionX,
      ray.directionY,
      ray.directionZ));
  }

  public static function selectAtXY(s:EditorScene, x:Float, y:Float):String {
    s.refreshPresentationIfStale();
    return selectHit(s, s.spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0));
  }

  public static function selectAtRay(s:EditorScene,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String {
    s.refreshPresentationIfStale();
    return selectHit(s, s.spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ));
  }

  public static function showPartEdges(s:EditorScene, id:String, indices:Array<Int>):Void {
    s.select(id);
    clearSelectedCadFace(s);
    final snapshot = s.object(id)?.meshSnapshot;
    final mesh = snapshot == null ? null : s.generatedGeometry.get(snapshot);
    if (mesh is CadGeometryData) setPartEdges(s, mesh, indices);
    s.selection.changed(s);
  }

  static function setPartEdges(s:EditorScene, cad:CadGeometryData, indices:Array<Int>):Void {
    s.selection.selectedCadEdgeIndex = indices.length == 0 ? -1 : indices[indices.length - 1];
    s.setPartEdgeSelection(indices.copy(),
      indices.length == 0 ? null : [for (index in indices) for (segment in cad.edgeSegments(index)) segment]);
  }

  public static function selectHit(s:EditorScene, hit:PickResult, toggle:Bool = false):String {
    final prior = s.partEdgeIndices;
    final previousFace = s.selectedCadFaceIndex;
    final previousEdge = s.selectedCadEdgeIndex;
    final id = idForHit(s, hit);
    // A missed toggle must leave the current edge set intact.
    if ((s.part?.pickingEdges == true || (toggle && prior.length > 0))
      && (id != s.selectedId || hit.subelement() < 0 || (hit.subelement() & 0x40000000) == 0)) {
      return s.selectedId;
    }
    // Keep a selected feature-tree row while picking a replacement face on the same part.
    if (id != s.selectedId || (s.activeSketchEdit != null && s.selectedFeatureKey != null)) s.select(id);
    clearSelectedCadFace(s);
    final item = s.object(id);
    var subelement = hit.subelement();
    final sourceFace = s.presentation.sourceFaces.face(hit.node());
    if (sourceFace >= 0) subelement = sourceFace;
    // Stock meshes have no subelement ranges: the hit reports its triangle plus one.
    if (item != null && item.kind == StockSimulationSession.KIND
      && subelement > 0 && (subelement & 0x40000000) == 0) {
      s.stockSimulation(id).pick(subelement - 1);
    }
    if (item != null && (EditorScene.isCadKind(item.kind)
      || ObjectKindRegistry.require(item.kind).hasGeneratedGeometry()) && (subelement & 0x40000000) != 0) {
      s.selection.selectedCadEdgeIndex = (subelement & 0x3fffffff) - 1;
      final snapshot = item.meshSnapshot;
      final project = s.part;
      if (project != null && id == project.objectId && (!project.editingFeature || project.pickingReference
        || project.pickingEdges) && !project.rolledBack && snapshot != null) {
        final mesh = s.generatedGeometry.get(snapshot);
        if (mesh is CadGeometryData) {
          final cad = mesh;
          final index = s.selectedCadEdgeIndex;
          final next = (toggle || project.pickingEdges) && !project.pickingReference ? prior.copy() : [];
          if (!next.remove(index)) next.push(index);
          setPartEdges(s, cad, next);
        }
      }
    } else if (item != null && EditorScene.isCadKind(item.kind) && subelement >= 0) {
      final session = s.requireCadSession(id);
      try {
        final index = hit.subelement();
        final output = session.document.outputFeatureOrNull();
        final shape = output?.currentShape();
        if (shape == null) throw "CAD output has no evaluated faces";
        final face = shape.subshape(CadKit.ShapeKind.Face, index);
        installSelectedCadFace(s, session, face, index, hit.worldX() - item.x, hit.worldY() - item.y);
      } catch (_:Exception) {
        clearSelectedCadFace(s);
      }
    }
    final sources = s.sourceMap;
    if (item != null && item.kind == "cad-preview" && sources != null && subelement >= 0
      && (subelement & 0x40000000) == 0 && sources.features.any(feature -> "project:" + feature.occurrence
      == id)) {
      s.selection.selectedCadFaceIndex = subelement;
    }
    final previousPicked = s.selection.pickedFace;
    s.selection.pickedFace = pickedFaceOf(s, id, item, hit, subelement);
    final focused = syncPartPick(s, id);
    if (focused || prior.length != s.partEdgeIndices.length || previousFace != s.selectedCadFaceIndex
      || previousEdge != s.selectedCadEdgeIndex
      || !samePickedFace(previousPicked, s.selection.pickedFace)) {
      s.selection.changed(s);
    }
    return id;
  }

  /**
   * The face a click landed on, for the status bar: the hit's face index (a CAD-document part's own index when it has one) with the
   * hit point in the part's frame and, for a CAD part, the face's persistent name. Null for a click on nothing, an edge, or a stock mesh.
   */
  static function pickedFaceOf(s:EditorScene,
      id:String, item:Null<EditorSceneObject>, hit:PickResult, subelement:Int):Null<PickedFace> {
    if (item == null || id == "scene" || subelement < 0 || (subelement & 0x40000000) != 0
      || item.kind == StockSimulationSession.KIND) {
      return null;
    }
    final index = EditorScene.isCadKind(item.kind) ? s.selectedCadFaceIndex : subelement;
    if (index < 0) return null;
    var point:Null<Array<Float>> = null;
    try {
      final node = s.info(id).worldTransform();
      point = SelectionReference.localPointMm([for (i in 0...16) node.element(i)], hit.worldX(), hit.worldY(),
        hit.worldZ());
    } catch (_:Exception) {
      // Leave the local hit point null when the node transform is unavailable.
    }
    var name:Null<String> = null;
    if (EditorScene.isCadKind(item.kind)) {
      try {
        final output = s.requireCadSession(id).document.outputFeatureOrNull();
        final shape = output?.currentShape();
        if (shape != null
          && index < shape.subshapeCount(CadKit.ShapeKind.Face)) {
          name = shape.elementName(CadKit.ShapeKind.Face, index);
        }
      } catch (_:Exception) {
        // Leave the face name null when the CAD output shape is unavailable.
      }
    }
    final project = s.part;
    if (project != null && id == project.objectId) name = project.faceName(index);
    return PickedFace(index, point, name);
  }

  static function syncPartPick(s:EditorScene, id:String):Bool {
    final project = s.part;
    if (project == null) return false;
    return project.focusPickedFace(id == project.objectId ? (s.pickedFace?.index ?? -1) : -1);
  }

  static function samePickedFace(a:Null<PickedFace>, b:Null<PickedFace>):Bool return a?.same(b) ?? b == null;

  static function idForHit(s:EditorScene, hit:PickResult):String {
    var id = s.bridge.idForNode(hit.node());
    if (id == null) id = s.presentation.sourceFaces.owner(hit.node());
    return id ?? "scene";
  }

  /** Orthographic world-space picking against the same published geometry. */
  public static function pick(s:EditorScene, x:Float, y:Float):String {
    s.refreshPresentationIfStale();
    final hit = s.spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0);
    return idForHit(s, hit);
  }

  /** Pick the object and CAD face used by the viewport hover presentation. */
  public static function hoverHit(s:EditorScene, x:Float, y:Float):{id:String, faceIndex:Int} {
    return hoverHitRay(s, x, y, 1000001.0, 0.0, 0.0, -1.0);
  }

  /** Perspective variant of hoverHit, using the same presented geometry. */
  public static function hoverHitRay(s:EditorScene,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } {
    s.refreshPresentationIfStale();
    return resolveHover(s, s.spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ));
  }

  /**
   * Hover hit against a presentation view. Use this while a simulation poses the scene: the plain
   * variant tests the authored placement, so the cursor would meet geometry that is no longer there.
   */
  public static function hoverHitRayWithView(s:EditorScene,
      view:SceneView,
      ray:PerspectiveRay):{
        id:String,
        faceIndex:Int
      } {
    s.refreshPresentationIfStale();
    return resolveHover(s, s.spatial.pickRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX,
      ray.directionY, ray.directionZ));
  }

  static function resolveHover(s:EditorScene, hit:PickResult):{id:String, faceIndex:Int} {
    final id = idForHit(s, hit);
    var faceIndex = -1;
    final item = s.object(id);
    final subelement = hit.subelement();
    if (item != null && EditorSceneCadSupport.isFaceHoverKind(item.kind) && (subelement & 0x40000000) == 0
      && subelement >= 0) {
      faceIndex = subelement;
      s.ensureFaceHoverPresentation(id, faceIndex);
    }
    return {id: id, faceIndex: faceIndex};
  }

  public static function pickRay(s:EditorScene,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String {
    s.refreshPresentationIfStale();
    final hit = s.spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ);
    return idForHit(s, hit);
  }
}
