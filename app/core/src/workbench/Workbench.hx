package app.core.workbench;

import app.core.editor.chrome.RibbonBar.RibbonTab;
import app.core.editor.viewport.ViewportOverlayLayer;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.AppPreferences;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.ui.ViewportParameters;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.WorkbenchContribution.RegisteredPanelPlacement;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDocumentOwner;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.ui.Color;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Stack.StackChild;
import std.collections.ReadonlyArray;

/** The document a workbench contributes to, and the services the editor offers it there. */
class WorkbenchContext {
  public final scene:Null<SceneSurface>;
  public final documentOwner:Null<WorkbenchDocumentOwner>;
  public final files:Null<SceneFileDialogs>;

  public function new(public final documentDomain:WorkbenchDomain, ?scene:SceneSurface,
      ?documentOwner:WorkbenchDocumentOwner, ?files:SceneFileDialogs) {
    this.scene = scene;
    this.documentOwner = documentOwner;
    this.files = files;
  }
}

/**
 * The editor as the commands and hooks of its workbenches see it. What it does not offer itself is a typed
 * service in a slot of `extensions`: shell services under the keys of `HostServices`, and domain services
 * under keys that the domain's UI kit declares.
 */
interface WorkbenchHost {
  public var documentSession:DocumentSessionSurface {
    get;
  }
  public var sceneSurface:SceneSurface {
    get;
  }
  public final extensions:ExtensionMap;
  public final workspace:DockWorkspaceModel;
  public final commands:CommandRegistry;
  public var preferences:AppPreferences {
    get;
  }
  /** Null without a window. */
  @:borrowed public final files:Null<SceneFileDialogs>;
  /** The open Editor Settings dialog. */
  public var settingsPanel:Null<SettingsPanelController> {
    get;
  }

  /** Current UI theme tokens. */
  public function themeTokens():ThemeTokens;

  /** Whether a modal document dialog or I/O operation currently blocks edits. */
  public function isDocumentBlocked():Bool;

  /** Writes plain text to the host clipboard. */
  public function copyToClipboard(text:String):Void;

  /** Opens an external URL in the platform browser/shell; returns true when launched. */
  public function openExternalUrl(url:String):Bool;

  /** Cancels an active UI pointer capture at `(x, y)` for `pointerId`. */
  public function cancelPointer(pointerId:Int, x:Float, y:Float):Void;

  /** Whether a live 3D perspective viewport is attached to this host. */
  public function hasViewport():Bool;

  /** Orients the 3D viewport camera to face the active sketch plane; returns true when applied. */
  public function lookAtSketch():Bool;

  /** Toggles section slicing at the active sketch plane in the 3D viewport. */
  public function toggleSketchSlice():Void;

  /** Whether the 3D viewport is currently sliced at the active sketch plane. */
  public function isSketchSliced():Bool;

  /** Whether an interactive section cut plane is currently active in the 3D viewport. */
  public function isSectionActive():Bool;

  /** Opens or focuses a section plane through `sceneObjectId` in the 3D viewport. */
  public function inspectSection(sceneObjectId:String):Void;

  /** Flips the orientation of the active 3D viewport section plane. */
  public function flipSection():Void;

  /** Closes the active 3D viewport section plane, optionally refitting the scene. */
  public function closeSection(fitAll:Bool = false):Void;

  /** Most recent reported failure message currently shown in the status bar, or null. */
  public function lastFailureMessage():Null<String>;

  /** Current main viewport width in logical pixels for responsive panel layouts. */
  public function viewportWidthPx():Float;

  /** Formatted shortcut suffix (e.g. `" (Ctrl+Z)"`) for tooltips, or empty string. */
  public function shortcutHint(commandId:String):String;

  /** The key of the row selected in the scene tree, or null when there is none. */
  public function selectedTreeKey():Null<String>;

  /** Whether objects of the scene may be edited now. */
  public function canEditObjects():Bool;

  /** Whether a simulation is currently active (running or paused). */
  public function isSimulationActive():Bool;

  /** Whether a simulation build or stop transition is currently in flight. */
  public function isSimulationTransitioning():Bool;

  /** Whether a simulation stop transition is currently in flight. */
  public function isSimulationStopping():Bool;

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

/** One key/gesture + action hint shown in the viewport shortcut footer strip. */
struct ViewportShortcutHint {
  public function new(public final key:String, public final action:String) {}
}

/** Mode badge and ordered interaction hints contributed by an active workbench to the viewport footer strip. */
struct ViewportShortcutContext {
  public function new(public final modeLabel:Null<String>, public final hints:Array<ViewportShortcutHint>,
      public final modeDot:Null<Color> = null) {}
}

/** Marker interface for domain- or host-specific capabilities contributed by a `Workbench`. */
interface WorkbenchCapability {}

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

  /** Optional domain-specific capabilities contributed by this workbench without coupling `app-core` to upper layers. */
  public function capabilities():ReadonlyArray<WorkbenchCapability> return [];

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

  /**
   * Optional full-panel hierarchy view taking over the Hierarchy dock when this workbench owns it.
   * `buildTree` creates the shared scene tree with the given minimum height.
   */
  public function hierarchyView(_host:WorkbenchHost, _context:BuildContext,
      _buildTree:(Float) -> View):Null<View> return null;

  /** Optional domain rows inserted above the generic property inspector for a selected scene object. */
  public function inspectorSelectedObjectRows(_host:WorkbenchHost, _selected:SceneItemView):Array<Keyed> return [];

  /** Optional domain sections appended below the generic selected-object properties in the Inspector dock. */
  public function inspectorFooterSections(_host:WorkbenchHost):Array<{key:String, view:View}> return [];

  /** Called whenever dock workspace layout/panel visibility changes so workbenches can cancel transient tools. */
  public function onWorkspaceChanged(_workspace:DockWorkspaceModel, _host:WorkbenchHost):Void {}

  /** Called when the active document generation is replaced so workbenches can invalidate cached UI state. */
  public function onDocumentChanged(_host:WorkbenchHost):Void {}

  /** Called once per host frame before rendering so workbenches can refresh their open panel state. */
  public function onFrameUpdate(_host:WorkbenchHost):Void {}

  /** Called once per host frame after the main viewport updates so workbenches can advance live overlays/views. */
  public function onPresentationTick(_host:WorkbenchHost, _deltaSeconds:Float):Void {}

  /** Called when the editor host shuts down so workbenches can release owned UI/GPU resources. */
  public function onDispose(_host:WorkbenchHost):Void {}

  /** The dock panels this workbench declares so workspace layouts know them up front. */
  public function panelDescriptors():Array<DockPanelDescriptor> return [];

  /** Where the panels of `panelDescriptors` go in the editor's layouts and menu. One left out opens only on request. */
  public function panelPlacements():ReadonlyArray<RegisteredPanelPlacement> return [];

  /** Registers this workbench's dock panel descriptors and live contents on the host workspace. */
  public function registerPanels(_workspace:DockWorkspaceModel, _contents:Array<DockPanelContent>,
      _host:WorkbenchHost):Void {}

  /** Optional header strip placed above the 3D viewport canvas (e.g. machine scenario selector). */
  public function viewportHeader(_host:WorkbenchHost, _availableWidth:Float):Null<View> return null;

  /** Optional footer strip placed below the 3D viewport canvas (e.g. parametric part timeline). */
  public function viewportFooter(_host:WorkbenchHost):Null<View> return null;

  /** Optional HUD overlay layers stacked over the 3D viewport canvas. */
  public function viewportHudLayers(_host:WorkbenchHost, _availableWidth:Float):Array<StackChild> return [];

  /** Optional viewport shortcut strip mode badge and hints contributed while this workbench is active. */
  public function viewportShortcuts(_host:WorkbenchHost):Null<ViewportShortcutContext> return null;

  /** Optional 2D/3D-projected overlay layers drawn over `EditorPerspectiveViewport`. */
  public function viewportOverlays(_context:WorkbenchContext):Array<ViewportOverlayLayer> return [];

  /** New viewport handles, which the caller disposes. */
  public function viewportHandles(context:WorkbenchContext):Null<ViewportParameters> return null;
}
