package app.core.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.editing.EditorDocument;
import materia.project.SceneSourceMap;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/** Bounding dimensions published with updated object geometry. */
typedef SceneObjectBounds = {
  final width:Float;
  final height:Float;
  final depth:Float;
}

/** Optional domain hook letting a scene check isolated part ownership and collision bounds without CAD imports. */
interface ScenePartHooks {
  public function hasActivePart():Bool;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
}

/** Extension slot for `ScenePartHooks`. */
class ScenePartHookSlots {
  public static final KEY = ExtensionKey<ScenePartHooks>("scene.part-hooks", raw -> raw as? ScenePartHooks);
}

/**
 * Domain-free host scene surface combining editing, detail overlays, selection state, and geometry publication.
 * Implemented directly by `app.scene.EditorScene` so domain adapters attach via `onSceneInit`.
 */
interface SceneAuthoringSurface extends SceneEditSurface, SceneDetailSurface {
  public final document:EditorDocument;
  public var sourceMap:Null<SceneSourceMap>;
  public var selectionRevision:Int {
    get;
  }
  public private(set) var visualRevision:Int;
  public var selectedCadFaceIndex:Int {
    get;
  }
  public var selectedCadFaceX:Float {
    get;
  }
  public var selectedCadFaceY:Float {
    get;
  }
  public var selectedCadEdgeIndex:Int {
    get;
  }
  public private(set) var partEdgeSegments:Null<Array<Array<Float>>>;
  public private(set) var partEdgeIndices:Array<Int>;

  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void;
  public function partFocusChanged():Void;
  public function setPartEdgeSelection(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void;
  public function showPartEdges(id:String, indices:Array<Int>):Void;
  public function publishCadObjectGeometry(id:String, data:GeometryData, ?bounds:SceneObjectBounds):Void;
  public function clearFaceHover(id:String):Void;
  public function setSelectedFeatureKeyState(key:Null<String>):Void;
  public function setSelectedIdValue(id:String):Void;
  public function clearPartEdgeAndFaceState():Void;
  public function setSelectedFaceState(index:Int, x:Float, y:Float):Void;
  public function clearPickedFaceState():Void;
  public function setSelectedCadEdgeIndexValue(index:Int):Void;
  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}>;
  public function importStep(path:String, ?supplierId:String):Bool;
}
