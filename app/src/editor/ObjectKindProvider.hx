package app.editor;

import app.cad.CadDocumentSession;
import app.ui.EditorScene;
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
  public function isCad():Bool;
  public function supportsFaceHover():Bool;
  public function supportsEdgeHover():Bool;
  public function hasGeneratedGeometry():Bool;
  public function supportsSketchEdit():Bool;
  public function isPrimitive():Bool;
}
