package app.bim;

import app.editor.ObjectKindProvider;
import app.editor.chrome.RibbonBar.RibbonTab;
import app.project.SceneFileDialogs;
import app.ui.EditorScene;
import app.ui.ViewportParameters;
import haxeon.ui.core.Command;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;
import processkit.session.SessionProvider;
import projectkit.scene.SceneObjectData;
import std.collections.ReadonlyArray;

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
  /** Its commands on the building, which are in the command palette while the building is open. */
  public function commands(state:ArchitectureSession):Array<Command> return [];
  /** What it adds to a simulation while it is active (see `Workbench.sessionProviders`). */
  public function sessionProviders():ReadonlyArray<SessionProvider> return [];
  /** The scene object kinds it defines (see `Workbench.objectKindProviders`). */
  public function objectKindProviders():Array<ObjectKindProvider> return [];
  public function project(geometry:ArchitectureGeometry, records:Array<SceneObjectData>):Void;
}
