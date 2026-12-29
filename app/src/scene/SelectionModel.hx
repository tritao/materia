package app.scene;

import std.Observable;

import app.scene.SelectionReference.PickedFace;
import materia.cad.Shape;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.ui.CadSketchPicking;

/** Selection state has its own revision, independent of scene content. */
class SelectionModel implements Observable {
  public var selectedId:String = "box";
  public var selectedFeatureKey:Null<String> = null;
  public var selectedCadFaceIndex:Int = -1;
  public var selectedCadEdgeIndex:Int = -1;
  public var selectedCadFaceX:Float = 0.0;
  public var selectedCadFaceY:Float = 0.0;
  public var selectedCadFaceFingerprint:Null<TopologyFingerprint> = null;
  public var selectedCadFace:Null<Shape> = null;
  /** The face under the last plain click on the selected part (any kind of part), for the status bar and its copy text. */
  public var pickedFace:Null<PickedFace> = null;
  public var revision:Int = 1;

  public function new() {}

  public function clearPartEdgeAndFace():Void {
    final previousFace = selectedCadFace;
    previousFace?.close();
    selectedCadFace = null;
    selectedCadFaceIndex = -1;
    selectedCadFaceFingerprint = null;
    selectedCadFaceX = 0.0;
    selectedCadFaceY = 0.0;
  }

  public function setSelectedCadFace(face:Shape, index:Int, x:Float, y:Float,
      fingerprint:TopologyFingerprint):Void {
    final previousFace = selectedCadFace;
    previousFace?.close();
    selectedCadFace = face;
    selectedCadFaceIndex = index;
    selectedCadFaceFingerprint = fingerprint;
    selectedCadFaceX = x;
    selectedCadFaceY = y;
  }

  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> {
    final face = pickedFace;
    return face == null ? null : {index: face.index, pointMm: face.pointMm};
  }

  public function changed(scene:EditorScene):Void {
    revision++;
    scene.markVisualChanged();
    final listener = scene.onSelectionChanged;
    if (listener != null) listener();
  }

  public function select(scene:EditorScene, id:String):Bool {
    if (id != "scene" && scene.object(id) == null) return false;
    if (id == selectedId && selectedFeatureKey == null) return false;
    if (scene.cad.activeSketchEdit != null
      && (id != scene.cad.activeSketchObjectId || selectedFeatureKey != null)) {
      scene.cad.cancelSelectedSketchEdit();
    }
    scene.cad.clearSelectedCadFace();
    selectedId = id;
    selectedFeatureKey = null;
    changed(scene);
    return true;
  }

  public function selectTreeKey(scene:EditorScene, key:String):Bool {
    if (key == "scene" || scene.object(key) != null) return select(scene, key);
    final pair = key.splitOnce(":feature:");
    if (pair == null) return select(scene, key);
    final id = pair.before;
    final item = scene.object(id);
    if (item == null || !scene.isCadKind(item.kind)) return false;
    if (scene.cad.activeSketchEdit != null
      && (id != scene.cad.activeSketchObjectId || key != selectedFeatureKey)) {
      scene.cad.cancelSelectedSketchEdit();
    }
    if (selectedId == id && selectedFeatureKey == key) return false;
    scene.cad.clearSelectedCadFace();
    selectedId = id;
    selectedFeatureKey = key;
    changed(scene);
    return true;
  }

  public function partFocusChanged(scene:EditorScene):Void {
    final project = scene.cad.part;
    if (project == null) return;
    if (scene.select(project.focusedStep == null ? "scene" : project.objectId)) return;
    CadSketchPicking.clearSelectedCadFace(scene.cad);
    scene.refreshSelectionRevision();
  }

  public function selectTreeKeyWithPart(scene:EditorScene, key:String):Bool {
    final project = scene.cad.part;
    if (project != null && (key == "scene" || key == project.objectId) && project.focusPickedFace(-1)) {
      CadSketchPicking.clearSelectedCadFace(scene.cad);
      if (!selectTreeKey(scene, key)) scene.refreshSelectionRevision();
      return true;
    }
    return selectTreeKey(scene, key);
  }
}
