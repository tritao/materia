package app.scene;

import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import std.Observable;

import app.scene.SelectionReference.PickedFace;

/** Selection state has its own revision, independent of scene content. */
class SelectionModel implements Observable {
  public var selectedId:String = "box";
  public var selectedFeatureKey:Null<String> = null;
  public var selectedCadFaceIndex:Int = -1;
  public var selectedCadEdgeIndex:Int = -1;
  public var selectedCadFaceX:Float = 0.0;
  public var selectedCadFaceY:Float = 0.0;
  /** The face under the last plain click on the selected part (any kind of part), for the status bar and its copy text. */
  public var pickedFace:Null<PickedFace> = null;
  public var revision:Int = 1;

  public function new() {}

  public function clearPartEdgeAndFace():Void {
    selectedCadFaceIndex = -1;
    selectedCadFaceX = 0.0;
    selectedCadFaceY = 0.0;
  }

  public function setSelectedFaceState(index:Int, x:Float, y:Float):Void {
    selectedCadFaceIndex = index;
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
    final cad = SceneModelingSurfaces.existing(scene);
    if (cad != null) {
      final sketched = cad.sketchObjectId();
      if (sketched != null && (id != sketched || selectedFeatureKey != null)) cad.cancelSketchEdit();
      cad.clearSelectedFace();
    } else {
      clearPartEdgeAndFace();
    }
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
    final cad = SceneModelingSurfaces.existing(scene);
    final sketched = cad?.sketchObjectId();
    if (sketched != null && (id != sketched || key != selectedFeatureKey)) cad?.cancelSketchEdit();
    if (selectedId == id && selectedFeatureKey == key) return false;
    if (cad != null) cad.clearSelectedFace();
    else clearPartEdgeAndFace();
    selectedId = id;
    selectedFeatureKey = key;
    changed(scene);
    return true;
  }

  public function partFocusChanged(scene:EditorScene):Void {
    final cad = SceneModelingSurfaces.existing(scene);
    final project = cad?.partDocument();
    if (cad == null || project == null) return;
    if (scene.select(!project.hasFocusedStep() ? "scene" : project.objectId)) return;
    cad.clearSelectedFace();
    scene.refreshSelectionRevision();
  }

  public function selectTreeKeyWithPart(scene:EditorScene, key:String):Bool {
    final cad = SceneModelingSurfaces.existing(scene);
    final project = cad?.partDocument();
    if (cad != null && project != null && (key == "scene" || key == project.objectId)
      && project.focusPickedFace(-1)) {
      cad.clearSelectedFace();
      if (!selectTreeKey(scene, key)) scene.refreshSelectionRevision();
      return true;
    }
    return selectTreeKey(scene, key);
  }
}
