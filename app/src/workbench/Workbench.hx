package app.workbench;

import app.ArchitectureSession;
import app.EditorScene;
import app.SceneFileDialogs;
import app.ViewportParameters;
import app.editor.ObjectKindProvider;
import app.editor.RibbonBar.RibbonTab;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;
import processkit.session.SessionProvider;

/** The document a workbench contributes to, and the services the editor offers it there. */
class WorkbenchContext {
  public final documentDomain:WorkbenchDomain;
  public final scene:Null<EditorScene>;
  public final architectureSession:Null<ArchitectureSession>;
  public final files:Null<SceneFileDialogs>;

  public function new(documentDomain:WorkbenchDomain, ?scene:EditorScene, ?architectureSession:ArchitectureSession,
      ?files:SceneFileDialogs) {
    this.documentDomain = documentDomain;
    this.scene = scene;
    this.architectureSession = architectureSession;
    this.files = files;
  }
}

/**
 * A task-focused extension of the editor. Only the descriptor and the active state are required; every hook
 * contributes nothing by default.
 *
 * The interface hooks are asked whenever the document matches, active or not, so that an inactive workbench can still
 * show the tab that turns it on. A workbench that contributes only while active checks `active()` itself.
 */
interface Workbench {
  public function descriptor():WorkbenchDescriptor;
  public function active():Bool;

  /** Asks for the workbench to be on or off. It may refuse, so read `active()` for the outcome. */
  public function setActive(enabled:Bool):Void;

  public function matchesDocument(kind:WorkbenchDomain):Bool return descriptor().matches(kind);

  /** Registers the commands this workbench owns; commands the editor installs itself are only named in the descriptor. */
  public function registerCommands(commands:CommandRegistry):Void {}

  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> return [];

  /** Rows of controls shown above the inspector. */
  public function ribbonControls(context:WorkbenchContext):Array<Array<Keyed>> return [];

  /** Adds to, or reorders, the inspector rows of the selected object. */
  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void {}

  /** New viewport handles, which the caller disposes. */
  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> return null;

  /**
   * What the workbench adds to a simulation started while it is active. The editor asks at each start, so a provider with
   * state of its own is the same one each time.
   */
  public function sessionProviders():Array<SessionProvider> return [];

  /** The scene object kinds the workbench defines. Documents may hold them while it is inactive. */
  public function objectKindProviders():Array<ObjectKindProvider> return [];
}
