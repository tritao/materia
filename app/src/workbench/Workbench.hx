package app.workbench;

import app.AppPreferences;
import app.ApplicationSimulation;
import app.ArchitectureSession;
import app.EditorPerspectiveViewport;
import app.EditorScene;
import app.PrinterLink;
import app.ProjectDocumentSession;
import app.ProjectKinematicPreview;
import app.SceneDocumentController;
import app.SceneFileDialogs;
import app.ViewportParameters;
import app.editor.ExtrusionBrowser;
import app.editor.FidelityPanel.GeometryPreviewTransport;
import app.editor.ObjectKindProvider;
import app.editor.RibbonBar.RibbonTab;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.widgets.Keyed;
import nativekit.sim.SimulationFidelity;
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
 * The editor as the commands of its workbenches see it. They read it each time they run, as the document, the scene and the
 * viewport change while the commands stay registered.
 */
interface WorkbenchHost {
  public var session(default, never):ProjectDocumentSession;
  public var scene(get, never):EditorScene;
  public var documents(default, never):SceneDocumentController;
  public var workspace(default, never):DockWorkspaceModel;
  public var preferences(default, never):AppPreferences;
  /** Null without a window. */
  public var files(default, never):Null<SceneFileDialogs>;
  /** Null without a window. */
  public var perspectiveViewport(default, never):Null<EditorPerspectiveViewport>;
  public var extrusionBrowser(default, never):ExtrusionBrowser;
  public var simulation(default, never):ApplicationSimulation;
  public var previewFidelity(get, never):SimulationFidelity;
  public var kinematicPreview(default, never):Null<ProjectKinematicPreview>;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public var previewTransport(default, never):Null<GeometryPreviewTransport>;
  /** The open Editor Settings dialog. */
  public var settingsPanel(default, never):Null<SettingsPanelController>;
  public var printerLink(default, never):PrinterLink;
  /** Whether a printer model follows the machine `printerLink` is connected to. */
  public var mirrorPrinter(get, never):Bool;

  /** Why the open document cannot show the machine now, or null when it can. */
  public function printerMirrorBlocked():Null<String>;

  /** Makes the open document's printer model follow the machine. Throws when `printerMirrorBlocked` says why not. */
  public function startPrinterMirror():Void;

  /**
   * Ends the mirror and puts the model back in its design pose. `why` is left out when the user turned it off. Returns what
   * to tell the user.
   */
  public function stopPrinterMirror(?why:String):String;

  /** The key of the row selected in the scene tree, or null when there is none. */
  public function selectedTreeKey():Null<String>;

  /** Whether objects of the scene may be edited now. */
  public function canEditObjects():Bool;

  /** Whether the simulation may be started, stopped or stepped now. */
  public function canSimulate():Bool;

  /** Runs an edit that may fail on its CAD document. A failure is reported after `label`, and the edit dropped. */
  public function runSceneEdit(label:String, action:Void->Bool):Void;

  /** Brings the editor up to date after a change to the document itself. */
  public function documentChanged():Void;

  /** Builds the simulation without blocking the editor, and runs `after` once it is ready. */
  public function prepareSimulation(?after:Void->Void):Void;

  public function enterSimulationMode():Void;

  /** Ends the simulation or the preview and returns to where it was started from. */
  public function stopSimulation():Void;

  public function openGeometryPreview():Void;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void;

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
