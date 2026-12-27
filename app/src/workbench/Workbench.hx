package app.workbench;

import app.editor.ObjectKindProvider;
import app.editor.chrome.RibbonBar.RibbonTab;
import app.editor.viewport.ViewportOverlayLayer;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.project.SceneFileDialogs;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.ViewportParameters;
import app.workbench.WorkbenchCore.CoreWorkbench;
import app.workbench.WorkbenchCore.CoreWorkbenchHost;
import app.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Stack.StackChild;

/** The document a workbench contributes to, and the services the editor offers it there. */
class WorkbenchContext {
  public final scene:Null<EditorScene>;
  public final documentOwner:Null<WorkbenchDocumentOwner>;
  public final files:Null<SceneFileDialogs>;

  public function new(public final documentDomain:WorkbenchDomain, ?scene:EditorScene,
      ?documentOwner:WorkbenchDocumentOwner,
      ?files:SceneFileDialogs) {
    this.scene = scene;
    this.documentOwner = documentOwner;
    this.files = files;
  }
}

/**
 * The editor as the commands of its workbenches see it. They read it each time they run, as the document, the scene and the
 * viewport change while the commands stay registered.
 */
interface WorkbenchHost extends CoreWorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  /** Null without a window. */
  public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport>;
}

/**
 * A task-focused extension of the editor. Only the descriptor and the active state are required; every hook
 * contributes nothing by default.
 *
 * The interface hooks are asked whenever the document matches, active or not, so that an inactive workbench can still
 * show the tab that turns it on. A workbench that contributes only while active checks `active()` itself.
 */
interface Workbench extends CoreWorkbench {
  /**
   * Registers the commands this workbench owns, which are those its descriptor names. They stay registered while it is
   * inactive, and are registered again, on the same host, for each document that has workbenches of its own.
   */
  public function registerCommands(commands:CommandRegistry, host:WorkbenchHost):Void {}

  public function ribbonTabs(context:WorkbenchContext):Array<RibbonTab> return [];

  /** Rows of controls shown above the inspector. */
  public function ribbonControls(context:WorkbenchContext):Array<Array<Keyed>> return [];

  /** Adds to, or reorders, the inspector rows of the selected object. */
  public function inspectorProperties(context:WorkbenchContext, selectedId:String,
      rows:Array<PropertyDescriptor>):Void {}

  /** Optional full-panel inspector view taking over the Inspector dock when this workbench owns it. */
  public function inspectorView(_host:WorkbenchHost, _context:BuildContext):Null<View> return null;

  /** Optional domain rows inserted above the generic property inspector for a selected scene object. */
  public function inspectorSelectedObjectRows(_host:WorkbenchHost, _selected:EditorSceneObject):Array<Keyed> return [];

  /** Optional domain sections appended below the generic selected-object properties in the Inspector dock. */
  public function inspectorFooterSections(_host:WorkbenchHost):Array<{key:String, view:View}> return [];

  /** Called whenever dock workspace layout/panel visibility changes so workbenches can cancel transient tools. */
  public function onWorkspaceChanged(_workspace:DockWorkspaceModel, _host:WorkbenchHost):Void {}

  /** Called once per host frame before rendering so workbenches can refresh their open panel state. */
  public function onFrameUpdate(_host:WorkbenchHost):Void {}

  /** Called once per host frame after the main viewport updates so workbenches can advance live overlays/views. */
  public function onPresentationTick(_host:WorkbenchHost, _deltaSeconds:Float):Void {}

  /** Called when the editor host shuts down so workbenches can release owned UI/GPU resources. */
  public function onDispose(_host:WorkbenchHost):Void {}

  /** Registers this workbench's dock panel descriptors and live contents on the host workspace. */
  public function registerPanels(_workspace:DockWorkspaceModel, _contents:Array<DockPanelContent>,
      _host:WorkbenchHost):Void {}

  /** Optional header strip placed above the 3D viewport canvas (e.g. machine scenario selector). */
  public function viewportHeader(_host:WorkbenchHost, _availableWidth:Float):Null<View> return null;

  /** Optional footer strip placed below the 3D viewport canvas (e.g. parametric part timeline). */
  public function viewportFooter(_host:WorkbenchHost):Null<View> return null;

  /** Optional HUD overlay layers stacked over the 3D viewport canvas. */
  public function viewportHudLayers(_host:WorkbenchHost, _availableWidth:Float):Array<StackChild> return [];

  /** Optional 2D/3D-projected overlay layers drawn over `EditorPerspectiveViewport`. */
  public function viewportOverlays(_context:WorkbenchContext):Array<ViewportOverlayLayer> return [];

  /** New viewport handles, which the caller disposes. */
  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> return null;

  /** The scene object kinds the workbench defines. Documents may hold them while it is inactive. */
  public function objectKindProviders():Array<ObjectKindProvider> return [];
}
