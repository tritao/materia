package app.core.ui;

import app.core.editor.ObjectKindRegistry;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/** Visibility state snapshot entry for a single scene item. */
typedef SceneVisibilityState = {
  final id:String;
  final visible:Bool;
  final hiddenBy:Array<String>;
}

/** Read-only view of a scene item exposed to domain-independent workbenches and overlays. */
interface SceneItemView {
  public final id:String;
  public var label:String;
  public var kind:String;
  public var x:Float;
  public var y:Float;
  public var z:Float;
  public var rotation:Null<Array<Float>>;
  public var width:Float;
  public var height:Float;
  public var depth:Float;
  public var red:Float;
  public var green:Float;
  public var blue:Float;
  public var visible:Bool;
  public var hiddenBy:Array<String>;
  /** Domain-owned string metadata carried by this scene item; null when absent. */
  public var extensions:Null<Map<String, String>>;
}

/**
 * Minimal domain-free scene contract exposed by `app-core` to workbenches and UI extensions.
 * Implemented directly by `app.scene.EditorScene` without adapter wrappers.
 */
interface SceneSurface {
  public final extensions:ExtensionMap;
  public final objectKinds:ObjectKindRegistry;
  public var selectedId:String {
    get;
  }
  public var highlightedObjects:Null<Array<String>> {
    get;
  }
  public var diagnosticHighlights:Null<Map<String, String>> {
    get;
  }

  public function select(id:String):Bool;
  public function treeSelectionKey():String;
  public function isVisible(id:String):Bool;
  public function sceneObject(id:String):Null<SceneItemView>;
  public function sceneItems():Array<SceneItemView>;
  public function records():Array<SceneObjectData>;
  public function highlightObjects(ids:Null<Array<String>>):Void;
  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void;
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void;
  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>;
}

/** Reusable visibility helpers operating directly on `SceneSurface`. */
class SceneSurfaceTools {
  public static function snapshotVisibility(scene:SceneSurface):Array<SceneVisibilityState>
    return [for (item in scene.sceneItems()) {
      id: item.id,
      visible: item.visible,
      hiddenBy: item.hiddenBy.copy()
    }];
}
