package app.workbench;

import app.project.SceneFileDialogs;
import app.ui.AppPreferences;
import app.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;

/**
 * Domain-free editor host contract shared across `app-core` and domain workbench extensions.
 * Concrete app shells extend this with scene/document access and optional domain capabilities.
 */
interface CoreWorkbenchHost {
  public final workspace:DockWorkspaceModel;
  public private(set) var preferences:AppPreferences;
  /** Null without a window. */
  @:borrowed public final files:Null<SceneFileDialogs>;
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
 * Domain-free base contract for any workbench extension: metadata, activation toggle, document matching,
 * and declarative dock panel descriptors.
 */
interface CoreWorkbench {
  public function descriptor():WorkbenchDescriptor;
  public function active():Bool;

  /** Asks for the workbench to be on or off. It may refuse, so read `active()` for the outcome. */
  public function setActive(enabled:Bool):Void;

  public function matchesDocument(kind:WorkbenchDomain):Bool return descriptor().matches(kind);

  /** The dock panels this workbench declares so workspace layouts know them up front. */
  public function panelDescriptors():Array<DockPanelDescriptor> return [];
}
