package app.editor;

import app.core.editor.ObjectKindAction;

import app.ui.EditorScene;
import cadkit.ui.CadDocumentSession;
import haxeon.ui.properties.PropertyDescriptor;
import projectkit.scene.SceneObjectData;

/** Object-kind behavior consumed by creation, menus, inspection and picking. */
interface ObjectKindProvider {
  public function id():String;
  public function addSection():String;
  public function addLabel():String;
  public function addCommand():String;
  public function createDefaultRecord(id:String):SceneObjectData;
  public function createCadSession(graph:Null<String>, width:Float, height:Float, depth:Float):Null<CadDocumentSession>;
  public function properties(scene:EditorScene, id:String, prefix:String):Array<PropertyDescriptor>;
  public function commands(scene:EditorScene, id:String):Array<String>;

  /** Typed Inspector action buttons for this object kind; defaults to empty for kinds without custom buttons. */
  public function commandActions(_scene:EditorScene, _id:String):Array<ObjectKindAction> return [];

  public function isCad():Bool;
  public function supportsFaceHover():Bool;
  public function supportsEdgeHover():Bool;
  public function hasGeneratedGeometry():Bool;
  public function supportsSketchEdit():Bool;
  public function isPrimitive():Bool;
  /** Whether generic width/height/depth dimension rows appear in the Inspector for this kind. */
  public function showsDimensions():Bool return true;
}
