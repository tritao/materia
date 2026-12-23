package app;

import app.editor.RibbonBar.RibbonTab;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;

/** Built-in architecture extensions are instantiated per document. Projection
    runs on candidate records before the scene transaction is published. */
interface ArchitectureWorkbench {
  public function id():String;
  public function title():String;
  public function active():Bool;
  public function handles(state:ArchitectureSession, scene:EditorScene):Null<ViewportParameters> return null;
  public function toggle(state:ArchitectureSession, scene:EditorScene):Void;
  public function tab(state:ArchitectureSession, scene:EditorScene):RibbonTab;
  public function controls(state:ArchitectureSession, scene:EditorScene,
      files:Null<SceneFileDialogs>):Array<Array<Keyed>>;
  public function properties(state:ArchitectureSession, selected:String, rows:Array<PropertyDescriptor>):Void;
  public function project(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void;
}
