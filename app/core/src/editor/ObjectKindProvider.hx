package app.core.editor;

import app.core.ui.SceneSurface;
import app.core.workbench.WorkbenchRegistry;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.scene.SceneObjectData;

/** Object-kind behavior consumed by creation, menus, inspection and picking. */
interface ObjectKindProvider {
  public function id():String;
  public function addSection():String;
  public function addLabel():String;
  public function addCommand():String;
  public function createDefaultRecord(id:String):SceneObjectData;
  public function properties(scene:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor>;
  public function commands(scene:SceneSurface, id:String):Array<String>;

  /** Typed Inspector action buttons for this object kind; defaults to empty for kinds without custom buttons. */
  public function commandActions(_scene:SceneSurface, _id:String):Array<ObjectKindAction> return [];

  public function isCad():Bool;
  public function supportsFaceHover():Bool;
  public function supportsEdgeHover():Bool;
  public function hasGeneratedGeometry():Bool;
  public function supportsSketchEdit():Bool;
  public function isPrimitive():Bool;
  /** Whether generic width/height/depth dimension rows appear in the Inspector for this kind. */
  public function showsDimensions():Bool return true;
}

/** Optional capability implemented by workbenches that contribute `ObjectKindProvider`s. */
interface ObjectKindContributor {
  public function objectKindProviders():Array<ObjectKindProvider>;
}

/** Collects `ObjectKindProvider`s across a `WorkbenchRegistry`. */
class WorkbenchObjectKinds {
  public static function collect(registry:WorkbenchRegistry):Array<ObjectKindProvider> {
    final result:Array<ObjectKindProvider> = [];
    for (w in registry.all()) {
      if (w is ObjectKindContributor) {
        for (provider in w.objectKindProviders()) result.push(provider);
      }
    }
    return result;
  }
}
