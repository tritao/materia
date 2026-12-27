package app.workbench;

import app.bim.ArchitectureSession;
import app.editor.ObjectKindProvider;
import app.editor.chrome.RibbonBar.RibbonTab;
import app.editor.viewport.ViewportOverlayLayer;
import app.project.ProjectDocumentSession;
import app.project.SceneDocumentController;
import app.project.SceneFileDialogs;
import app.ui.AppPreferences;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.ViewportParameters;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Stack.StackChild;
import processkit.session.SessionProvider;
import std.collections.ReadonlyArray;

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
 * The editor as the commands of its workbenches see it. They read it each time they run, as the document, the scene and the
 * viewport change while the commands stay registered.
 */
interface WorkbenchHost {
  public private(set) var session:ProjectDocumentSession;
  public var scene:EditorScene {
    get;
  }
  public private(set) var documents:SceneDocumentController;
  public final workspace:DockWorkspaceModel;
  public private(set) var preferences:AppPreferences;
  /** Null without a window. */
  @:borrowed public final files:Null<SceneFileDialogs>;
  /** Null without a window. */
  public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport>;
  /** The open Editor Settings dialog. */
  public private(set) var settingsPanel:Null<SettingsPanelController>;

  /** The key of the row selected in the scene tree, or null when there is none. */
  public function selectedTreeKey():Null<String>;

  /** Whether objects of the scene may be edited now. */
  public function canEditObjects():Bool;

  /** Whether a simulation is currently active (running or paused). */
  public function isSimulationActive():Bool;

  /** Whether the simulation may be started, stopped or stepped now. */
  public function canSimulate():Bool;

  /** Runs an edit that may fail on its CAD document. A failure is reported after `label`, and the edit dropped. */
  public function runSceneEdit(label:String, action:() -> Bool):Void;

  /** Brings the editor up to date after a change to the document itself. */
  public function documentChanged():Void;

  /** Opens the Editor Settings dialog. */
  public function openSettings():Void;

  /** Adds a line to the console. */
  public function log(message:String):Void;

  /** Logs a failed edit or command, and shows it in the status bar. */
  public function reportFailure(message:String):Void;

  /** Takes the last failure out of the status bar, once a command has succeeded. */
  public function clearFailure():Void;

  public function invalidateView():Void;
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

  /** The dock panels this workbench declares so workspace layouts know them up front. */
  public function panelDescriptors():Array<DockPanelDescriptor> return [];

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

  /**
   * What the workbench adds to a simulation started while it is active. The editor asks at each start, so a provider with
   * state of its own is the same one each time.
   */
  public function sessionProviders():ReadonlyArray<SessionProvider> return [];

  /** The scene object kinds the workbench defines. Documents may hold them while it is inactive. */
  public function objectKindProviders():Array<ObjectKindProvider> return [];

  /** Optional architecture scene projection run on candidate records before a building transaction publishes. */
  public function projectArchitecture(_geometry:app.bim.ArchitectureGeometry,
      _records:Array<projectkit.scene.SceneObjectData>):Void {}
}
