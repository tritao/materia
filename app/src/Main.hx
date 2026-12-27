package app;

import app.project.SceneCollision.SceneCollisionPair;
import app.project.DesignProject.DesignSelection;
import app.project.DesignProject.ProjectStart;
import app.ui.AppPreferences;
import app.ui.AppSettings;
import app.simulation.ApplicationPresentationSnapshot;
import app.simulation.ApplicationSimulation;
import app.bim.ArchKitPanel;
import app.project.DesignProject;
import app.ui.EditorAppearance;
import app.ui.EditorLauncher;
import app.ui.EditorMode;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.ui.EditorSceneTree;
import app.ui.EditorSessionManager;
import app.ui.EditorStyles;
import app.ui.EditorToolbarLayout;
import app.ui.EditorWorkspaceLayout;
import app.cad.HxonCodePanel;
import projectkit.scene.HxonFileWatcher;
import app.simulation.LaserProfileSessionProvider;
import app.simulation.MachineControlModel;
import app.simulation.MissionController;
import processkit.moonraker.PrinterLink;
import app.simulation.PrinterMirror;
import app.project.ProjectDocumentSession;
import app.simulation.ProjectKinematicPreview;
import projectkit.scene.ProjectLoadControl;
import app.project.ProjectManifestSnapshot;
import app.project.ProjectSourceLoader;
import app.project.ProjectVariantController;
import app.project.SceneCollision;
import app.project.SceneDocumentController;
import app.project.SceneFileDialogs;
import app.simulation.SensorConfiguration;
import app.simulation.SimulationBuildJob;
import app.simulation.SimulationStopJob;
import app.ui.ViewportAnnotations;
import app.simulation.ViewportRobotAnnotations;
import app.project.WorkspaceSaveWorker;
import app.ui.EditorToolbarLayout.EditorToolbarDensity;
import app.project.ProjectLoadJob.ExampleLoadJob;
import app.editor.machine.CharacterPreview;
import app.editor.chrome.EditorChrome;
import app.editor.chrome.EditorMenus;
import app.editor.chrome.EditorToolbar;
import app.editor.chrome.ExampleCatalog;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.editor.machine.FidelityPanel;
import app.editor.machine.FidelityPanel.GeometryPreviewTransport;
import app.editor.ProjectUiExtension;
import app.editor.ReadScope;
import app.editor.machine.TelemetryPanel;
import app.workbench.Workbench.WorkbenchHost;
import app.workbench.WorkbenchRegistry;
import cadkit.CadKitError;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import haxeon.editor.TextDocument;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.Rect;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.docking.DockWorkspaceSnapshot;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspacePersistence;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspaceStorage;
import haxeon.ui.host.UiApplication;
import haxeon.ui.host.UiApplication.UiDiagnosticsProvider;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.icons.IconName;
import haxeon.ui.lab.ComponentLab;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutBindings;
import haxeon.ui.settings.ShortcutsPanel.ShortcutsPanelController;
import haxeon.ui.style.StyleClass;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.AppShell;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.text.Text;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import robotkit.world.RobotWorld;
import std.Observable;
import std.json.Json;
import std.json.JsonValue;

/**
  Small executable driver for the shared reference-editor shell.

  The reusable UIKit desktop host owns the window, rendering, input, and
  diagnostics lifecycle; this executable only configures the editor.
 */
class Main {
  public static inline final DEFAULT_WINDOW_WIDTH:Int = 1600;
  public static inline final DEFAULT_WINDOW_HEIGHT:Int = 1000;
  @:processWide("the one editor a development host keeps across reloads, on the editor's thread")
  static var liveEditor:Null<ReferenceEditorApp>;
  @:processWide("the one session the development host drives, all from its own thread")
  static var liveSession:Null<EditorSession>;

  internal static function setLiveEditor(editor:Null<ReferenceEditorApp>):Void liveEditor = editor;

  public static function start(arguments:String):Void {
    if (liveSession != null) throw new Exception("Materia development session is already active");
    var values = JsonText.parse(arguments, "the live arguments").asList();
    if (values == null) throw new Exception("Live arguments must be a JSON array");
    var parsed:Array<String> = [];
    for (value in values) {
      var text = value.asText();
      if (text == null) throw new Exception("Live arguments must be strings");
      parsed.push(text);
    }
    liveSession = open(parsed);
  }

  public static function tick():Int {
    var current = liveSession;
    if (current == null) return 0;
    if (current.tick()) return 1;
    return 0;
  }

  public static function saveState():String {
    var editor = liveEditor;
    return editor == null ? "" : editor.liveState();
  }

  public static function restoreState(value:String):Void {
    var editor = liveEditor;
    if (editor != null && value != "") editor.restoreLiveState(value);
  }

  public static function close():Int {
    var current = liveSession;
    liveSession = null;
    liveEditor = null;
    return current == null ? 0 : current.close();
  }

  public static function main():Int return EditorLauncher.main();

  /** Open the same editor as main(), while letting an embedding host pump it. */
  public static function open(args:Array<String>):EditorSession return EditorLauncher.open(args);
}

/** A running editor that its embedder pumps: `tick` until it returns false, then `close`. */
class EditorSession {
  final step:() -> Bool;
  final stop:() -> Void;
  var closed = false;

  public function new(step:() -> Bool, stop:() -> Void) {
    this.step = step;
    this.stop = stop;
  }

  public function tick():Bool return !closed && step();

  public function close():Int {
    if (!closed) {
      closed = true;
      stop();
    }
    return 0;
  }
}

/** Shared/app integration object passed to a platform frame loop. */
@:allow(app.CoreProjectSourceTests)
@:allow(app.ui.EditorLauncher)
@:allow(app.ui.EditorSessionManager)
@:allow(app.MachineTendingProjectTests)
@:allow(app.MachiningProjectTests)
@:allow(app.editor.bim.ArchitectureDomain)
@:allow(app.editor.blueprint.BlueprintDomain)
@:allow(app.editor.chrome.EditorChrome)
@:allow(app.editor.commands.EditorDocumentCommands)
@:allow(app.editor.chrome.EditorMenus)
@:allow(app.editor.chrome.EditorToolbar)
@:allow(app.editor.chrome.ExampleCatalog)
@:allow(app.editor.extrusion.ExtrusionLibraryPanel)
@:allow(app.editor.HierarchyPanel)
@:allow(app.editor.extrusion.MotedisCatalogPanel)
@:allow(app.editor.machine.HobberScenePanel)
@:allow(app.editor.machine.InspectionCameraPanel)
@:allow(app.editor.InspectorPanel)
@:allow(app.editor.machine.MachineControlPanel)
@:allow(app.editor.ObservableInspectorHeading)
@:allow(app.editor.RecipeDomain)
@:allow(app.editor.commands.SceneObjectCommands)
@:allow(app.editor.commands.SceneViewCommands)
@:allow(app.editor.machine.SensorPanel)
@:allow(app.editor.cad.SheetWorkflowPanel)
@:allow(app.editor.sketch.SketchPanel)
@:allow(app.editor.chrome.StartPanel)
@:allow(app.workbench.CadWorkbench)
@:allow(tests.DepthCapture)
@:allow(tests.DesignHostTests)
@:allow(tests.DesignProjectTests)
@:allow(tests.NestedAssemblyTests)
@:allow(tests.SubassemblyEditorTests)
@:allow(tests.DocumentPathTests)
@:allow(tests.EditorSettingsDialogTests)
@:allow(tests.ExtrusionLibraryTests)
@:allow(tests.SupplierHardwareEditorTests)
@:allow(tests.MachineControlTests)
@:allow(tests.MissionJobsTests)
@:allow(tests.ObjectNameTests)
@:allow(tests.PresentationCapture)
@:allow(tests.ProjectUiFrameTests)
@:allow(tests.ProjectVariantsTests)
@:allow(tests.SceneCollisionTests)
@:allow(tests.SceneEditingTests)
@:allow(tests.SimulationStopJobTests)
@:allow(tests.SketchPanelTests)
@:allow(tests.StartPageTests)
@:allow(SceneAddMenuDiagnostics)
@:allow(InspectorResizeTests)
@:allow(SceneTreeHoverTests)
@:allow(tests.HeadlessEditorProfile)
@:allow(tests.MissionRetention)
@:allow(tests.MachineControlRetention)
@:allow(tests.CncRetention)
@:allow(app.PrinterPreviewAcceptanceTests)
class ReferenceEditorApp implements UiApplication implements UiDiagnosticsProvider implements WorkbenchHost implements Observable implements std.Disposable {
  @:processWide("always empty: the answer without collisions, which its readers only list")
  static final NoCollisionPairs:Array<SceneCollisionPair> = [];
  public static inline final WORKSPACE_KEY:String = "reference-editor";
  /** When the status selection text was last clicked to copy it, `std.time.Clock.unixTime()`. */
  var statusCopiedAt:Float = -100.0;

  public final ui:UiContext;
  @:allow(tests.MillMissionTests) @:allow(tests.MissionRetention) internal var appearance:EditorAppearance;
  public final commands:CommandRegistry;
  public final workspace:DockWorkspaceModel;
  var workspacePanelContents:Array<DockPanelContent> = [];
  public final workspacePath:String;
  @:allow(app.editor.chrome.StartPanel) final thumbnails:app.editor.chrome.DocumentThumbnails;
  public final world:RobotWorld;
  public final simulation:ApplicationSimulation;
  public private(set) var simulationBuild:Null<SimulationBuildJob>;
  public private(set) var simulationStop:Null<SimulationStopJob>;
  /** The phase of `simulationBuild` the transport bar shows. */
  var simulationBuildPhase:String = "";
  var closeAfterSimulationStop:Null<() -> Void>;
  /** A build asked for while the last simulation's native resources were still in release. */
  var prepareAfterSimulationStop:Null<() -> Void>;
  var afterSimulationBuild:Null<() -> Void>;
  var resumeAfterSimulationBuild = false;

  final storage:FileDockWorkspacePersistence;
  @:allow(tests.HeadlessEditorProfile) final workspaceSaves:WorkspaceSaveWorker;
  var chosenPreviewFidelity:Null<nativekit.sim.SimulationFidelity> = null;
  /** The level Preview runs: the user's choice while the open project supports it, else the first level it supports. */
  public var previewFidelity:nativekit.sim.SimulationFidelity {
    get {
      var chosen = chosenPreviewFidelity;
      if (chosen != null && simulation.previewBlock(chosen, session) == null) return chosen;
      for (level in FidelityPanel.LEVELS) {
        if (simulation.previewBlock(level, session) == null) return level;
      }
      return chosen ?? nativekit.sim.SimulationFidelity.Kinematic;
    }
    set(level) {
      chosenPreviewFidelity = level;
      return level;
    }
  }
  public private(set) var kinematicPreview:Null<ProjectKinematicPreview> = null;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public private(set) var previewTransport:Null<GeometryPreviewTransport> = null;

  function geometryPlaying():Bool {
    var preview = kinematicPreview;
    return preview != null && preview.cursor.playing;
  }

  /** Whether the transport may act: nothing is being built or stopped, and the open document can be simulated. */
  public function canSimulate():Bool return activeDomain()?.supportsSimulation() != false && !documents.blocked()
    && !simulationBusy();

  /**
   * Whether a simulation is being built, or stopped and still in the scene. Once a stopped one is detached the document
   * is free to edit, although its native resources may still be in release; a build or a close waiting for them is busy.
   */
  function simulationBusy():Bool {
    if (simulationBuild != null || prepareAfterSimulationStop != null || closeAfterSimulationStop != null) return true;
    final stop = simulationStop;
    return stop != null && !stop.isDetached();
  }

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void {
    var old = kinematicPreview;
    kinematicPreview = null;
    previewTransport = null;
    if (old != null) {
      old.dispose();
      if (reason != null) log("Geometry preview closed: " + reason);
      if (sceneCollision != null) {
        sceneCollision.dispose();
        sceneCollision = null;
      }
    }
  }

  public function openGeometryPreview():Void {
    if (simulation.isActive()) throw "Stop the current simulation before opening geometry preview";
    machineControlPanel.commitGesture();
    var candidate = new ProjectKinematicPreview(session, scene, simulation.timestep);
    closeGeometryPreview();
    kinematicPreview = candidate;
    previewTransport = new GeometryPreviewTransport(candidate.cursor, log);
    enterSimulationMode();
  }

  final domains = app.editor.EditorDomainRegistry.create();
  public private(set) var session:ProjectDocumentSession;
  final recipeRegistry:Null<machinekit.component.ComponentRegistry>;

  /** Every tab, including a staged or restored one, uses this editor host's recipes. */
  function createSession():ProjectDocumentSession return new ProjectDocumentSession(false, recipeRegistry);

  final openTabs:Array<app.editor.chrome.DocumentTabBar.DocumentTab> = [];
  var activeTabIndex:Int = 0;
  var tabRevision:Int = 0;
  @:unobservable var nextTabId:Int = 2;

  function makeTab(tabSession:ProjectDocumentSession):app.editor.chrome.DocumentTabBar.DocumentTab
    return EditorSessionManager.makeTab(this, tabSession);

  function isEmptyUntitledTab():Bool return EditorSessionManager.isEmptyUntitledTab(this);

  /** New: reuses an empty untitled tab, and otherwise opens another one, so no document is replaced. */
  @:allow(app.editor.commands.EditorDocumentCommands) function requestNewInTab():Void
    EditorSessionManager.requestNewInTab(this);

  /** New part: like New, it never replaces a document. */
  @:allow(app.editor.commands.EditorDocumentCommands) function requestNewPartInTab():Void
    EditorSessionManager.requestNewPartInTab(this);

  /** Runs an action that installs a document, in the tab New would use. */
  @:allow(app.editor.chrome.StartPanel) function requestRunInTab(action:() -> Void):Void
    EditorSessionManager.requestRunInTab(this, action);

  /** Brings the document that was just opened in front of the Start page, keeping the panel its domain chose. */
  function showDocument():Void EditorSessionManager.showDocument(this);

  /** The path the active document has in the recent files: its design project's when it is part of one. */
  function recentPath():Null<String> return session.designProject?.path ?? session.path;

  /** Pictures the active document for its recent-files card. The document is already saved, so a failure is only logged. */
  function captureThumbnail():Void EditorSessionManager.captureThumbnail(this);

  @:allow(app.editor.commands.EditorDocumentCommands) function requestOpenInTab():Void
    EditorSessionManager.requestOpenInTab(this);

  function openPathInNewTab(path:String):Void EditorSessionManager.openPathInNewTab(this, path);

  function installInNewTab(load:(ProjectDocumentSession) -> Void):Void EditorSessionManager.installInNewTab(this, load);

  function requestNewProject():Void EditorSessionManager.requestNewProject(this);

  function requestProjectTemplate(kind:projectkit.authoring.ProjectModel.DocumentKind, name:String):Void
    EditorSessionManager.requestProjectTemplate(this, kind, name);

  function createProject(destination:std.fs.Path, start:ProjectStart):Void
    EditorSessionManager.createProject(this, destination, start);

  function refreshDependentAssemblies(saved:String):Void EditorSessionManager.refreshDependentAssemblies(this, saved);

  /** Undo and redo can return an assembly to its saved state, where a postponed refresh can go ahead. */
  function retryPendingRefresh():Void EditorSessionManager.retryPendingRefresh(this);

  function openProjectRoot(selection:DesignSelection):Void
    EditorSessionManager.openProjectRoot(this, selection);

  final projectLinkEditor = new app.editor.ProjectLinkEditor();

  function editProject(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      change:projectkit.authoring.ProjectEdit):Void EditorSessionManager.editProject(this, project, link, change);

  function openProjectLink(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      ?root:DesignSelection):Void EditorSessionManager.openProjectLink(this, project, link, root);

  function cycleTab(delta:Int):Void EditorSessionManager.cycleTab(this, delta);

  /** The tab, by ID, that waits for the user to give up the simulation of the active one. */
  var pendingTab:Null<String> = null;

  /** Switches tabs for the user, who is asked first when that would discard a simulation. */
  function requestTab(index:Int):Void EditorSessionManager.requestTab(this, index);

  /** Answers the question `requestTab` asked. */
  function resolvePendingTab(switching:Bool):Void EditorSessionManager.resolvePendingTab(this, switching);

  function activateTab(index:Int):Void EditorSessionManager.activateTab(this, index);

  function switchTab(index:Int):Void EditorSessionManager.switchTab(this, index);

  function openNewTab():Void EditorSessionManager.openNewTab(this);

  /** Adds an empty tab and switches to it, leaving the panels as they are until it has its document. */
  function addTab():Void EditorSessionManager.addTab(this);

  function closeTab(index:Int):Void EditorSessionManager.closeTab(this, index);

  function removeTab(tabId:String):Void EditorSessionManager.removeTab(this, tabId);

  // Check all dirty documents before closing the window. A cancelled prompt
  // leaves every tab open and keeps the document under review active.
  function confirmCloseTabs(start:Int, close:() -> Void):Void
    EditorSessionManager.confirmCloseTabs(this, start, close);

  function activeDomain():Null<app.editor.EditorDomain>
    return domains.find(domain -> domain.isActive(session));

  function syncDomainLayout():Void {
    for (domain in domains) {
      domain.syncLayout(workspace, session, mode == EditorMode.Design, false,
        perspectiveViewport != null);
    }
    if (session.designProject == null) workspace.close("design-documents");
    else workspace.open("design-documents", "hierarchy");
  }

  public function showDrawingPanel(id:String):Void {
    final domain = activeDomain();
    if (domain == null) return;
    if (mode != EditorMode.Design) switchMode(EditorMode.Design);
    if (domain.showPanel(workspace, session, id)) invalidateView();
  }
  public final printerLink:PrinterLink;
  /** The document whose printer model follows the machine `printerLink` is connected to, and its design pose. */
  var mirrored:Null<PrinterMirror> = null;
  public var mirrorPrinter:Bool {
    get return mirrored != null;
  }
  var reportedPrinterSummary:String = "";

  public private(set) var documents:SceneDocumentController;
  @:borrowed public var scene:EditorScene {
    get return session.scene;
  }
  public final files:Null<SceneFileDialogs>;
  var sceneGeneration:Int = 0;
  @:allow(tests.BlueprintEditorTests) @:allow(tests.LinkedPartSuppressionTests) @:allow(tests.PatternEditorTests) @:allow(InspectorResizeTests) @:allow(SceneTreeHoverTests) @:allow(app.editor.HierarchyPanel) @:allow(app.editor
    .commands.SceneObjectCommands) var treeModel:EditorSceneTree;
  internal final telemetry:TelemetryPanel;
  internal final missionPanel = new app.editor.machine.MissionPanel();
  public private(set) var missionController:MissionController;
  public private(set) var projectVariants:ProjectVariantController;
  @:allow(tests.CncRetention) internal final cncPanel = new app.editor.machine.CncPanel();
  public final drawingSession = new app.editor.cad.MechanicalDrawingSession();
  @:allow(tests.MachineControlRetention) @:allow(app.editor.commands.EditorDocumentCommands) final machineControlPanel =
    new app.editor.machine.MachineControlPanel();
  @:allow(tests.HeadlessEditorProfile) internal final inspectionCamera = new app.editor.machine.InspectionCameraPanel();
  final sceneCard = new app.editor.viewport.SceneControlsCard();
  var inspectionCameraRequested = false;
  static inline final MAX_LOG_LINES:Int = 1000;
  static inline final PRINTER_MIRRORING = "Mirror is on: the model follows the real printer.";
  /** A new object that would look smaller than this is framed. */
  static inline final MIN_CREATED_PIXELS:Float = 48.0;
  final logLines:Array<String> = [];
  // The console view edits nothing: it is a read-only text area over this document, so its text is
  // selectable and copyable. logLengths holds each entry's code-point length for trimming old lines.
  final consoleDocument:TextDocument = new TextDocument("");
  final logLengths:Array<Int> = [];
  /** The last edit or command that failed, shown in the status bar until one succeeds or the selection moves on. */
  internal var lastFailure:Null<String> = null;
  var lastFailureSelection:String = "";
  @:allow(app.editor.commands.SceneViewCommands) var gridVisible:Bool = true;
  @:allow(app.editor.commands.SceneViewCommands) var cosmeticThreadsVisible:Bool = true;
  var simulationOverlaysVisible:Bool = true;
  /** COLLISION.md CL8b: the scene's collision world, its settings, and the toolbar's summary of what it found. */
  var collisionsVisible:Bool = true;
  var collisionNearMillimetres:Float = 10.0;
  var sceneCollision:Null<SceneCollision> = null;
  public private(set) var collisionSummary:Null<String> = null;
  var gridSnapEnabled:Bool = false;
  @:allow(app.editor.commands.SceneViewCommands) var gridSpacing:Float = 0.25;
  /** The viewport's lighting preset number, from the saved setting. */
  @:allow(app.editor.machine.InspectionCameraPanel) @:allow(app.editor
    .commands.SceneViewCommands) var lightingPreset:Int = 0;
  var paletteVisible:Bool = false;
  var toolbarMenuVisible:Bool = false;
  @:allow(app.editor.machine.HobberScenePanel) @:allow(app.editor.machine.SensorPanel) var viewportWidth:Float =
    Main.DEFAULT_WINDOW_WIDTH;
  var viewportHeight:Float = Main.DEFAULT_WINDOW_HEIGHT;
  var toolbarDensity:EditorToolbarDensity = Full;
  public private(set) var mode:EditorMode = EditorMode.Design;
  public private(set) var preferences:AppPreferences;
  /** The open Editor Settings dialog's state, or null while it is closed. */
  public private(set) var settingsPanel:Null<SettingsPanelController> = null;
  public private(set) var shortcutsPanel:Null<ShortcutsPanelController> = null;
  /** "general" or "shortcuts": the Editor Settings tab shown. */
  public private(set) var settingsTab:String = "general";
  /** The user's shortcut choices, applied to `commands` and saved with the settings. */
  public private(set) var shortcutBindings:ShortcutBindings;
  /** Samples per pixel the 3D viewport asks for; one is off. Kept when the viewport is replaced. */
  public private(set) var antialiasing:Int = AppPreferences.DEFAULT_ANTIALIASING;
  // Start page example that is queued to open; it runs a few frames later so "Opening..." is visible first.
  @:allow(app.editor.chrome.StartPanel) var startLoading:Null<ExampleEntry> = null;
  var projectOpenStartedAt:Float = 0.0;
  var projectFrameControl:Null<ProjectLoadControl> = null;
  var startLoadDelay:Int = 0;
  // Whether the queued document gets a tab of its own; the project the editor is launched with uses the first one.
  var startInOwnTab:Bool = false;
  // The manifest the user reviewed for the queued project, checked again just before its code runs.
  var startManifest:Null<ProjectManifestSnapshot> = null;
  // The worker-thread build behind startLoading, when the example is a project.
  var startJob:Null<ExampleLoadJob> = null;
  internal var startFailure:Null<String> = null;
  var startLoadingPhase:String = "Starting";
  var startLoadingElapsedSeconds:Int = 0;
  var startLoadingCancelling:Bool = false;
  var reportedMissionFailure:Null<String> = null;
  final startExamples = new app.editor.chrome.ExampleBrowser();
  var lastRecordedPath:Null<String> = null;
  // Each mode keeps the layout it was left in; the mode set itself is never persisted.
  final modeSnapshots:Map<String, DockWorkspaceSnapshot> = new Map();
  // Mode to return to when the simulation stops after Play switched into Simulate.
  var modeBeforePlay:Null<EditorMode> = null;
  var contextMenuVisible:Bool = false;
  @:allow(SceneAddMenuDiagnostics) @:allow(app.editor.HierarchyPanel) var hierarchyAddVisible:Bool = false;
  @:allow(app.editor.HierarchyPanel) var hierarchySearch:String = "";
  public final extrusionBrowser = new app.editor.extrusion.ExtrusionBrowser();
  var hierarchyMenuVisible:Bool = false;
  var hierarchyMenuX:Float = 0.0;
  var hierarchyMenuY:Float = 0.0;
  var hierarchyAddX:Float = 12.0;
  var hierarchyAddY:Float = 120.0;
  var renameId:Null<String> = null;
  var renameValue:String = "";
  var visibilityPopupVisible:Bool = false;
  var visibilityPopupX:Float = 0;
  var visibilityPopupY:Float = 0;
  var viewportOptionsVisible:Bool = false;
  var viewportOptionsX:Float = 0.0;
  var viewportOptionsY:Float = 0.0;
  var viewAngleMenuVisible:Bool = false;
  var viewAngleMenuX:Float = 0.0;
  var viewAngleMenuY:Float = 0.0;
  var contextMenuX:Float = 0.0;
  var contextMenuY:Float = 0.0;
  var componentLab:Null<ComponentLab> = null;
  var characterPreview:Null<CharacterPreview> = null;
  public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:allow(app.editor.machine.InspectionCameraPanel) final hostContext:Null<UiHostContext>;
  @:unobservable final hxonWatcher:HxonFileWatcher;
  /**
   * The editor's root, one description submitted every frame: a component over the editor's observed state, so a frame in
   * which nothing it read changed reuses the submitted tree, and otherwise only what read a change runs again.
   */
  @:unobservable final root:TrackedScope;
  @:unobservable var sceneInspector:Null<PropertyInspector> = null;
  @:unobservable var inspectorSelectionRevision:Int = -1;
  /** The selected object's rows, made again when the selection changes (`scenePropertiesKey`). */
  @:unobservable var sceneProperties:Null<Array<haxeon.ui.properties.PropertyDescriptor>> = null;
  @:unobservable var scenePropertiesKey:String = "";
  /**
   * The inspector state of the most recently selected objects, newest first, by `scenePropertiesKey`: an object selected
   * again shows its drafts, errors, open sections and scroll position as they were left.
   */
  @:unobservable var recentInspectors:Array<RecentInspector> = [];

  /** The inspector state of the object `key`, kept for the four most recently selected objects. */
  function inspectorState(key:String):PropertyInspectorController {
    var recent = recentInspectors;
    for (index in 0...recent.length) {
      if (recent[index].key == key) {
        var found = recent[index];
        if (index > 0) {
          recent.splice(index, 1);
          recent.unshift(found);
        }
        return found.state;
      }
    }
    var made = new RecentInspector(key, new PropertyInspectorController());
    recent.unshift(made);
    if (recent.length > 4) recent.pop();
    return made.state;
  }
  /** The selected sensor's rows, made again when it or the sensor model changes. */
  @:unobservable var sensorProperties:Null<Array<haxeon.ui.properties.PropertyDescriptor>> = null;
  @:unobservable var sensorInspectorSensor:Null<robotkit.model.Sensor> = null;
  @:unobservable var sensorInspectorModel:Null<robotkit.model.RobotModel> = null;
  internal var printerRevision:Int = 0;
  @:unobservable var reportedPrinterConfirmation:Null<processkit.moonraker.PrinterLink.PrinterConfirmation> = null;
  @:unobservable var reportedPrinterPhase:processkit.moonraker.PrinterLink.PrinterPhase =
    processkit.moonraker.PrinterLink.PrinterPhase.Disconnected;
  @:unobservable var reportedLaserFailure:Null<String> = null;
  var projectUiExtension:Null<ProjectUiExtension> = null;
  var projectUiReference:Null<String> = null;
  var projectUiError:Null<String> = null;
  public var projectInitialAction:Null<String> = null;
  var activeFramePresentation:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable var idleFramePresentation:Null<ApplicationPresentationSnapshot> = null;

  @:allow(app.editor
    .machine.InspectionCameraPanel) internal function currentFramePresentation():Null<ApplicationPresentationSnapshot>
    return simulation.isActive() || kinematicPreview != null ? activeFramePresentation : idleFramePresentation;
  @:unobservable var syncedPerspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:unobservable var syncedPerspectiveFrame:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable var syncedPerspectiveActive:Bool = false;
  @:unobservable var annotationPreviewKey:String = "";
  @:unobservable var annotationPreview:Array<app.simulation.ViewportRobotAnnotations.ViewportRobotAnnotation> = [];
  var refinementFrameSubmitted:Bool = false;
  final semanticRecordPath:Null<String>;
  var lastRecordedSelection:String = "";
  var lastSemanticAction:Null<{action:String, data:Any}> = null;
  public var sensors:SensorConfiguration {
    get return session.sensors;
  }

  public function new(?fonts:FontCollection,
      ?workspaceFile:String,
      ?theme:Theme,
      ?world:RobotWorld,
      ?hostContext:UiHostContext,
      ?setupScript:String,
      ?projectPath:String,
      ?recordPath:String,
      demo:Bool = false,
      ?files:SceneFileDialogs,
      ?projectVariant:String,
      ?recipeRegistry:machinekit.component.ComponentRegistry) {
    this.recipeRegistry = recipeRegistry;
    this.hostContext = hostContext;
    var renderRoot:() -> View = () -> new Text("");
    root = new TrackedScope("editor", () -> renderRoot());
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    machinekit.pendant.device.PendantDisplayDriver.register();
    machinekit.pendant.device.PendantLedDriver.register();
    #end
    printerLink = new PrinterLink(hostContext?.events);
    hxonWatcher = new HxonFileWatcher(() -> {
      final events = hostContext?.events;
      if (events != null) events.post(() -> {});
    });
    semanticRecordPath = recordPath;
    workspacePath = workspaceFile == null || workspaceFile == "" ? defaultWorkspacePath() : workspaceFile;
    preferences = AppPreferences.besideWorkspace(workspacePath);
    thumbnails = new app.editor.chrome.DocumentThumbnails(workspacePath);
    sceneCard.attach(preferences.store);
    appearance = new EditorAppearance(theme ?? savedThemeFor(preferences));
    if (fonts != null) HxonCodePanel.loadFont(fonts);
    ui = new UiContext(null, fonts, appearance.theme);
    ui.setStyleSheet(EditorStyles.styles());
    commands = ui.commands;
    this.world = world ?? new RobotWorld();
    simulation = new ApplicationSimulation(this.world, ApplicationSimulation.MUJOCO);
    simulation.backgroundPacing = hostContext != null;
    session = new ProjectDocumentSession(demo, recipeRegistry);
    storage = new FileDockWorkspacePersistence(workspacePath);
    workspaceSaves = new WorkspaceSaveWorker(storage, WORKSPACE_KEY);
    antialiasing = preferences.antialiasing;
    session.beforeReplace = simulation.clear;
    if (setupScript != null) {
      var scripted = session.openScript(setupScript);
      simulation.setBackend(scripted.backend);
      simulation.setTimestep(scripted.timestep);
    }
    // A window must paint its first frame before a project builds, so a hosted editor opens the launch
    // project on a worker thread once it is up. Without a window there is nothing to keep responsive.
    var deferredProject:Null<String> = null;
    var designFailure:Null<Exception> = null;
    var opened = false;
    if (projectPath != null) {
      try opened = session.tryOpenDesign(projectPath) catch (failure:Exception) designFailure = failure;
    }
    if (projectPath != null && !opened && designFailure == null) {
      if (hostContext != null) {
        deferredProject = projectPath;
      }
      else {
        var generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
        session.openGeneratedProject(generated, projectPath);
      }
    }
    // The initial viewport below already belongs to this generation. Saving must
    // not replace it or discard the user's framing.
    sceneGeneration = session.generation;
    // The launcher gives native file dialogs when its host has a window for them; a headless run opens none.
    this.files = files;
    var onDocumentChanged:() -> Void = () -> {};
    var onCommitDrag:() -> Void = () -> {};
    var onCancelDrag:() -> Void = () -> {};
    var onInvalidateView:() -> Void = () -> {};
    var onVariantApplied:() -> Void = () -> {};
    var onVariantBlocked:() -> Bool = () -> false;
    var onMissionSelect:(String) -> Void = _ -> {};
    documents = new SceneDocumentController(session, (save, path, complete) -> {
      var chooser = files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, () -> onDocumentChanged(), () -> onCommitDrag(), () -> onCancelDrag());
    #if !wasm
    if (files != null) documents.confirmUnsaved = files.confirmUnsaved;
    #end
    projectVariants = new ProjectVariantController(session,
      simulation, documents.requestRun, () -> onInvalidateView(), () -> onVariantApplied(), () -> onVariantBlocked(),
      () -> hostContext?.events);
    missionController = new MissionController(session, simulation, () -> onInvalidateView(),
      id -> onMissionSelect(id));
    treeModel = new EditorSceneTree(session.scene, session.projectAssemblyDefinition,
      domains.find(d -> d.isActive(session))?.hierarchyProvider(session));
    telemetry = new TelemetryPanel(demo);
    workspace = createWorkspaceModel();
    shortcutBindings = new ShortcutBindings(commands, preferences.store);

    // Every non-nullable field is now initialized; bind live callbacks and finish setup.
    renderRoot = view;
    session.beforeReplace = clearSimulation;
    onDocumentChanged = documentChanged;
    onCommitDrag = commitActiveDrag;
    onCancelDrag = cancelActiveDrag;
    onInvalidateView = invalidateView;
    onVariantApplied = () -> {
      documentChanged();
      commands.execute("scene.fit-all");
    };
    onVariantBlocked = () -> documents.blocked() || kinematicPreview != null;
    onMissionSelect = id -> {
      scene.selectTreeKey(session.assemblySceneId(id));
      invalidateView();
    };
    commands.onInvoked = (id, result) -> {
      switch (result.status) {
        case Rejected(message) | Failed(message):
          reportFailure((commands.get(id)?.label ?? id) + ": " + message);
        default:
      }
      if (semanticRecordPath != null) {
        recordSemantic("command",
          {
            id: id,
            status: '${result.status}',
            changed: result.changed,
            selected: scene.selectedId,
            documentPath: session.path,
            documentDirty: session.isDirty()
          });
      }
    };
    attachSceneRecorder();
    // The settings dialog edits the store directly; apply what it changes.
    preferences.store.onChanged(AppSettings.ANTIALIASING, _ -> {
      if (preferences.antialiasing != antialiasing) setAntialiasing(preferences.antialiasing, false);
    });
    preferences.store.onChanged(AppSettings.COLOR_SCHEME, _ -> {
      var dark = preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark";
      if (dark != appearance.dark) applyTheme(dark ? Theme.dark() : Theme.light());
    });
    preferences.store.onChanged("editors/3d", _ -> readViewSettings());
    preferences.store.onChanged("", _ -> {
      if (settingsPanel != null) invalidateView();
    });
    documents.busy = () -> startLoading != null
      || projectVariants.isLoading() || simulationBusy();
    session.onPartSaved = refreshDependentAssemblies;
    documents.openDesignProject = openProjectRoot;
    documents.openInBackground = openAcceptedInBackground;
    documents.opened = showDocument;
    documents.saved = captureThumbnail;
    openTabs.push({
      id: "tab-1",
      untitledLabel: "Untitled",
      session: session,
      documents: documents,
      projectVariants: projectVariants,
      missionController: missionController
    });
    final activeHost = hostContext;
    if (activeHost != null) {
      activeHost.onCloseRequested = close -> {
        for (tab in openTabs) tab.projectVariants.cancel();
        // A running build must not keep the window from closing: cancel it and let the normal prompt run.
        if (startJob != null) {
          abandonStartJob();
          startLoading = null;
        }
        // The process may not exit while a program is still being planned on a worker thread (see ProgramPlanner).
        function finishClose():Void confirmCloseTabs(0, () -> {
          motionkit.robot.ProgramPlanner.shutdown();
          close();
        });
        if (simulationStop != null) closeAfterSimulationStop = finishClose;
        else finishClose();
      };
    }
    treeModel.canChangeVisibility = () -> !documents.blocked();
    treeModel.onVisibilityChanged = () -> {

      invalidateView();
    };
    if (activeHost != null) {
      final gpuHost = activeHost;
      simulation.laserRendererFactory = () -> nativekit.scene.SceneRenderer.createBorrowedId(gpuHost.gpuRendererId);
      var viewport = new EditorPerspectiveViewport("scene-perspective", scene, gpuHost);
      perspectiveViewport = viewport;
      viewport.selectionTree = treeModel;
      viewport.setSampleCount(antialiasing);
      viewport.setLightingPreset(lightingPreset);
      configurePresentationViewport();
    }
    for (line in scene.part != null ? [
      "Part ready",
      "Double-click a dimension, type a value and press Enter to apply it. Escape cancels."
    ] : demo ? [
      "Demo scene ready",
      "Select a box; edit position or visibility",
      "Middle-drag to orbit; Shift+middle to pan; right-drag + WASD to fly; scroll to zoom"
    ] : [
      "Scene ready",
      "Use Add to create an object"
    ]) {
      log(line);
    }
    readViewSettings();
    observeScene();
    updateCommandContext();

    workspacePanelContents = buildWorkspacePanelContents();
    session.workbenches().registerPanels(workspace, workspacePanelContents, this);
    for (domain in domains) domain.registerPanels(workspace, workspacePanelContents, () -> session, files);
    workspace.listen(() -> {
      var viewport = perspectiveViewport;
      if (!workspace.isOpen("extrusions") && viewport != null) viewport.cancelExtrusionPick();
    });
    DockWorkspaceStorage.restoreOrDefault(workspace, storage, WORKSPACE_KEY);
    if (mode != EditorMode.Simulate) workspace.close("inspection-camera");
    // Layouts saved before transient panels existed can still contain them; they open only on request.
    for (id in TRANSIENT_PANELS) {
      if (workspace.isOpen(id)) workspace.close(id);
    }
    syncDomainLayout();
    var initialViewport = perspectiveViewport;
    if (designFailure != null) documents.fail(designFailure);
    else if (deferredProject != null) openProjectInBackground(deferredProject, projectVariant);
    else if (projectPath != null && initialViewport != null) {
      workspace.activate("perspective");
      scene.select("scene");
      initialViewport.frameSelected();
      activeDomain()?.onDocumentLoaded(session, workspace, initialViewport);
    }
    workspace.listen(queueWorkspaceSave);
    printerLink.onStatus = followPrinter;
    printerLink.onEvent = printerReported;
    cncPanel.printerControls = new app.editor.machine.CncPanel.PrinterControls(printerLink, commands);
    installCommands();
    shortcutBindings = new ShortcutBindings(commands, preferences.store);
  }

  /**
   * The per-frame update step, run before a build: samples live simulation state into the panels and the inspection
   * camera and advances viewport animation. Builds only read what it leaves.
   */
  public function updatePresentation(deltaSeconds:Float):Void {
    var viewport = perspectiveViewport;
    viewport?.flushAssemblyDrag();
    if (workspace.isOpen("start")) preferences.refreshRecentAvailability();
    projectVariants.update();
    updateProjectUiExtension();
    if (workspace.isOpen("machine-control")) machineControlPanel.update(this);
    else machineControlPanel.cancelGesture();
    machineControlPanel.updateLive(this, workspace.isOpen("machine-control"));
    if (workspace.isOpen("mission")) missionPanel.update(missionController);
    if (workspace.isOpen("cnc")) cncPanel.update(simulation, session);
    app.editor.cad.MechanicalDrawingPanel.update(this);
    var preview = kinematicPreview;
    if (preview != null) {
      activeFramePresentation = new ApplicationPresentationSnapshot(null,
        [],
        preview.poses(),
        nativekit.sim.SimulationFidelity.Kinematic,
        0,
        null,
        preview.cursor.time,
        preview.cursor.revision);
    }
    else if (simulation.isActive()) activeFramePresentation = simulation.capturePresentationSnapshot();
    else idleFramePresentation = simulation.capturePresentationSnapshot();
    var cameraVisible = workspace.isOpen("inspection-camera") || inspectionCamera.overlay;
    if (cameraVisible) inspectionCamera.update(this);
    viewport = perspectiveViewport;
    if (viewport != null) {
      configurePresentationViewport();
      viewport.setPlacementOptions(gridSnapEnabled, gridSpacing, gridVisible);
      var frame = currentFramePresentation(), active = simulation.isActive() || kinematicPreview != null;
      if (syncedPerspectiveViewport != viewport || syncedPerspectiveFrame != frame
        || syncedPerspectiveActive != active) {
        viewport.setSimulationState(active,
          frame == null ? [] : frame.environment,
          frame == null ? 0 : frame.revision,
          frame?.robots);
        syncedPerspectiveViewport = viewport;
        syncedPerspectiveFrame = frame;
        syncedPerspectiveActive = active;
      }
      var mission = missionController.currentPlayer();
      viewport.setSimulationOverlays(simulationOverlaysVisible);
      var inspectedSensor = ViewportAnnotations.panelVisible(workspace.root, "sensors") ? sensors.selected() : null;
      var annotationSettings = preferences.store;
      viewport.setAnnotations(new ViewportAnnotations(simulationOverlaysVisible,
        annotationSettings.getBool(AppSettings.SENSOR_MOUNTS),
        annotationSettings.getBool(AppSettings.SENSOR_READINGS),
        annotationSettings.getBool(AppSettings.LINK_FRAMES),
        annotationSettings.getBool(AppSettings.ANNOTATIONS_THROUGH_GEOMETRY),
        inspectedSensor == null ? null : sensors.robotId,
        inspectedSensor?.id,
        annotationSettings.getBool(AppSettings.COLLISION_DETAILS)));
      if (viewport.annotationsRequested()) {
        var previewKey = session.generation + ":" + sensors.document.revision + ":" + scene.visualRevision;
        if (annotationPreviewKey != previewKey) {
          annotationPreview = ViewportRobotAnnotations.authored(sensors, session.liveAssemblyState,
            session.assemblyUnitMetres());
          annotationPreviewKey = previewKey;
        }
        var annotationRevision = previewKey;
        if (active && frame != null) {
          annotationRevision += ":" + frame.revision;
          for (robot in frame.robots) {
            for (sensor in robot.sensors)
              annotationRevision += ":" + robot.id + ":" + sensor.sensorId + ":" + sensor.sequence;
          }
        }
        viewport.setAnnotationRobots(active && frame != null
          ? ViewportRobotAnnotations.measured(frame.robots, annotationPreview) : annotationPreview, annotationRevision);
      }
      viewport.setCosmeticThreads(cosmeticThreadsVisible);
      viewport.setCollisions(editingCollisions());
      viewport.setMissionOverlay((mission == null
        || !simulation.isActive() || !simulationOverlaysVisible) ? null : mission.overlay());
      viewport.advanceNavigation(deltaSeconds);
      if (viewport.advancePresentation(deltaSeconds)) invalidateView();
      viewport.preparePresentationFrame();
      if (!viewport.updateRetainedPaint()) invalidateView();
    }
    if (cameraVisible) {
      if (inspectionCamera.advancePresentation(deltaSeconds)) invalidateView();
      inspectionCamera.preparePresentationFrame();
      if (!inspectionCamera.requestPaintPatch()) invalidateView();
    }
  }

  /** Build the shared view tree for one host frame, after `updatePresentation`. */
  public function view():View {
    if (componentLab != null) return componentLab.view(ui);
    var workspaceView = new DockWorkspace(workspace, workspacePanelContents,
      availableHeight: Math.max(0.0, viewportHeight - EditorChrome.TOOLBAR_HEIGHT - EditorChrome.STATUS_HEIGHT));
    var layers:Array<StackChild> = [new StackChild("workspace",
      workspaceView,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    var documentDialog = EditorMenus.makeDocumentDialog(this);
    if (documentDialog != null) {
      layers.push(new StackChild("document-dialog",
        documentDialog,
        0.0,
        0.0,
        100,
        LayoutAxis.grow(),
        LayoutAxis.grow()));
    }
    var shellStyle = fillStyle();
    shellStyle.background = appearance.canvas;
    var shell = new AppShell(
      new Stack(layers),
      // No hand-written key: the toolbar and its command buttons track the fields they read.
      new ReadScope("editor-top-bar", context -> EditorChrome.topBar(this, context)),
      null,
      null,
      shellStyle,
      null,
      new ReadScope("editor-status-bar", context -> statusBar(context))
    );
    var windowLayers:Array<StackChild> = [new StackChild("shell",
      shell,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    if (documentDialog == null) {
      for (layer in EditorMenus.layers(this)) windowLayers.push(layer);
    }
    return new Stack(windowLayers);
  }

  /** The sketch command scope (its tool letters, Escape, undo) is active exactly while a sketch is being edited. */
  var sketchScopeActive:Bool = false;
  /** Which sections of the sketch panel are folded away (by name), and a revision for reactive rebuilds. */
  var sketchFolded:Map<String, Bool> = new Map();
  var sketchPanelRevision:Int = 0;

  function syncSketchScope():Void {
    var sketching = scene.hasActiveSketchEdit();
    if (sketching == sketchScopeActive) return;
    sketchScopeActive = sketching;
    if (sketching) {
      commands.pushScope(app.editor.sketch.SketchCommands.SCOPE);
      // The sketch panel opens beside the inspector while sketching and goes away with it.
      workspace.open("sketch", "inspector");
      // The sketch is drawn in the 3D view, so bring it forward if another tab (the Start page) is showing.
      if (workspace.isOpen("perspective")) workspace.activate("perspective");
      workspace.activate("sketch");
      // Starting a sketch turns the view to face its plane; the Look at button does it again after orbiting.
      // In a part only a face sketch turns the view, and it keeps the zoom so the face stays in sight.
      final part = scene.part;
      if (part == null) perspectiveViewport?.enterSketchView(true);
      else if (part.activeSketch?.onOutput == true && !part.editingOnlyDimension)
        perspectiveViewport?.enterSketchView();
    } else {
      commands.popScope(app.editor.sketch.SketchCommands.SCOPE);
      if (workspace.isOpen("sketch")) workspace.close("sketch");
      perspectiveViewport?.leaveSketchView();
    }
  }

  /** The scope of the Escape that leaves a plan tool, apart from the global one so that both can have the key. */
  static inline final PLAN_SCOPE = "plan";
  var planScopeActive:Bool = false;

  /** The plan's command scope is active exactly while a building is open. */
  function syncPlanScope():Void {
    final open = session.architecture != null;
    if (open == planScopeActive) return;
    planScopeActive = open;
    if (open) commands.pushScope(PLAN_SCOPE);
    else _ = commands.popScope(PLAN_SCOPE);
  }

  /** Whether a menu, dialog or the palette is open over the workspace. Escape is theirs then. */
  function overlayOpen():Bool return documents.blocked() || paletteVisible || settingsPanel != null || renameId != null
    || toolbarMenuVisible || contextMenuVisible || hierarchyAddVisible || hierarchyMenuVisible
    || visibilityPopupVisible || viewportOptionsVisible || viewAngleMenuVisible;

  /**
   * Whether Escape has a plan popover to close or a drawing tool to leave when the plan does not have the focus, as after
   * a click on a button that then disappears. A focused text field keeps the key, and so does a drag in the 3D view.
   */
  function canLeavePlanTool():Bool {
    final building = session.architecture;
    if (building == null || overlayOpen() || perspectiveViewport?.dragging() == true) return false;
    if (ui.focus.focusedNode()?.semantics?.role == AccessibilityRole.TextField) return false;
    return building.displayMenuOpen || building.checksOpen
      || (building.tool != "Select" && !ArchKitPanel.isDocumentView(building.tool));
  }

  /** What Escape does in the plan: closes its open popover, or else leaves the tool. */
  function leavePlanTool():Void {
    final building = session.architecture;
    if (building == null) return;
    if (building.displayMenuOpen || building.checksOpen) building.closePopovers();
    else ArchKitPanel.leaveTool(building);
    invalidateView();
  }

  /** Convenience entry point for a NativeKit host's layout phase. */
  public function submit(frame:LayoutFrame):RenderNode {
    syncSketchScope();
    syncPlanScope();
    perspectiveViewport?.advanceCamera();
    updatePresentation(frame.deltaSeconds);
    var selectionKey = scene.treeSelectionKey();
    activeDomain()?.onSelectionChanged(session, selectionKey);
    if (selectionKey != lastRecordedSelection) {
      lastRecordedSelection = selectionKey;
      recordSemantic("selection", {id: selectionKey});
    }
    if (lastFailure != null && selectionKey != lastFailureSelection) lastFailure = null;
    var saveError = workspaceSaves.takeError();
    if (saveError != null) log("Workspace save failed: " + saveError);
    viewportWidth = frame.width;
    viewportHeight = frame.height;
    toolbarDensity = EditorToolbarLayout.forWidth(toolbarDensity, frame.width);
    updateReadOnlyRobots();
    refinementFrameSubmitted = true;
    return ui.submit(root, frame);
  }

  /** Advance the character preview, then CAD preview refinement after a rendered frame. */
  public function tick():Void {
    pollExternalHxonChanges();
    activeDomain()?.tick(session, perspectiveViewport, invalidateView);
    pollSimulationStop();
    pollSimulationBuild();
    projectVariants.tick();
    final part = scene.part;
    final draft = part?.featureDraft;
    if (part != null && draft != null && draft.pending) {
      if (draft.ready(haxeon.platform.app.PlatformClock.now())) {
        part.previewFeature();
        invalidateView();
      } else {
        hostContext?.requestFrame();
      }
    }
    var queued = startLoading;
    if (queued != null) {
      final entry = queued;
      var job = startJob;
      var progressChanged = updateProjectLoadingProgress(job);
      if (job != null) {
        // A project is building on its worker thread, which wakes the host when its phase changes or it finishes. Draw
        // only when the shown phase or elapsed second changes (the spinner wakes the host for its own steps).
        if (!job.isFinished()) {
          if (progressChanged && hostContext != null) hostContext.requestFrame();
        } else {
          startJob = null;
          startLoading = null;
          clearProjectLoadingProgress();
          if (job.wasCancelled()) log("Cancelled opening " + queued.title);
          else try {
            job.control.phase("Installing the scene");
            final generated = job.take();
            installQueued(() -> ExampleCatalog.finish(this, entry, generated));
            job.control.phase("Rendering the first project frame");
            projectFrameControl = job.control;
          } catch (failure:Exception) {
            startFailure = "Could not open " + queued.title + ": " + '$failure';
            log(startFailure);
          }
          invalidateView();
        }
      } else if (startLoadDelay > 0) {
        startLoadDelay--;
        hostContext?.requestFrame();
      } else {
        try {
          final reviewed = startManifest;
          if (reviewed != null) reviewed.verify(reviewed.path);
          if (opensAtOnce(entry)) {
            installQueued(() -> {
              startJob = ExampleCatalog.begin(this, entry);
            });
          }
          else {
            startJob = ExampleCatalog.begin(this, entry);
          }
        } catch (failure:Exception) {
          startFailure = "Could not open " + queued.title + ": " + '$failure';
          log(startFailure);
        }
        // Quick examples opened inside begin(); only a project leaves a job to wait for.
        if (startJob == null) startLoading = null;
        else startJob.control.wakeOn(hostContext?.events);
        invalidateView();
      }
    }
    var preview = kinematicPreview;
    if (preview != null) {
      var transport = previewTransport;
      transport?.advance();
      preview.present();
      invalidateView();
      if (preview.needsFrame() && hostContext != null) hostContext.requestFrame();
    }
    if (simulationStop == null && simulation.isActive() && simulation.isRunning()) {
      simulation.pump();
      hostContext?.requestFrame();
    }
    printerLink.poll(std.time.Clock.unixTime());
    var printerSummary = printerLink.summary();
    var printerConfirm = printerLink.confirmation;
    var printerPhase = printerLink.phase();
    var printerChanged = printerSummary != reportedPrinterSummary || printerConfirm != reportedPrinterConfirmation
      || printerPhase != reportedPrinterPhase;
    if (printerSummary != reportedPrinterSummary) reportedPrinterSummary = printerSummary;
    if (printerPhase != reportedPrinterPhase) {
      reportedPrinterPhase = printerPhase;
      if (printerLink.active() || printerLink.error != null) log(printerSummary);
    }
    if (printerConfirm != reportedPrinterConfirmation) reportedPrinterConfirmation = printerConfirm;
    if (printerChanged) {
      printerRevision++;
      invalidateView();
    }
    var missionStatus = missionController.status();
    var missionFailure = missionStatus?.progress?.failure;
    if (missionFailure != reportedMissionFailure) {
      reportedMissionFailure = missionFailure;
      if (missionFailure != null) log("Mission failed: " + missionFailure);
    }
    var laserHost = LaserProfileSessionProvider.host(simulation);
    var laserFailure = laserHost?.failure;
    if (laserFailure != reportedLaserFailure) {
      reportedLaserFailure = laserFailure;
      if (laserFailure != null) reportFailure("Laser profiler: " + laserFailure);
    }
    if (characterPreview != null) {
      characterPreview.advance(scene);
      hostContext?.requestFrame();
    }
    for (text in scene.takeLiveDisplayNotices()) log(text);
    if (scene.hasLiveDisplays()
      && scene.advanceLiveDisplays(new app.editor.machine.LiveControls(MachineControlModel.axes(session),
      simulationStop == null ? app.editor.machine.LiveControls.simulated(simulation) : null))
      && hostContext != null) {
      hostContext.requestFrame();
    }
    var jogs = scene.takeLiveJogs();
    if (jogs.length > 0) session.applyLiveJogs(jogs);
    if (!refinementFrameSubmitted) return;
    refinementFrameSubmitted = false;
    var before = scene.visualRevision;
    var needsFrame = scene.advanceCadMeshRefinement();
    if ((needsFrame || scene.visualRevision != before) && hostContext != null) hostContext.requestFrame();
  }

  static function opensAtOnce(entry:ExampleEntry):Bool return EditorSessionManager.opensAtOnce(entry);

  function installQueued(install:() -> Void):Void EditorSessionManager.installQueued(this, install);

  /** True from launch until the project named on the command line has opened, failed, or been cancelled. */
  public function openingProject():Bool return startLoading != null || simulationBuild != null
    || prepareAfterSimulationStop != null;

  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public function prepareSimulation(?after:() -> Void):Void EditorSessionManager.prepareSimulation(this, after);

  public function cancelSimulationBuild():Void EditorSessionManager.cancelSimulationBuild(this);

  public function stopSimulation():Void EditorSessionManager.stopSimulation(this);

  function pollSimulationStop():Void EditorSessionManager.pollSimulationStop(this);

  function finishSimulationStop():Void EditorSessionManager.finishSimulationStop(this);

  function clearSimulation():Void EditorSessionManager.clearSimulation(this);

  function pollSimulationBuild():Void EditorSessionManager.pollSimulationBuild(this);

  /**
   * Queues a project without changing workspace tabs. Shared editor chrome owns loading feedback;
   * the worker keeps the window responsive and tick() installs the result.
   */
  public function openProjectInBackground(path:String, ?variantId:String):Void
    queueDocument(ExampleCatalog.launchEntry(path, variantId), false);

  /** Queues a file the user opened. Its tab comes with the finished project, so Cancel leaves the tabs as they are. */
  function openAcceptedInBackground(path:String, manifest:Null<ProjectManifestSnapshot>):Void
    queueDocument(ExampleCatalog.launchEntry(path), true, manifest);

  function queueDocument(entry:ExampleEntry, inOwnTab:Bool, ?manifest:ProjectManifestSnapshot):Void
    EditorSessionManager.queueDocument(this, entry, inOwnTab, manifest);

  /** CPU render completion; this measures frame submission, not monitor scan-out. */
  public function projectFrameRendered():Void EditorSessionManager.projectFrameRendered(this);

  /** Opens the Start page beside the 3D view. */
  public function showStartPage():Void EditorSessionManager.showStartPage(this);

  /** Queues the bundled example `id`, as its Start page card does; false when there is no such example. */
  public function openExampleById(id:String):Bool return EditorSessionManager.openExampleById(this, id);

  /** Queues a bundled example. It gets its tab once it is ready, so cancelling or failing leaves the tabs as they are. */
  @:allow(app.editor.chrome.StartPanel) function requestExample(entry:ExampleEntry):Void
    EditorSessionManager.requestExample(this, entry);

  /** Stops a project build that is running for the Start page. */
  @:allow(app.editor.chrome.StartPanel) function cancelExampleLoad():Void EditorSessionManager.cancelExampleLoad(this);

  @:allow(app.editor.chrome.StartPanel) function projectLoadingStatus():Null<projectkit.scene.ProjectLoadingStatus>
    return EditorSessionManager.projectLoadingStatus(this);

  function projectLoadingFailure():Null<String> return startFailure ?? projectVariants.snapshot().error;

  function updateProjectLoadingProgress(job:Null<ExampleLoadJob>):Bool
    return EditorSessionManager.updateProjectLoadingProgress(this, job);

  function clearProjectLoadingProgress():Void EditorSessionManager.clearProjectLoadingProgress(this);

  function cancelProjectLoading():Void EditorSessionManager.cancelProjectLoading(this);

  function dismissProjectLoadingFailure():Void EditorSessionManager.dismissProjectLoadingFailure(this);

  /** Lists files that came with the one being opened, so that each is one click away on the Start page. */
  @:allow(app.MainWeb) function rememberAlso(paths:Array<String>):Void {
    if (paths.length == 0) return;
    for (i in 0...paths.length) preferences.addRecent(paths[paths.length - 1 - i]);
    log("Also loaded, see Recent files on the Start page: " + paths.join(", "));
  }

  function requestOpenPath(path:String):Void {
    startFailure = null;
    openPathInNewTab(path);
  }

  public function invalidateView():Void {
    hostContext?.requestFrame();
  }

  public function context():UiContext return ui;

  /** Cancels the running project build without waiting for its worker, which no longer wakes this host. */
  function abandonStartJob():Void {
    final job = startJob;
    if (job == null) return;
    job.control.cancel();
    job.control.wakeOn(null);
    startJob = null;
  }

  public function syncHxonWatcher():Void {
    if (hostContext != null) _ = hxonWatcher.watch(session.watchedHxonDirectories());
  }

  function pollExternalHxonChanges():Void {
    if (!hxonWatcher.isWatching() || documents.blocked() || simulation.isActive()) return;
    final pending = hxonWatcher.takePending();
    if (pending.paths.length == 0 && !pending.rescan) return;
    if (session.applyExternalHxonChanges(pending.paths, pending.rescan)) {
      syncHxonWatcher();
      if (session.externalChangeNotice != null) log(session.externalChangeNotice);
      else log("Hot-reloaded external HXON change");
      invalidateView();
    }
  }

  public function dispose():Void {
    hxonWatcher.dispose();
    drawingSession.dispose();
    closeGeometryPreview();
    settingsPanel?.dispose();
    abandonStartJob();
    if (simulationStop != null) {
      try simulationStop.close() catch (error:Exception) log("Simulation stop failed while closing: "
        + '$error');
      simulationStop = null;
    }
    if (simulationBuild != null) {
      simulationBuild.close();
      simulationBuild = null;
    }
    for (tab in openTabs) tab.projectVariants.cancel();
    projectUiExtension?.dispose();
    sceneCollision?.dispose();
    sceneCollision = null;
    var saveError = workspaceSaves.close();
    if (saveError != null) log("Workspace save failed: " + saveError);
    simulation.dispose();
    world.close();
    files?.dispose();
    perspectiveViewport?.dispose();
    inspectionCamera.dispose();
    characterPreview?.dispose();
    for (tab in openTabs) tab.session.dispose();
    ui.dispose();
  }

  public function liveState():String return EditorLauncher.liveState(this);

  public function restoreLiveState(source:String):Void EditorLauncher.restoreLiveState(this, source);

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public function enableCharacterPreview(path:String,
      ?clipName:String,
      ?propPath:String,
      display:humankit.HumanDisplay = humankit.HumanDisplay.Mesh,
      ?route:Array<Array<Float>>,
      ?reachTarget:Array<Float>,
      ?reachClip:String):Void EditorLauncher.enableCharacterPreview(this,
    path,
    clipName,
    propPath,
    display,
    route,
    reachTarget,
    reachClip);

  /** The saved worker documents: the rack-to-table demo, and the gallery of every case the worker is built for. */
  public static inline final WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  public static inline final WORKER_GALLERY = "app/examples/worker-gallery.materia";

  /** Opens a saved worker example (the rack-to-table demo unless told otherwise) and steps or starts its simulation. */
  public function enableWorkerDemo(advanceTicks:Int = 0,
      realtime:Bool = false, document:String = WORKER_RACK_TO_TABLE):Void
    EditorLauncher.enableWorkerDemo(this, advanceTicks, realtime, document);

  public function hasCharacterPreview():Bool return characterPreview != null;

  public function enableComponentLab(?storyId:String):Void {
    componentLab = new ComponentLab(storyId);
    invalidateView();
  }

  /** Machine-readable application state paired with diagnostic frame captures. */
  public function diagnosticState():JsonValue return EditorLauncher.diagnosticState(this);

  public function resetWorkspace():Void {
    modeSnapshots.remove(mode.id);
    workspace.reset();
    log("Workspace reset");
    invalidateView();
  }

  function fileBar(context:BuildContext, compact:Bool):View return EditorChrome.fileBar(this, context, compact);

  function shortcutHint(commandId:String):String return EditorChrome.shortcutHint(this, commandId);

  function simulationStateLabel():String return EditorChrome.simulationStateLabel(this);

  function statusBar(context:BuildContext):View return EditorChrome.statusBar(this, context);

  function statusSelectionLabel():String return EditorChrome.statusSelectionLabel(this);

  function statusRuntimeLabel():String return EditorChrome.statusRuntimeLabel(this);

  static function createWorkspaceModel():DockWorkspaceModel return EditorSessionManager.createWorkspaceModel();

  function buildWorkspacePanelContents():Array<DockPanelContent>
    return EditorSessionManager.buildWorkspacePanelContents(this);

  function stopForVariants():Void _ = commands.execute("sim.stop");

  function updateReadOnlyRobots():Void {
    var simulatedIds = simulation.simulatedRobotIds();
    sensors.setReadOnlyRobots([for (id in world.robotIds()) if (!simulatedIds.contains(id)) id]);
  }

  function sceneAction(commandId:String, label:String, icon:Null<IconName>, ?classes:Array<StyleClass>):CommandButton {
    var action = new CommandButton(commandId, commands, variant: commandId == "scene.apply-sketch"
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: label, leadingIcon: icon, classes:);
    return action;
  }

  function startRename(id:String):Void {
    var item = scene.object(id);
    if (item == null || !canEditObjects()) return;
    renameId = id;
    renameValue = item.label;
    hierarchyMenuVisible = false;
    invalidateView();
  }

  function finishRename():Void {
    var id = renameId;
    if (id == null) return;
    try {
      scene.setName(id, renameValue);
      renameId = null;
      lastFailure = null;
      invalidateView();
    } catch (error:Exception) reportFailure("Rename failed: " + '$error');
  }

  static function savedThemeFor(preferences:AppPreferences):Theme return preferences.store
    .getString(AppSettings.COLOR_SCHEME)
    == "dark" ? Theme.dark() : Theme.light();

  function savedTheme():Theme return savedThemeFor(preferences);

  function applyTheme(theme:Theme):Void {
    appearance = new EditorAppearance(theme);
    ui.setTheme(appearance.theme);

    invalidateView();
    hostContext?.requestFrame();
  }

  /** Copies the saved grid and lighting settings into the fields the viewport and toolbar read. */
  function readViewSettings():Void {
    var store = preferences.store;
    gridVisible = store.getBool(AppSettings.GRID_VISIBLE);
    cosmeticThreadsVisible = store.getBool(AppSettings.COSMETIC_THREADS);
    simulationOverlaysVisible = store.getBool(AppSettings.SIMULATION_OVERLAYS);
    collisionsVisible = store.getBool(AppSettings.COLLISIONS_VISIBLE);
    collisionNearMillimetres = store.getFloat(AppSettings.COLLISION_NEAR);
    gridSnapEnabled = store.getBool(AppSettings.GRID_SNAP);
    gridSpacing = store.getFloat(AppSettings.GRID_SPACING);
    lightingPreset = Math.max(0, AppSettings.LIGHTING_PRESETS.indexOf(store.getString(AppSettings.LIGHTING))).toInt();
    var viewport = perspectiveViewport;
    if (viewport != null) {
      viewport.setLightingPreset(lightingPreset);
      viewport.setCosmeticThreads(cosmeticThreadsVisible);
    }
    invalidateView();
  }

  /** Opens the Editor Settings dialog on its first category. */
  public function openSettings():Void {
    if (settingsPanel == null) settingsPanel = new SettingsPanelController(preferences.store, invalidateView);
    if (shortcutsPanel == null) {
      shortcutsPanel = new ShortcutsPanelController(shortcutBindings,
        invalidateView);
    }
    paletteVisible = false;
    contextMenuVisible = false;
    toolbarMenuVisible = false;
    invalidateView();
  }

  public function showSettingsTab(tab:String):Void {
    if (tab != "general" && tab != "shortcuts") throw 'Unknown settings tab: $tab';
    settingsTab = tab;
    invalidateView();
  }

  public function closeSettings():Void {
    if (settingsPanel == null) return;
    settingsPanel.dispose();
    settingsPanel = null;
    shortcutsPanel = null;
    invalidateView();
  }

  static function textLines(lines:Array<String>):View return new Column([for (index in 0...lines.length)
    new Keyed("line:" + index, new Text(lines[index]))]);

  @:allow(app.editor.ProjectUiExtension) static function actionRowStyle():LayoutStyle {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap,
      rowGap = 4.0
    };
    return style;
  }

  static function actionColumnStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return style;
  }

  function viewportWithControls(context:BuildContext, content:View, availableWidth:Float):View
    return EditorToolbar.viewportWithControls(this, context, content, availableWidth);

  function gridSpacingLabel():String {
    var tenths = Math.round(gridSpacing * 10.0);
    return '${(tenths / 10).toInt()}' + "." + '${tenths % 10}';
  }

  function menuTriggerBounds(event:UiEvent):Rect {
    var root = ui.root;
    var node = root == null || event.currentTarget == null ? null : root.find(event.currentTarget);
    var resolved = node?.resolved;
    return resolved == null ? new Rect(event.x, event.y, 0.0, 0.0) : resolved.clippedViewportBounds();
  }

  /**
   * The scene's colliding and near pairs (COLLISION.md CL8b), and the toolbar's summary; none when
   * the setting is off. While a simulation runs, bodies follow its presentation (CL8c) and resting
   * contact is tolerated. The world answers once per scene revision or presented frame.
   */
  function editingCollisions():Array<SceneCollisionPair> {
    final bp = session.blueprintAssembly;
    final integrityPairs = (bp != null && bp.integrityOverlay.enabled && bp.integrityOverlay.active)
      ? bp.integrityOverlay.toCollisionPairs() : NoCollisionPairs;
    if (!collisionsVisible) {
      collisionSummary = null;
      return integrityPairs;
    }
    var collision = sceneCollision;
    if (collision == null) {
      collision = new SceneCollision(() -> new collisionkit.native.NativeCollisionWorld());
      sceneCollision = collision;
    }
    var pairs:Array<SceneCollisionPair>;
    var frame = simulation.isActive() || kinematicPreview != null ? activeFramePresentation : null;
    try pairs = frame == null ? collision.query(scene, session,
      collisionNearMillimetres / 1000.0) : collision.query(scene,
      session,
      collisionNearMillimetres / 1000.0,
      SceneCollision.SIMULATION_CONTACT,
      frame.environment,
      frame.revision) catch (error:Exception) {
        collisionSummary = "Collisions unavailable: " + '$error';
        return integrityPairs;
      }
    collisionSummary = SceneCollision.summary(pairs, id -> {
      var item = scene.object(id);
      return item == null ? id : item.label;
    });
    return integrityPairs.length == 0 ? pairs : pairs.concat(integrityPairs);
  }

  /** Defer launch requests until Simulate; opening a scene never adds a Design camera. */
  public function requestInspectionCamera():Void {
    inspectionCameraRequested = true;
    if (mode == EditorMode.Simulate) openInspectionCamera();
  }
  public function openInspectionCamera():Void EditorSessionManager.openInspectionCamera(this);

  function configurePresentationViewport():Void EditorSessionManager.configurePresentationViewport(this);

  function editPresentationOffset(viewport:EditorPerspectiveViewport):Void
    EditorSessionManager.editPresentationOffset(this, viewport);

  function saveViewportView(viewport:EditorPerspectiveViewport,
      ?sections:Array<materia.presentation.AssemblyPresentation.SectionPlane>):Void
    EditorSessionManager.saveViewportView(this, viewport, sections);

  function addPresentationStep(viewport:EditorPerspectiveViewport):Void
    EditorSessionManager.addPresentationStep(this, viewport);

  function perspectivePanel(context:BuildContext, availableWidth:Float):View {
    return perspectiveViewport
      == null ? new Text("Perspective rendering requires the desktop GPU host.") : viewportWithControls(context,
      perspectiveViewport,
      availableWidth);
  }

  /** Retained by what it observes; the log's text area observes its document. */
  function consolePanel(context:BuildContext):View
    return EditorSessionManager.consolePanel(this, context);

  @:allow(app.editor.ObservableInspectorHeading) @:allow(app.editor.InspectorPanel) @:allow(app.editor
    .machine.MachineControlPanel) @:allow(app.editor.RecipeDomain) @:allow(app.workbench.CadWorkbench) function sectionHeading(label:String,
      ?style:LayoutStyle):Text {
    return new Text(label, style, appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(11.0), Length.px(0.8)));
  }

  /**
   * Runs an edit that may fail on its CAD document: a rejected parameter, a feature that does not recompute, or
   * a kernel error (in the browser, also a kit with no web build), or one the scene refuses. The failure is reported
   * and the edit dropped.
   */
  public function runSceneEdit(label:String,
      action:() -> Bool):Void {
    // Cleared first, so that a refusal reported during the action stays in the status bar.
    lastFailure = null;
    try {
      action();
    } catch (error:ParametricError) {
      reportFailure(label + ": " + error.message);
    } catch (error:RecomputeError) {
      reportFailure(label + ": " + error.toString());
    } catch (error:CadKitError) {
      reportFailure(label + ": " + error.toString());
    } catch (error:Exception) {
      reportFailure(label + ": " + '$error');
    }

  }

  public function selectedTreeKey():Null<String> return treeModel?.selectionKey();

  public function printerMirrorBlocked():Null<String>
    return PrinterMirror.blocked(session, simulation.isActive(), kinematicPreview != null);

  public function startPrinterMirror():Void EditorSessionManager.startPrinterMirror(this);

  public function stopPrinterMirror(?why:String):String return EditorSessionManager.stopPrinterMirror(this, why);

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  function followPrinter(status:processkit.moonraker.MoonrakerStatus):Void
    EditorSessionManager.followPrinter(this, status);

  function printerReported(text:String, failed:Bool):Void EditorSessionManager.printerReported(this, text, failed);

  /** Registers the commands of the editor itself, then those of the open document's workbenches. */
  function installCommands():Void EditorSessionManager.installCommands(this);

  /** The workbenches whose commands are in `commands`, and the ids of those. */
  var commandWorkbenches:Null<WorkbenchRegistry>;
  var workbenchCommandIds:Array<String> = [];

  /** Offers the commands of the open document's workbenches in place of those of the one before. */
  function syncWorkbenchCommands():Void EditorSessionManager.syncWorkbenchCommands(this);

  public function documentChanged():Void EditorSessionManager.documentChanged(this);

  function refreshScriptMaterialization(message:String):Void {
    try {
      var result = session.refreshScriptOverrides();
      simulation.setBackend(result.backend);
      simulation.setTimestep(result.timestep);
      documentChanged();
      log(message + "; Apply/Rebuild restarts simulation");
    } catch (error:Exception) reportFailure("Script override rejected: " + '$error');

  }

  public function canEditObjects():Bool return activeDomain()?.allowsGenericObjectEdits(session) != false
    && scene.part == null && session.scriptOwnership
    == null && !documents.blocked()
    && !simulation.isActive() && kinematicPreview == null
    && (perspectiveViewport == null || !perspectiveViewport.dragging());

  function commitActiveDrag():Void {
    var changed = machineControlPanel.dragging();
    machineControlPanel.commitGesture();
    var viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      var pointer = viewport.commitDrag();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
      changed = true;
    }
    if (!changed) return;

  }

  /** Follows the current document's scene: its selection, and the objects created in it. */
  function observeScene():Void {
    scene.onSelectionChanged = updateCommandContext;
    scene.onSketchRefused = reason -> reportFailure("Could not apply sketch: " + reason);
    scene.model.onCreated = revealCreated;
  }

  /** Frames a new object that is partly outside the 3D view or too small in it to notice; otherwise the view stays. */
  function revealCreated(id:String):Void {
    var viewport = perspectiveViewport, item = scene.object(id);
    if (viewport == null || item == null) return;
    var size = Math.max(item.width, Math.max(item.height, item.depth));
    var width = viewport.viewportWidth, height = viewport.viewportHeight, camera = viewport.camera;
    var centre = camera.project(item.x, item.y, item.z, width, height);
    if (centre != null) {
      // The view direction points back at the eye, so depth is measured against it.
      var eye = camera.eyePosition(), back = camera.viewDirection();
      var depth = camera.orthographic ? camera.distance
        : (eye[0] - item.x) * back[0] + (eye[1] - item.y) * back[1] + (eye[2] - item.z) * back[2];
      var pixels = size / camera.pixelSizeAt(depth, height), half = pixels / 2;
      if (pixels >= MIN_CREATED_PIXELS && centre.x >= half && centre.x <= width - half && centre.y >= half
        && centre.y <= height - half) {
        return;
      }
    }
    viewport.frameRegion(item.x, item.y, item.z, size);
  }

  /** Abandons the pointer gesture in progress. An open sketch stays open: only Cancel sketch or Discard drops it. */
  function cancelActiveDrag():Void {
    var viewport = perspectiveViewport;
    if (viewport != null && extrusionBrowser.picking) viewport.cancelExtrusionPick();
    machineControlPanel.cancelGesture();
    viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      var pointer = viewport.cancelDrag();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }

  }

  function updateCommandContext():Void {
    if (perspectiveViewport != null) {
      var pointer = perspectiveViewport.cancelOffsetOnSelectionChange();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }
    var extension = projectUiExtension;
    if (extension != null) {
      try {
        extension.select(scene.selectedId);
        var requested = extension.requestedSelection();
        if (requested != null && scene.selectedId != requested) {
          scene.select(requested);
          return;
        }

      } catch (error:Exception) log("Project UI extension: " + '$error');
    }
    var context = scene.context();
    if (semanticRecordPath != null) {
      context.onPropertyEdit = edit -> {
        recordSemantic("property.edit", edit);
      };
    }
    ui.setCommandContext(context);
  }

  /** Prepare project-owned UI before tracked panel builds; opening it can publish scene colours. */
  function updateProjectUiExtension():Void {
    var reference = session.projectReference;
    if (projectUiReference == reference) return;
    projectUiExtension?.dispose();
    projectUiExtension = null;
    projectUiError = null;
    projectUiReference = reference;
    if (reference == null) return;
    try {
      projectUiExtension = ProjectUiExtension.open(reference, projectInitialAction);
      projectInitialAction = null;
      syncProjectUi();
    } catch (error:Exception) {
      projectUiError = '$error';
      log("Project UI extension: " + projectUiError);
    }
  }

  function projectUiPanel():Null<View> {
    if (session.projectReference == null) return null;
    if (projectUiError != null) return new Text("Project UI extension: " + projectUiError);
    return projectUiExtension?.panel(projectUiAction,
      label -> sectionHeading(label));
  }

  function projectUiAction(id:String):Void {
    var extension = projectUiExtension;
    if (extension == null) return;
    try {
      extension.action(id);
      var selected = extension.requestedSelection();
      if (selected != null && scene.selectedId != selected) scene.select(selected);
      syncProjectUi();

    } catch (error:Exception) {
      log("Project UI extension: " + '$error');

    }
  }

  function syncProjectUi():Void {
    if (projectUiExtension == null) return;
    for (colour in projectUiExtension.colours()) {
      if (scene.object(colour.id) != null) scene.setColour(colour.id, colour.r, colour.g, colour.b);
    }
  }

  function attachSceneRecorder():Void {
    if (semanticRecordPath != null) scene.onSemanticAction = (action, data) -> recordSemantic(action, data);
  }

  function recordSemantic(action:String, data:Any):Void {
    if (semanticRecordPath == null) return;
    lastSemanticAction = {action: action, data: data};
    try {
      var line = Json.print(CanonicalJson.toJsonValue({
        kind: "action",
        at: std.time.Clock.unixTime(),
        action: action,
        data: data
      }));
      if (std.fs.Files.appendText(semanticRecordPath, line + "\n") is Err(error)) {
        println('Materia recording failed: ${error.describe()}');
      }
    } catch (error:Exception) println('Materia recording failed: $error');
  }

  /**
   * Chooses the viewport's samples per pixel. `remember` keeps the choice for the next launch;
   * a launch option passes false so it does not overwrite the saved preference.
   */
  public function setAntialiasing(samples:Int, remember:Bool = true):Void {
    if (samples < 1) throw "Anti-aliasing needs at least one sample per pixel";
    antialiasing = samples;
    if (remember) preferences.setAntialiasing(samples);
    perspectiveViewport?.setSampleCount(samples);
    invalidateView();
  }

  /** Switches dock layout and toolbar emphasis; the document, selection, and history are untouched. */
  public function switchMode(next:EditorMode):Void EditorSessionManager.switchMode(this, next);

  /** Play enters Simulate and remembers where to return; Stop and Design restore it. */
  public function enterSimulationMode():Void EditorSessionManager.enterSimulationMode(this);

  public function leaveSimulationMode():Void EditorSessionManager.leaveSimulationMode(this);

  // Only the Design layout is written, so a session ending in another mode reopens in Design.
  function persistedWorkspace():DockWorkspaceSnapshot return (mode == EditorMode.Design
    || !modeSnapshots.exists(EditorMode.Design.id)) ? layoutSnapshot() : modeSnapshots.get(EditorMode.Design.id);

  /**
   * Panels that belong to the session rather than to a layout. They are opened by an explicit action
   * (launch, or the Show Start page command) and are left out of every saved layout, so switching modes
   * or restarting can never bring them back on their own.
   */
  static final TRANSIENT_PANELS:Array<String> = ["start", "sketch"];

  /** The current layout without the transient panels, for the per-mode memory and the workspace file. */
  function layoutSnapshot():DockWorkspaceSnapshot {
    var snapshot = workspace.snapshot();
    var root = snapshot.root;
    var active = snapshot.activePanelId;
    for (id in TRANSIENT_PANELS) {
      root = root.remove(id);
      // The tab that was in front goes with the panel; the model is what should be showing instead.
      if (active == id) active = root.contains("perspective") ? "perspective" : null;
    }
    return new DockWorkspaceSnapshot(root, active);
  }

  function saveWorkspace():Void {
    try {
      var error = workspaceSaves.saveNow(persistedWorkspace());
      if (error != null) log("Workspace save failed: " + error);
    } catch (error:Exception) log("Workspace save failed: " + '$error');
  }

  function queueWorkspaceSave():Void {
    try workspaceSaves.schedule(persistedWorkspace());
    catch (error:Exception) log("Workspace save failed: " + '$error');
  }

  public function log(message:String):Void {
    if (logLines == null) return;
    logLines.push(message);
    var before = consoleDocument.codepointCount;
    consoleDocument.replace(before, before, "> " + message + "\n");
    logLengths.push(consoleDocument.codepointCount - before);
    while (logLines.length > MAX_LOG_LINES) {
      logLines.shift();
      var dropped = logLengths.shift();
      if (dropped != null) consoleDocument.replace(0, dropped, "");
    }
  }

  /** Logs a failed edit or command, and shows it in the status bar: the Console may be closed. */
  public function reportFailure(message:String):Void {
    log(message);
    lastFailure = message;
    lastFailureSelection = scene.treeSelectionKey();
    invalidateView();
  }

  public function clearFailure():Void lastFailure = null;

  /** Opens the Console at a project load failure, which later messages may have pushed out of view. */
  function showLoadFailureInConsole(message:String):Void {
    if (logLines.length == 0 || logLines[logLines.length - 1] != message) log(message);
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }

  function showFailureInConsole():Void {
    lastFailure = null;
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }

  @:allow(app.editor.machine.SensorPanel) @:allow(app.editor.InspectorPanel) @:allow(app.editor
    .cad.SheetWorkflowPanel) @:allow(app.workbench.CadWorkbench) static function fillStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }

  /** `REFERENCE_EDITOR_WORKSPACE`, else the user's configuration directory; settings and recent files are kept beside it. */
  static function defaultWorkspacePath():String {
    #if wasm
    // The page keeps the workspace with the editor's other files (app.project.BrowserFiles); it has no environment or home.
    return "build/reference-editor-workspace.json";
    #else
    var configured = std.process.Environment.variable("REFERENCE_EDITOR_WORKSPACE");
    if (configured != null && configured != "") return configured;
    var directory = std.process.Environment.configurationDirectory();
    if (directory == null) throw "No home directory to keep the editor's workspace in; set REFERENCE_EDITOR_WORKSPACE";
    return directory.join("Materia/workspace.json").toString();
    #end
  }
}

private class FileDockWorkspacePersistence implements DockWorkspacePersistence {
  final path:String;

  public function new(path:String) this.path = path;

  public function load(key:String):Null<String> {
    return std.fs.Files.metadata(path).isOk() ? FileAccess.readText(path) : null;
  }

  public function save(key:String, value:String):Void {
    var slash = path.findLast("/");
    var backslash = path.findLast("\\");
    var separator = slash == null ? backslash : backslash == null ? slash : slash.isBefore(backslash)
      ? backslash : slash;
    var directory = separator == null ? "" : path.slice(path.startIndex(), separator);
    if (directory != ""
      && !std.fs.Files.metadata(directory).isOk()) {
      FileAccess.createDirectory(directory);
    }
    var temporary = path + ".tmp";
    FileAccess.writeText(temporary, value);
    if (std.fs.Files.rename(temporary, path) is Err(error)) {
      throw new Exception('Could not replace $path: ${error.describe()}');
    }
  }
}

/** One recently selected object's inspector state (`ReferenceEditorApp.recentInspectors`). */
private class RecentInspector {
  public final key:String;
  public final state:PropertyInspectorController;

  public function new(key:String, state:PropertyInspectorController) {
    this.key = key;
    this.state = state;
  }
}
