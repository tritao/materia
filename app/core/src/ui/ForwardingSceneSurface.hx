package app.core.ui;

import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.scene.SceneObjectData;
import nativekit.scene.GeometryData;
import std.Observable;

/**
 * A `SceneSurface` that is another one: the base of adapters that add a domain's scene interface to a scene that
 * does not implement it.
 */
class ForwardingSceneSurface implements SceneSurface implements Observable {
  public final extensions:ExtensionMap;
  public final objectKinds:ObjectKindRegistry;

  public function new(final surface:SceneSurface) {
    extensions = surface.extensions;
    objectKinds = surface.objectKinds;
  }

  public var selectedId:String {
    get return surface.selectedId;
  }
  public var highlightedObjects:Null<Array<String>> {
    get return surface.highlightedObjects;
  }
  public var diagnosticHighlights:Null<Map<String, String>> {
    get return surface.diagnosticHighlights;
  }

  public function select(id:String):Bool return surface.select(id);
  public function treeSelectionKey():String return surface.treeSelectionKey();
  public function isVisible(id:String):Bool return surface.isVisible(id);
  public function sceneObject(id:String):Null<SceneItemView> return surface.sceneObject(id);
  public function sceneItems():Array<SceneItemView> return surface.sceneItems();
  public function records():Array<SceneObjectData> return surface.records();
  public function highlightObjects(ids:Null<Array<String>>):Void surface.highlightObjects(ids);
  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void
    surface.setDiagnosticHighlights(highlights);
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void
    surface.replaceGeneratedGeometry(data, geometry);
  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return surface.commonProperties(id, prefix, kindProperties);
}
