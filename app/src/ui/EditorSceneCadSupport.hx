package app.ui;

import app.core.editor.ObjectKindRegistry;
import app.editor.viewport.ViewportPresentation;
import app.model.SceneCadFeatures;
import app.model.ScenePickingAndSketch;
import app.model.SceneReferenceRepair;
import app.project.SceneAssemblyDrag;
import cadkit.parametric.Feature;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadEdgeMode;
import cadkit.scene.CadGeometryData;
import cadkit.scene.CadPlateModel;
import cadkit.scene.SketchDraftCodec;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadObjectKindProvider;
import cadkit.ui.MechanicalDrawingSession.DrawingPartInput;
import cadkit.ui.SheetBendOverlayLayer.SheetFlatOverlayData;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.SceneObjectData;

/**
 * CAD session lifecycle, display-edge geometry tracking, drawing extraction, part-project sync,
 * and CAD/assembly editing support backing `EditorScene`.
 */
internal class EditorSceneCadSupport {
  public static function setGeometryData(owner:EditorScene, geometry:Geometry, data:GeometryData):Void {
    final cad = prepareCadDisplayGeometry(owner, data);
    owner.scene.setGeometryData(geometry, data);
    trackCadDisplayGeometry(owner, geometry, cad);
  }

  /** Apply display state before publishing either a single resource or a batch. */
  static function prepareCadDisplayGeometry(owner:EditorScene, data:GeometryData):Null<CadGeometryData> {
    final cad = data as? CadGeometryData;
    cad?.setEdgeMode(owner.cadEdgeMode);
    return cad;
  }

  public static function createGeometryBatch(owner:EditorScene, data:Array<GeometryData>):Array<Geometry> {
    final cad = [for (item in data) prepareCadDisplayGeometry(owner, item)];
    final geometries = owner.scene.createGeometryBatch(data);
    for (index in 0...geometries.length) trackCadDisplayGeometry(owner, geometries[index], cad[index]);
    return geometries;
  }

  static function trackCadDisplayGeometry(owner:EditorScene, geometry:Geometry, cad:Null<CadGeometryData>):Void {
    // Generation-bearing resource IDs distinguish disposed handles and shared CAD geometry.
    final key = EditorSceneRenderBridge.geometryKey(geometry);
    if (cad != null) owner.cadDisplayGeometry.set(key, {geometry: geometry, data: cad});
    else owner.cadDisplayGeometry.remove(key);
  }

  public static function setCadEdgeMode(owner:EditorScene, mode:CadEdgeMode):Void {
    if (owner.cadEdgeMode == mode) return;
    owner.setCadEdgeModeValue(mode);
    final disposedKeys:Array<String> = [];
    for (key => entry in owner.cadDisplayGeometry) {
      if (entry.geometry.isDisposed()) {
        disposedKeys.push(key);
        continue;
      }
      entry.data.setEdgeMode(mode);
      owner.scene.setGeometryData(entry.geometry, entry.data);
    }
    for (key in disposedKeys) owner.cadDisplayGeometry.remove(key);
    owner.presentation.requireRenderRefresh();
    owner.markVisualChanged();
    owner.presentation.rebuild(owner);
  }

  public static function activeSheetFlatOverlay(owner:EditorScene):Null<SheetFlatOverlayData> {
    final overlay = SceneCadFeatures.activeSheetFlatOverlay(owner);
    return overlay == null ? null : {item: overlay.item, flat: overlay.flat};
  }

  public static function partCollisionBounds(owner:EditorScene,
      id:String):Null<{
        center:Array<Float>,
        halfExtents:Array<Float>
      }> {
    if (!isCadPart(owner, id)) return null;
    final bounds = requireCadSession(owner, id).collisionBounds;
    return bounds == null ? null : {
      center: [bounds.center.x, bounds.center.y, bounds.center.z],
      halfExtents: [bounds.halfExtents.x, bounds.halfExtents.y, bounds.halfExtents.z]
    };
  }

  public static function drawingPartKey(owner:EditorScene):Null<String> {
    final openPart = owner.part;
    if (openPart == null) return null;
    final doc = openPart.current.partDocument;
    if (doc == null) return null;
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    return "hxon:" + openPart.revision + ":" + id;
  }

  public static function drawingPartExtract(owner:EditorScene):Result<Null<DrawingPartInput>, String> {
    final openPart = owner.part;
    if (openPart == null) return Ok(null);
    final doc = openPart.current.partDocument;
    if (doc == null) return Err("Open part has no evaluated CAD geometry");
    final shape = doc.result();
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    final sheetMat = cadkit.sheetmetal.SheetHxon.sheetFeature(doc)?.sheet()?.material?.id ?? "";
    return Ok({
      key: "hxon:" + openPart.revision + ":" + id,
      id: id,
      label: label,
      shape: shape,
      metresPerUnit: doc.document.metresPerUnit,
      material: sheetMat
    });
  }

  public static function drawingSelectedCadKey(owner:EditorScene):Null<String> {
    final selected = owner.object(owner.selectedId);
    if (selected == null || !isCadPart(owner, selected.id)) return null;
    final cad = requireCadSession(owner, selected.id);
    return cad.document.outputFeatureOrNull()?.currentShape() != null
      ? "cad:" + selected.id + ":" + cad.revision : null;
  }

  public static function drawingSelectedCadExtract(owner:EditorScene):Null<DrawingPartInput> {
    final selected = owner.object(owner.selectedId);
    if (selected == null || !isCadPart(owner, selected.id)) return null;
    final cad = requireCadSession(owner, selected.id);
    final shape = cad.document.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;
    return {
      key: "cad:" + selected.id + ":" + cad.revision,
      id: selected.id,
      label: selected.label,
      shape: shape,
      metresPerUnit: cad.document.metresPerUnit,
      material: ""
    };
  }

  public static function canCreateSketch(owner:EditorScene):Bool {
    final item = owner.object(owner.selectedId);
    return item != null && ObjectKindRegistry.require(item.kind).supportsSketchEdit()
      && owner.activeSketchEdit == null;
  }

  public static function sketchInput(owner:EditorScene, name:String):Bool {
    final project = owner.part;
    if (project == null || !project.editingOnlyDimension || (name != "Enter" && name != "Escape")) {
      return owner.sketchKey(name);
    }
    project.finishDimension(name == "Enter");
    return true;
  }

  public static function canApplySelectedSketchEdit(owner:EditorScene):Bool {
    final openPart = owner.part;
    if (openPart != null) {
      return openPart.editingSketch && owner.sketchEditingDimension() == null
        && owner.sketchRemoval() == null;
    }
    return owner.sketchController.canApply();
  }

  @:borrowed public static function selectedCadFeature(owner:EditorScene, id:String):Null<Feature> {
    final key = owner.selection.selectedFeatureKey;
    if (owner.selectedId != id || key == null) return null;
    final pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return null;
    final index = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return null;
    try {
      return requireCadSession(owner, id).document.featureAt(index);
    } catch (_:Exception) {
      return null;
    }
  }

  public static function isCadPart(owner:EditorScene, id:String):Bool {
    final item = owner.object(id);
    return item != null && isCadKind(item.kind);
  }

  public static function hasCollisionBody(owner:EditorScene, id:String):Bool {
    return !isCadPart(owner, id) || requireCadSession(owner, id).collisionBounds != null;
  }

  public static function hasCadOutput(owner:EditorScene, id:String):Bool {
    final item = owner.object(id);
    if (item == null || !isCadKind(item.kind)) return false;
    final output = requireCadSession(owner, id).document.outputFeatureOrNull();
    return output != null && output.currentShape() != null;
  }

  public static function deleteSelected(owner:EditorScene):Bool {
    if (owner.part != null) return false;
    if (owner.extrusionPlacement.dependents(owner.selectedId).length > 0) {
      throw "Detach mounted accessories before deleting their profile";
    }
    return owner.model.deleteSelected(owner);
  }

  public static function applyCadEdit(owner:EditorScene,
      id:String,
      label:String,
      redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool {
    owner.pendingChoice = null;
    return owner.document.apply(EditOperation(label,
      () -> ScenePickingAndSketch.runCadEdit(owner, id,
      SceneReferenceRepair.offeringChoice(owner, id, label, redo, undo), undo),
      () -> ScenePickingAndSketch.runCadEdit(owner, id, undo, redo)));
  }

  public static function partFocusChanged(owner:EditorScene):Void {
    final project = owner.part;
    if (project == null) return;
    if (owner.select(project.focusedStep == null ? "scene" : project.objectId)) return;
    ScenePickingAndSketch.clearSelectedCadFace(owner);
    owner.refreshSelectionRevision();
  }

  public static function selectTreeKey(owner:EditorScene, key:String):Bool {
    final project = owner.part;
    if (project != null && (key == "scene" || key == project.objectId) && project.focusPickedFace(-1)) {
      ScenePickingAndSketch.clearSelectedCadFace(owner);
      if (!owner.selection.selectTreeKey(owner, key)) owner.refreshSelectionRevision();
      return true;
    }
    return owner.selection.selectTreeKey(owner, key);
  }

  public static function configureAssemblyOccurrences(owner:EditorScene,
      occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void {
    owner.assemblyDragProvider = dragProvider;
    owner.kinematicOccurrences.clear();
    if (occurrenceIds != null) {
      for (id in occurrenceIds) {
        if (id == null || id == "") throw "Assembly occurrence IDs must be non-empty";
        final sceneId = ViewportPresentation.isAssemblyObject(id) ? id : ProjectSceneId.of(id);
        owner.kinematicOccurrences.set(sceneId, true);
      }
    }
    owner.assemblyPropertyProvider = propertyProvider;
    owner.selection.changed(owner);
  }

  public static function beginAssemblyDrag(owner:EditorScene, id:String,
      worldPoint:Array<Float>):Null<SceneAssemblyDrag> {
    final dragProvider = owner.assemblyDragProvider;
    return (dragProvider == null || !owner.kinematicOccurrences.exists(id)) ? null : dragProvider(id, worldPoint);
  }

  public static function recordsForSave(owner:EditorScene):Array<SceneObjectData> {
    final result = owner.records();
    for (record in result) {
      if (isCadKind(record.type)) record.cadGraph = owner.currentCadGraph(record.id);
    }
    final draft = owner.activeSketchEdit;
    if (draft != null) {
      final featureIndex = ScenePickingAndSketch.sketchDraftFeatureIndex(owner, draft);
      var foundOwner = false;
      for (record in result) {
        if (record.id == owner.activeSketchObjectId) {
          record.sketchDraft = SketchDraftCodec.encode(draft.sketch.snapshot(), featureIndex);
          foundOwner = true;
        }
      }
      if (!foundOwner) throw "sketch draft owner is no longer in the scene";
    }
    return result;
  }

  public static function hasUnsavedSketchDraftChanges(owner:EditorScene):Bool {
    if (owner.part?.hasDraftChanges == true) return true;
    final present = owner.activeSketchEdit != null;
    return present != owner.savedSketchDraftPresent
      || (present && owner.sketchController.sketchDraftRevision != owner.savedSketchDraftRevision);
  }

  public static function createCadSession(graph:Null<String>,
      width:Float,
      height:Float,
      depth:Float,
      kind:String = "cad-plate"):CadDocumentSession {
    final provider = ObjectKindRegistry.require(kind);
    final result = provider is CadObjectKindProvider
      ? provider.createCadSession(graph, width, height, depth) : null;
    if (result == null) throw "Object kind has no CAD session: " + kind;
    return result;
  }

  public static function cadPlateModel(owner:EditorScene, id:String):CadPlateModel {
    return requireCadSession(owner, id).model as? CadPlateModel
      ?? throw Exception('Expected CadPlateModel for "$id"');
  }

  public static function cadBracketModel(owner:EditorScene, id:String):CadBracketModel {
    return requireCadSession(owner, id).model as? CadBracketModel
      ?? throw Exception('Expected CadBracketModel for "$id"');
  }

  public static function isCadKind(kind:String):Bool {
    final provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.isCad();
  }

  public static function isFaceHoverKind(kind:String):Bool {
    final provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.supportsFaceHover();
  }

  public static function requireCadSession(owner:EditorScene, id:String):CadDocumentSession {
    final result = owner.cadSessions.get(id);
    if (result == null) throw "CAD document session is unavailable for: " + id;
    return result;
  }
}
