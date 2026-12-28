package app.ui;

import app.core.editor.ObjectKindRegistry;
import app.editor.viewport.ViewportPresentation;
import app.project.SceneAssemblyDrag;
import cadkit.parametric.Feature;
import cadkit.scene.CadEdgeMode;
import cadkit.scene.CadGeometryData;
import cadkit.scene.CadPlateModel;
import cadkit.scene.SketchDraftCodec;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadObjectKindProvider;
import cadkit.ui.CadReferenceRepair;
import cadkit.ui.CadSketchPicking;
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
  public static function publishCadSessionGeometry(owner:EditorScene, id:String, data:GeometryData,
      dimensions:cadkit.scene.CadModelDimensions):Void {
    final item = owner.requiredObject(id);
    owner.setGeometryData(owner.runtimeFor(id).geometry, data);
    item.width = Math.max(Math.abs(dimensions.width), 0.000001);
    item.height = Math.max(Math.abs(dimensions.height), 0.000001);
    item.depth = Math.max(Math.abs(dimensions.depth), 0.000001);
    owner.publish();
  }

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
      () -> CadSketchPicking.runCadEdit(owner, id,
      CadReferenceRepair.offeringChoice(owner, id, label, redo, undo), undo),
      () -> CadSketchPicking.runCadEdit(owner, id, undo, redo)));
  }

  public static function partFocusChanged(owner:EditorScene):Void {
    final project = owner.part;
    if (project == null) return;
    if (owner.select(project.focusedStep == null ? "scene" : project.objectId)) return;
    CadSketchPicking.clearSelectedCadFace(owner);
    owner.refreshSelectionRevision();
  }

  public static function selectTreeKey(owner:EditorScene, key:String):Bool {
    final project = owner.part;
    if (project != null && (key == "scene" || key == project.objectId) && project.focusPickedFace(-1)) {
      CadSketchPicking.clearSelectedCadFace(owner);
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
      final featureIndex = CadSketchPicking.sketchDraftFeatureIndex(owner, draft);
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
