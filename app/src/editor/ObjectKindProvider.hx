package app.editor;

import app.cad.CadDocumentSession;
import app.ui.EditorScene;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import projectkit.scene.SceneObjectData;

/** Action button descriptor contributed by an `ObjectKindProvider` to the generic Inspector panel. */
struct ObjectKindAction {
  public final key:String;
  public final commandId:String;
  public final label:String;
  public final icon:IconName;
  public final group:Null<String> = null;
}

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
