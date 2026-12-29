package materia.cad.ui;

import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyResolver;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.scene.CadGeometryData;
import materia.cad.scene.SketchDraftCodec;
import materia.cad.scene.SketchDraftCodec.SketchDraftRecord;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.ui.CadFeatureEditing.CadFeatureSceneSurface;
import haxeon.ui.editing.EditHistory.EditOperation;
import materia.project.SceneSourceMap;
import nativekit.scene.GeometryData;
import materia.project.scene.SceneObjectData;

/**
 * Minimal scene hooks for CAD history rollback, face/edge selection, and sketch-draft lifecycle.
 * Implemented by `app.ui.EditorScene` alongside `CadFeatureSceneSurface`.
 */
interface CadSketchPickingSurface extends CadFeatureSceneSurface {
  public function selectedFeatureKeyValue():Null<String>;
  public function setSelectedFeatureKeyState(key:Null<String>):Void;
  public function activeSketchEditState():Null<CadSketchEditSession>;
  public function activeSketchObjectIdState():Null<String>;
  public function setActiveSketchEditState(session:Null<CadSketchEditSession>, objectId:Null<String>):Void;
  public function sketchPointDragState():Null<String>;
  public function setSketchPointDragState(pointId:Null<String>):Void;
  public function setSelectedIdValue(id:String):Void;
  public function markSketchDraftSaved(present:Bool, revision:Int):Void;
  public function clearPartEdgeAndFaceState():Void;
  public function setSelectedCadFaceState(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void;
  public function clearPickedFaceState():Void;
  public function setSelectedCadEdgeIndexValue(index:Int):Void;
  public function setPartEdgeState(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void;
  public function publishCadSessionGeometry(id:String, data:GeometryData, width:Float, height:Float,
      depth:Float):Void;
  public function publishCadHistoryGeometry(id:String, data:GeometryData):Void;
  public function forEachCadSession(visitor:(String, CadDocumentSession) -> Void):Void;
  public function partHistoriesRef():PartHistories;
  public function sourceMapRef():Null<SceneSourceMap>;
  public function notifySelectionChanged():Void;
  public function clearFaceHover(id:String):Void;
}

/**
 * CAD edit rollback, mesh refinement, face/edge picking, timeline history queries,
 * and constrained-sketch draft lifecycle operating on `CadSketchPickingSurface`.
 */
class CadSketchPicking {
  public static function applyCadEdit(s:CadSketchPickingSurface, id:String, label:String,
      redo:(CadDocumentSession) -> Void, undo:(CadDocumentSession) -> Void):Bool {
    s.setPendingChoiceState(null);
    return s.document.apply(EditOperation(label,
      () -> runCadEdit(s, id, CadReferenceRepair.offeringChoice(s, id, label, redo, undo), undo),
      () -> runCadEdit(s, id, undo, redo)));
  }

  @:borrowed public static function selectedCadFeature(s:CadSketchPickingSurface, id:String):Null<Feature> {
    final key = s.selectedFeatureKeyValue();
    if (s.selectedId != id || key == null) return null;
    final pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return null;
    final index:Null<Int> = switch Int.parse(pair.after.trim()) {
      case Ok(v): v;
      case Err(_): null;
    };
    if (index == null) return null;
    try {
      return s.cadSession(id).document.featureAt(index);
    } catch (_:Exception) {
      return null;
    }
  }

  public static function runCadEdit(s:CadSketchPickingSurface, id:String,
      edit:(CadDocumentSession) -> Void, rollback:(CadDocumentSession) -> Void):Void {
    final session = s.cadSession(id);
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

  public static function applyConstrainedSketchSnapshot(session:CadDocumentSession, featureId:Int,
      sketch:ConstrainedSketch):Void {
    final candidate = session.document.featureById(featureId);
    final feature = candidate as? ConstrainedSketchFeature
      ?? throw Exception("constrained sketch feature is no longer available");
    feature.replaceSketch(sketch);
    session.document.recompute();
  }

  public static function syncCadSession(s:CadSketchPickingSurface, id:String):Void {
    final session = s.cadSession(id);
    final dimensions = session.model.sceneDimensions();
    s.clearFaceHover(id);
    s.publishCadSessionGeometry(id, session.geometry(), dimensions.width, dimensions.height, dimensions.depth);
    final fingerprint = s.selectedCadFaceFingerprintValue();
    if (id == s.selectedId && fingerprint != null) {
      final priorIndex = s.selectedCadFaceIndex;
      var index = -1;
      try {
        index = remapSelectedCadFace(s, session, s.selectedCadFaceShape(), fingerprint);
      } catch (_:Exception) {
        clearSelectedCadFace(s);
      }
      if (index < 0) clearSelectedCadFace(s);
      if (priorIndex != index) s.notifySelectionChanged();
    }
  }

  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public static function advanceCadMeshRefinement(s:CadSketchPickingSurface):Bool {
    var requestFrame = false;
    final refined:Array<String> = [];
    s.forEachCadSession((id, session) -> {
      if (!session.needsGeometryRefinement()) return;
      if (session.requestRefinementFrame()) {
        requestFrame = true;
      } else if (session.refinePublishedGeometry()) {
        refined.push(id);
      }
    });
    for (id in refined) syncCadSession(s, id);
    return requestFrame;
  }

  /** Find the selected face again after a recompute: by its topological name, then its geometry (TopologyResolver). */
  public static function remapSelectedCadFace(s:CadSketchPickingSurface, session:CadDocumentSession,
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
      s.setSelectedCadFaceState(currentFace, index, s.selectedCadFaceX, s.selectedCadFaceY, currentFingerprint);
      session.selectedTopology = currentFingerprint;
      return index;
    } catch (error:Exception) {
      currentFace.close();
      throw error;
    }
  }

  public static function selectCadFaceHit(s:CadSketchPickingSurface, id:String, index:Int, x:Float, y:Float):Void {
    final session = s.cadSession(id);
    try {
      final output = session.document.outputFeatureOrNull();
      final shape = output?.currentShape();
      if (shape == null) throw "CAD output has no evaluated faces";
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      try {
        final fingerprint = session.model.faceFingerprint(index);
        s.setSelectedCadFaceState(face, index, x, y, fingerprint);
        session.selectedTopology = fingerprint;
      } catch (error:Exception) {
        face.close();
        throw error;
      }
    } catch (_:Exception) {
      clearSelectedCadFace(s);
    }
  }

  public static function clearSelectedCadFace(s:CadSketchPickingSurface):Void {
    s.setPartEdgeState([], null);
    s.setSelectedCadEdgeIndexValue(-1);
    final selected = s.sceneObject(s.selectedId);
    if (selected != null && s.isCadPart(selected.id)) {
      s.cadSession(selected.id).selectedTopology = null;
    }
    s.clearPartEdgeAndFaceState();
    s.clearPickedFaceState();
  }

  public static function setPartEdgesFromGeometry(s:CadSketchPickingSurface, mesh:Null<GeometryData>,
      indices:Array<Int>):Bool {
    if (mesh == null || !(mesh is CadGeometryData)) return false;
    final cad:CadGeometryData = mesh;
    s.setSelectedCadEdgeIndexValue(indices.length == 0 ? -1 : indices[indices.length - 1]);
    s.setPartEdgeState(indices.copy(),
      indices.length == 0 ? null : [for (index in indices) for (segment in cad.edgeSegments(index)) segment]);
    return true;
  }

  public static function cadFaceName(s:CadSketchPickingSurface, id:String, index:Int):Null<String> {
    if (!s.isCadPart(id)) return null;
    try {
      final output = s.cadSession(id).document.outputFeatureOrNull();
      final shape = output?.currentShape();
      if (shape != null && index < shape.subshapeCount(CadKit.ShapeKind.Face)) {
        return shape.elementName(CadKit.ShapeKind.Face, index);
      }
    } catch (_:Exception) {
      // Leave the face name null when the CAD output shape is unavailable.
    }
    return null;
  }

  public static function hasSourcePreviewOccurrence(s:CadSketchPickingSurface, id:String):Bool {
    final sources = s.sourceMapRef();
    return sources != null && sources.features.any(feature -> "project:" + feature.occurrence == id);
  }

  public static function cadFeatureNames(s:CadSketchPickingSurface, id:String):Array<String> {
    if (!s.isCadPart(id)) return [];
    return s.cadSession(id).model.featureNames();
  }

  public static function cadFeatureCount(s:CadSketchPickingSurface, id:String):Int {
    return s.isCadPart(id) ? s.cadSession(id).document.featureCount() : 0;
  }

  /** A tree row's text: the feature's label (or its type), led by its group; suppressed and rolled-back steps say so. */
  public static function cadFeatureNameAt(s:CadSketchPickingSurface, id:String, index:Int):String {
    if (!s.isCadPart(id)) return "Feature";
    final document = s.cadSession(id).document;
    final feature = document.featureAt(index);
    var name = feature.label != "" ? feature.label : feature.serializationType();
    if (feature.group != "") name = feature.group + " · " + name;
    if (!feature.active) return "Inactive · " + name;
    return document.rollbackIndex >= 0 && index > document.rollbackIndex ? "Rolled back · " + name : name;
  }

  /** The history row selected in the tree for CAD object `id`, or -1. */
  static function selectedCadFeatureIndex(s:CadSketchPickingSurface, id:String):Int {
    final key = s.selectedFeatureKeyValue();
    if (s.selectedId != id || key == null) return -1;
    final pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return -1;
    final index:Null<Int> = switch Int.parse(pair.after.trim()) {
      case Ok(v): v;
      case Err(_): null;
    };
    final count = s.cadSession(id).document.featureCount();
    return index == null || index < 0 || index >= count ? -1 : index;
  }

  /** A generated part's step, from its source id (`occurrence#featureId`): the scene object and the document feature. */
  static function historyStep(s:CadSketchPickingSurface,
      sourceId:String):Null<{
        object:String,
        occurrence:String,
        featureId:Int
      }> {
    final map = s.sourceMapRef();
    if (map == null) return null;
    final histories = s.partHistoriesRef();
    for (feature in map.features) {
      if (feature.id != sourceId) continue;
      final objectId = "project:" + feature.occurrence;
      final pair = sourceId.splitOnceLast("#");
      final featureId:Null<Int> = pair == null ? null : switch Int.parse(pair.after.trim()) {
        case Ok(v): v;
        case Err(_): null;
      };
      if (featureId == null || !histories.has(objectId) || s.sceneObject(objectId) == null) return null;
      return {object: objectId, occurrence: feature.occurrence, featureId: featureId};
    }
    return null;
  }

  /** Whether the generated part owning step `sourceId` can be shown as it stood after that step. */
  public static function canRollBackToStep(s:CadSketchPickingSurface, sourceId:String):Bool {
    final step = historyStep(s, sourceId);
    if (step == null) return false;
    final histories = s.partHistoriesRef();
    final index = histories.featureIndex(step.object, step.featureId);
    return index >= 0 && index != histories.shownIndex(step.object);
  }

  /** Show the part as it stood after step `sourceId`. View state: no undo entry, nothing saved. */
  public static function rollBackToStep(s:CadSketchPickingSurface, sourceId:String):Bool {
    final step = historyStep(s, sourceId);
    if (step == null || !canRollBackToStep(s, sourceId)) return false;
    final histories = s.partHistoriesRef();
    histories.session(step.object).rollTo(histories.featureIndex(step.object, step.featureId));
    showHistory(s, step.object, step.occurrence);
    return true;
  }

  public static function rollHistoryForward(s:CadSketchPickingSurface, objectId:String):Bool {
    if (!s.isHistoryRolledBack(objectId)) return false;
    s.partHistoriesRef().session(objectId).rollTo(-1);
    showHistory(s, objectId, objectId.removePrefix("project:"));
    return true;
  }

  static function showHistory(s:CadSketchPickingSurface, objectId:String, occurrence:String):Void {
    final histories = s.partHistoriesRef();
    final session = histories.session(objectId);
    s.clearFaceHover(objectId);
    if (s.selectedId == objectId) clearSelectedCadFace(s);
    final map = s.sourceMapRef();
    if (map != null) histories.restyleSteps(objectId, occurrence, map);
    s.publishCadHistoryGeometry(objectId, session.geometry());
  }

  /** A history row other than the one the view already ends at is selected. */
  public static function canRollBackToSelectedFeature(s:CadSketchPickingSurface):Bool {
    final item = s.sceneObject(s.selectedId);
    if (item == null || item.kind != "cad-part" || s.activeSketchEditState() != null) return false;
    final index = selectedCadFeatureIndex(s, s.selectedId);
    if (index < 0) return false;
    final document = s.cadSession(s.selectedId).document;
    return index != (document.rollbackIndex < 0 ? document.featureCount() - 1 : document.rollbackIndex);
  }

  /** Show the part as it stood after the selected feature. View state: it adds nothing to undo history and is not saved. */
  public static function rollBackToSelectedFeature(s:CadSketchPickingSurface):Bool {
    if (!canRollBackToSelectedFeature(s)) return false;
    final id = s.selectedId;
    s.cadSession(id).rollTo(selectedCadFeatureIndex(s, id));
    syncCadSession(s, id);
    return true;
  }

  public static function canRollForward(s:CadSketchPickingSurface):Bool {
    final item = s.sceneObject(s.selectedId);
    return item != null && item.kind == "cad-part"
      && s.activeSketchEditState() == null && s.cadSession(s.selectedId).document.rollbackIndex >= 0;
  }

  public static function rollForward(s:CadSketchPickingSurface):Bool {
    if (!canRollForward(s)) return false;
    final id = s.selectedId;
    s.cadSession(id).rollTo(-1);
    syncCadSession(s, id);
    return true;
  }

  /** Start a blank sketch draft without adding an unevaluated feature to the document. */
  public static function createSketch(s:CadSketchPickingSurface):Bool {
    if (!s.canCreateSketch()) return false;
    final id = s.selectedId;
    final session = s.cadSession(id);
    clearSelectedCadFace(s);
    s.setSelectedFeatureKeyState(null);
    final plane = Plane.XY();
    openCadSketch(s, id, session.beginNewSketchEdit(plane, "mm"), plane);
    s.refreshSelectionRevision();
    return true;
  }

  /**
   * Starts dragging sketch point `pointId` of the active draft (plan C5.3); false when there is no draft or no
   * such point. `dragSketchDraftPoint` previews, `endSketchDraftPointDrag` keeps the result or restores the draft.
   */
  public static function beginSketchDraftPointDrag(s:CadSketchPickingSurface, pointId:String):Bool {
    final draft = s.activeSketchEditState();
    if (draft == null) return false;
    for (point in draft.sketch.snapshot().points()) {
      if (point.id == pointId) {
        s.setSketchPointDragState(pointId);
        return true;
      }
    }
    return false;
  }

  /** Pulls the dragged sketch point towards (x, y) on the sketch plane, as far as the draft's constraints allow. */
  public static function dragSketchDraftPoint(s:CadSketchPickingSurface, x:Float, y:Float):Bool {
    final draft = s.activeSketchEditState();
    final pointId = s.sketchPointDragState();
    if (draft == null || pointId == null || !Math.isFinite(x) || !Math.isFinite(y)) return false;
    final moved = draft.sketch.dragPreview([pointId => [x, y]]);
    s.sketchControllerRef().changed();
    return moved;
  }

  /** Ends a sketch point drag: `keep` makes the dragged shape the draft's, otherwise the draft is restored. */
  public static function endSketchDraftPointDrag(s:CadSketchPickingSurface, keep:Bool):Void {
    final draft = s.activeSketchEditState();
    if (s.sketchPointDragState() == null) return;
    s.setSketchPointDragState(null);
    if (draft != null) {
      if (keep) draft.sketch.commitDrag();
      else draft.sketch.cancelDrag();
    }
    s.sketchControllerRef().changed();
  }

  /** The draft point nearest (x, y) on the sketch plane within `radius`, from the current solution; null if none. */
  public static function sketchDraftPointNear(s:CadSketchPickingSurface, x:Float, y:Float,
      radius:Float):Null<String> {
    final controller = s.sketchControllerRef();
    final sketch = controller.snapshot();
    if (sketch == null) return null;
    final solution = controller.solution();
    var best:Null<String> = null;
    var bestDistance = radius;
    for (point in sketch.points()) {
      var at = [point.x, point.y];
      if (solution != null) {
        try {
          at = solution.point(point.id);
        } catch (_:Exception) {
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

  public static function canBeginSelectedSketchEdit(s:CadSketchPickingSurface):Bool {
    final key = s.selectedFeatureKeyValue();
    if (s.activeSketchEditState() != null || key == null) return false;
    final pair = key.splitOnce(":feature:");
    if (pair == null) return false;
    final index:Null<Int> = switch Int.parse(pair.after.trim()) {
      case Ok(v): v;
      case Err(_): null;
    };
    if (index == null) return false;
    try {
      final feature = s.cadSession(s.selectedId).document.featureAt(index);
      return feature.active && (feature is ConstrainedSketchFeature);
    } catch (_:Exception) {
      return false;
    }
  }

  public static function beginSelectedSketchEdit(s:CadSketchPickingSurface):Bool {
    if (!canBeginSelectedSketchEdit(s)) return false;
    final key = s.selectedFeatureKeyValue();
    if (key == null) return false;
    final pair = key.splitOnce(":feature:");
    if (pair == null) return false;
    final index:Null<Int> = switch Int.parse(pair.after.trim()) {
      case Ok(v): v;
      case Err(_): null;
    };
    if (index == null) return false;
    final draft = s.cadSession(s.selectedId).beginSketchEdit(index);
    final feature = draft.feature ?? throw "Sketch draft has no constrained sketch feature";
    openCadSketch(s, s.selectedId, draft, feature.workplane());
    s.refreshSelectionRevision();
    return true;
  }

  public static function openCadSketch(s:CadSketchPickingSurface, id:String, session:CadSketchEditSession,
      plane:Plane):Void {
    final units = session.draft.editor.peek().units;
    s.sketchControllerRef().open(session.draft, () -> {
      final item = s.sceneObject(id);
      var rotation:Null<Array<Float>> = item?.rotation;
      if (rotation != null && rotation.length != 4) rotation = null;
      return SketchSpace(plane, units, item == null ? null : Vector(item.x, item.y, item.z), rotation);
    });
    s.setActiveSketchEditState(session, id);
  }

  public static function closeCadSketch(s:CadSketchPickingSurface):Void {
    s.sketchControllerRef().close();
    s.setActiveSketchEditState(null, null);
    s.setSketchPointDragState(null);
  }

  public static function restoreSketchDraft(s:CadSketchPickingSurface, owner:SceneObjectData):Void {
    final encoded = owner.sketchDraft;
    if (encoded == null) return;
    final restored:SketchDraftRecord = SketchDraftCodec.decode(encoded);
    final session = s.cadSession(owner.id);
    if (restored.featureIndex < 0) {
      if (!s.objectKinds.require(owner.type).supportsSketchEdit()) {
        throw "new sketch drafts require a generic CAD part";
      }
      openCadSketch(s, owner.id, session.beginNewSketchEdit(restored.sketch.plane, restored.sketch.units,
        restored.sketch), restored.sketch.plane);
      s.setSelectedFeatureKeyState(null);
    } else {
      if (restored.featureIndex >= session.document.featureCount()) {
        throw "sketch draft references a missing feature";
      }
      final feature = session.document.featureAt(restored.featureIndex);
      final sketchFeature = feature as? ConstrainedSketchFeature;
      if (sketchFeature == null || !sketchFeature.active) {
        throw "sketch draft must reference an active constrained sketch feature";
      }
      openCadSketch(s, owner.id, session.beginSketchEdit(restored.featureIndex, restored.sketch),
        sketchFeature.workplane());
      s.selectCadFeatureKey(owner.id + ":feature:" + restored.featureIndex);
    }
    s.setSelectedIdValue(owner.id);
    s.markSketchDraftSaved(true, s.sketchControllerRef().sketchDraftRevision);
    s.refreshSelectionRevision();
  }

  public static function sketchDraftFeatureIndex(s:CadSketchPickingSurface, draft:CadSketchEditSession):Int {
    if (draft.feature == null) return -1;
    final ownerId = s.activeSketchObjectIdState();
    if (ownerId == null) throw "sketch draft has no owning CAD object";
    final session = s.cadSession(ownerId);
    for (index in 0...session.document.featureCount()) {
      if (session.document.featureAt(index) == draft.feature) return index;
    }
    throw "sketch draft feature is no longer in its document";
  }

  public static function cancelSelectedSketchEdit(s:CadSketchPickingSurface):Bool {
    final project = s.activePart();
    if (project != null && project.editingSketch) {
      project.cancelSketch();
      return true;
    }
    if (s.activeSketchEditState() == null) return false;
    closeCadSketch(s);
    s.refreshSelectionRevision();
    return true;
  }

  public static function applySelectedSketchEdit(s:CadSketchPickingSurface):Bool {
    final project = s.activePart();
    if (project != null) {
      return switch project.applySketch() {
        case Ok(_): true;
        case Err(_): false;
      };
    }
    final draft = s.activeSketchEditState();
    if (draft == null) return false;
    final id = s.activeSketchObjectIdState();
    if (id == null || s.sceneObject(id) == null) throw "sketch draft owner is no longer in the scene";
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
}
