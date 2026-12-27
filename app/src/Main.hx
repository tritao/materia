package app;

import app.core.hxon.HxonCodeFont;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneFileDialogs;
import app.core.ui.AppPreferences;
import app.core.ui.EditorAppearance;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.ui.EditorToolbarLayout;
import app.core.ui.EditorToolbarLayout.EditorToolbarDensity;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.core.workbench.WorkbenchRegistry;
import app.editor.InspectorPanel;
import app.editor.InspectorPanel.RecentInspector;
import app.editor.ProjectUiExtension;
import app.editor.chrome.DocumentTabBar.DocumentTab;
import app.editor.chrome.EditorChrome;
import app.editor.chrome.EditorChromeState;
import app.editor.chrome.EditorToolbar;
import app.editor.chrome.ExampleCatalog;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.project.DesignProject;
import app.project.DesignProject.DesignSelection;
import app.project.DesignProject.ProjectStart;
import app.project.ExampleLoadController;
import app.project.ProjectDocumentSession;
import app.project.ProjectLoadJob.ExampleLoadJob;
import app.project.ProjectManifestSnapshot;
import app.project.ProjectVariantController;
import app.project.SceneDocumentController;
import app.project.TabDeck;
import app.project.TabSessionController;
import app.project.WorkspaceSaveWorker;
import app.simulation.ApplicationPresentationSnapshot;
import app.simulation.ApplicationSimulation;
import app.simulation.ProjectKinematicPreview;
import app.simulation.SimulationBuildJob;
import app.simulation.SimulationHostState;
import app.simulation.SimulationSessionController;
import app.simulation.SimulationStopJob;
import app.ui.EditorConsoleLog;
import app.ui.EditorLauncher;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.ui.EditorSceneTree;
import app.ui.EditorSessionManager;
import app.ui.EditorSessionManager.FileDockWorkspacePersistence;
import app.ui.PresentationViewportController;
import app.workbench.DocumentDomain.DocumentDomainHandler;
import app.workbench.DocumentDomain.WorkbenchDomains;
import app.workbench.SimulationWorkbench;
import app.workbench.WorkbenchCapabilities.SimulationWorkbenchHost;
import cadkit.CadKitError;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Rect;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.docking.DockWorkspaceSnapshot;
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
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.text.Text;
import humankit.sim.CharacterPreview;
import machinekit.ui.ExtrusionBrowser;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import machinekit.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import machinekit.ui.FidelityPanel.GeometryPreviewTransport;
import machinekit.ui.MachineControlPanel.MachineControlHost;
import machinekit.ui.MissionController;
import machinekit.ui.SensorConfiguration;
import machinekit.ui.SensorPanel.ScriptOwnershipSurface;
import machinekit.ui.SensorPanel.SensorPanelHost;
import machinekit.ui.SensorPanel.SensorPresentationSnapshot;
import machinekit.ui.SimulationControlSurface;
import machinekit.ui.SimulationControlSurface.JointEditHandle;
import machinekit.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.project.JsonText;
import projectkit.scene.HxonFileWatcher;
import projectkit.scene.ProjectLoadControl;
import robotkit.world.RobotWorld;
import simkit.blueprint.ui.ProjectVariantModel;
import std.Observable;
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
    if (liveSession != null) throw Exception("Materia development session is already active");
    final values = JsonText.parse(arguments, "the live arguments").asList();
    if (values == null) throw Exception("Live arguments must be a JSON array");
    final parsed:Array<String> = [];
    for (value in values) {
      final text = value.asText();
      if (text == null) throw Exception("Live arguments must be strings");
      parsed.push(text);
    }
    liveSession = open(parsed);
  }

  public static function tick():Int {
    final current = liveSession;
    if (current == null) return 0;
    if (current.tick()) return 1;
    return 0;
  }

  public static function saveState():String {
    final editor = liveEditor;
    return editor == null ? "" : editor.liveState();
  }

  public static function restoreState(value:String):Void {
    final editor = liveEditor;
    if (editor != null && value != "") editor.restoreLiveState(value);
  }

  public static function close():Int {
    final current = liveSession;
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
  var closed = false;

  public function new(final step:() -> Bool, final stop:() -> Void) {}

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
class ReferenceEditorApp implements UiApplication implements UiDiagnosticsProvider implements ExtrusionPanelHost implements SimulationWorkbenchHost implements MachineControlHost implements SensorPanelHost implements Observable implements std.Disposable {
  public static inline final WORKSPACE_KEY:String = "reference-editor";
  /** The scope of the Escape that leaves a plan tool, apart from the global one so that both can have the key. */
  internal static inline final PLAN_SCOPE = "plan";
  /** The saved worker documents: the rack-to-table demo, and the gallery of every case the worker is built for. */
  public static inline final WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  public static inline final WORKER_GALLERY = "app/examples/worker-gallery.materia";

  public function lookAtSketch():Bool return perspectiveViewport?.lookAtSketch() ?? false;
  public function toggleSketchSlice():Void perspectiveViewport?.toggleSlice();
  public function isSketchSliced():Bool return perspectiveViewport?.isSliced() == true;
  public var machineSession:MachineDocumentSurface {
    get return session;
  }
  public var machineSimulation:SimulationControlSurface {
    get return simulation;
  }
  public function isSimulationStopping():Bool return simState.isStopping();
  public function cancelPointer(pointerId:Int, x:Float, y:Float):Void ui.pointerCancel(pointerId, x, y);
  public function beginAssemblyJointEdit(jointId:String):JointEditHandle return session.beginAssemblyJointEdit(jointId);
  public function isSectionActive():Bool {
    final viewport = perspectiveViewport;
    return viewport != null && viewport.sectionActive();
  }
  public function inspectSection(sceneObjectId:String):Void {
    final viewport = perspectiveViewport;
    if (viewport != null) PresentationViewportController.inspectSection(viewport, sceneObjectId);
  }
  public function flipSection():Void {
    final viewport = perspectiveViewport;
    if (viewport != null) PresentationViewportController.flipSection(viewport);
  }
  public function closeSection(fitAll:Bool = false):Void {
    final viewport = perspectiveViewport;
    if (viewport != null) PresentationViewportController.closeSection(viewport, fitAll);
  }
  public function scriptOwnership():Null<ScriptOwnershipSurface> return session.scriptOwnership;
  public function isSimulationPending():Bool return simulation.pending(sensors, scene);
  public function sensorPresentation():Null<SensorPresentationSnapshot> return currentFramePresentation();
  public function simulatedCameraProblems():Array<String> {
    final cameras = simulation.simulatedCameras();
    return cameras == null ? [] : cameras.problems();
  }
  public function simulatedCameraStatus(id:String):String {
    final cameras = simulation.simulatedCameras();
    return cameras == null ? "Not simulated" : cameras.status(id);
  }
  public function reloadScript():Void {
    try {
      final result = session.reloadScript();
      simulation.setBackend(result.backend);
      simulation.setTimestep(result.timestep);
      documentChanged();
      log("Script reloaded; Apply/Rebuild restarts simulation");
    } catch (error:Exception) log("Script reload rejected; active simulation unchanged: " + '$error');
  }
  public function themeTokens():haxeon.ui.theme.ThemeTokens return appearance.theme.tokens;
  public function isDocumentBlocked():Bool return documents.blocked();
  public function copyToClipboard(text:String):Void ui.clipboard.writeText(text);
  public function lastFailureMessage():Null<String> return console.lastFailure;
  public function viewportWidthPx():Float return viewportWidth;
  public function isSimulationTransitioning():Bool return simState.isTransitioning();
  public function previewBlockFor(level:nativekit.sim.SimulationFidelity):Null<String>
    return simulation.previewBlock(level, session);
  public function activeFidelityLabel():String return simulation.fidelityLabel();
  @:borrowed public function kinematicPreviewCursor():Null<machinekit.process.KinematicPreview>
    return simState.kinematicPreview?.cursor;
  public function kinematicPreviewStockTime():Float return simState.kinematicPreview?.stockTime ?? 0.0;
  public var extrusionScene:ExtrusionSceneSurface {
    get return session.scene;
  }
  public function isKinematicPreviewOpen():Bool return simState.kinematicPreview != null;
  public function extrusionDocumentLock():Null<String> {
    if (scene.part != null) return "This document is a single part. Extrusions can be added to scene documents.";
    if (session.scriptOwnership != null)
      return "A script generates this scene, so parts cannot be added by hand. Extrusions can be added to scene documents.";
    return activeDomain()?.genericObjectEditLockReason(session);
  }
  public function extrusionPendingReason():Null<String> {
    if (!documents.blocked()) return null;
    final busy = documents.busy;
    return busy != null && busy() ? "Wait for the project to finish loading." : "Answer the open dialog first.";
  }
  public function requestNewSceneTab():Void TabSessionController.requestNewInTab(this);
  public function isEmptyUntitledTab():Bool return TabSessionController.isEmptyUntitledTab(this);
  public function hasOpenDocumentPath(path:String):Bool return tabs.hasOpenPath(path);
  public function extrusionRecipeDocument():Null<cadkit.parametric.Document> return session.recipeDocument;
  public function extrusionFrameSettings():Null<machinekit.extrusion.ExtrusionFrameBuilder>
    return session.extrusionFrameSettings();
  public function extrusionFrameProblems(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Array<String>
    return session.extrusionFrameProblems(proposed);
  public function resizeExtrusionFrame(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Bool
    return session.resizeExtrusionFrame(proposed);
  public function openGeneratedFrameArtifact(bytes:std.bytes.Bytes, path:String):Void
    TabSessionController.openGeneratedFrameArtifact(this, bytes, path);
  public function hasViewport():Bool return perspectiveViewport != null;
  public function beginExtrusionPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void):Void
    perspectiveViewport?.beginExtrusionPick(onPick, onCancel);
  public function cancelExtrusionPick():Void perspectiveViewport?.cancelExtrusionPick();
  public function openExternalUrl(url:String):Bool
    return nativekit.ffi.NativeKit.nk_shell_open_url(url) == nativekit.ffi.NativeKitTypes.Result.Ok;

  /** When the status selection text was last clicked to copy it, `std.time.Clock.unixTime()`. */
  internal var statusCopiedAt:Float = -100.0;
  public final ui:UiContext;
  public final extensions = ExtensionMap();
  internal var appearance:EditorAppearance;
  public final commands:CommandRegistry;
  public final workspace:DockWorkspaceModel;
  internal var workspacePanelContents:Array<DockPanelContent> = [];
  public final workspacePath:String;
  internal final thumbnails:app.editor.chrome.DocumentThumbnails;
  public final world:RobotWorld;
  public final simulation:ApplicationSimulation;
  internal final simState = SimulationHostState();
  public var simulationBuild:Null<SimulationBuildJob> {
    get return simState.simulationBuild;
  }
  public var simulationStop:Null<SimulationStopJob> {
    get return simState.simulationStop;
  }
  public var kinematicPreview:Null<ProjectKinematicPreview> {
    get return simState.kinematicPreview;
  }
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return simState.previewTransport;
  }
  public var collisionSummary:Null<String> {
    get return simState.collisionSummary;
  }
  /** The level Preview runs: the user's choice while the open project supports it, else the first level it supports. */
  public var previewFidelity:nativekit.sim.SimulationFidelity {
    get return simState.resolvePreviewFidelity(simulation, session);
    set(level) {
      simState.chosenPreviewFidelity = level;
      return level;
    }
  }
  internal final storage:FileDockWorkspacePersistence;
  internal final workspaceSaves:WorkspaceSaveWorker;

  /** Whether the transport may act: nothing is being built or stopped, and the open document can be simulated. */
  public function isSimulationActive():Bool return simulation.isActive();

  public function canSimulate():Bool return activeDomain()?.supportsSimulation() != false && !documents.blocked()
    && !simState.simulationBusy();

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void simState.closeGeometryPreview(log, reason);

  public function openGeometryPreview():Void {
    if (simulation.isActive()) throw "Stop the current simulation before opening geometry preview";
    SimulationWorkbench.existingMachineControlPanel(this)?.commitGesture();
    simState.openGeometryPreview(session, scene, simulation.timestep, log);
    enterSimulationMode();
  }

  internal function currentFramePresentation():Null<ApplicationPresentationSnapshot>
    return simState.currentFramePresentation(simulation.isActive());

  public private(set) var session:ProjectDocumentSession;
  final recipeRegistry:Null<machinekit.component.ComponentRegistry>;

  /** Every tab, including a staged or restored one, uses this editor host's recipes. */
  internal function createSession():ProjectDocumentSession return ProjectDocumentSession(false, recipeRegistry);

  internal final tabs = TabDeck();
  internal var openTabs:Array<DocumentTab> {
    get return tabs.openTabs;
  }
  internal var activeTabIndex:Int {
    get return tabs.activeTabIndex;
  }

  internal function makeTab(tabSession:ProjectDocumentSession):DocumentTab
    return TabSessionController.makeTab(this, tabSession);

  internal function installTab(tab:DocumentTab):Void {
    session = tab.session;
    documents = tab.documents;
    projectVariants = tab.projectVariants;
    missionController = tab.missionController;
  }

  /** The path the active document has in the recent files: its design project's when it is part of one. */
  internal function recentPath():Null<String> return session.designProject?.path ?? session.path;

  internal function openPathInNewTab(path:String):Void TabSessionController.openPathInNewTab(this, path);

  internal function createProject(destination:std.fs.Path, start:ProjectStart):Void
    TabSessionController.createProject(this, destination, start);

  internal final projectLinkEditor = app.editor.ProjectLinkEditor();

  internal function editProject(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      change:projectkit.authoring.ProjectEdit):Void TabSessionController.editProject(this, project, link, change);

  internal function openProjectLink(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      ?root:DesignSelection):Void TabSessionController.openProjectLink(this, project, link, root);

  internal function switchTab(index:Int):Void TabSessionController.switchTab(this, index);

  internal function openNewTab():Void TabSessionController.openNewTab(this);

  internal function closeTab(index:Int):Void TabSessionController.closeTab(this, index);

  internal function activeDomain():Null<DocumentDomainHandler>
    return WorkbenchDomains.active(session.workbenches(), session);

  internal function syncDomainLayout():Void EditorSessionManager.syncDomainLayout(this);

  public function showDrawingPanel(id:String):Void {
    final domain = activeDomain();
    if (domain == null) return;
    if (mode != EditorMode.Design) switchMode(EditorMode.Design);
    if (domain.showPanel(workspace, session, id)) invalidateView();
  }

  public private(set) var documents:SceneDocumentController;
  public var documentSession:DocumentSessionSurface {
    get return session;
  }
  public var sceneSurface:SceneSurface {
    get return session.scene;
  }
  @:borrowed public var scene:EditorScene {
    get return session.scene;
  }
  public final files:Null<SceneFileDialogs>;
  internal var sceneGeneration:Int = 0;
  internal var treeModel:EditorSceneTree;
  public private(set) var missionController:MissionController;
  public private(set) var projectVariants:ProjectVariantController;
  public final designVariantModel:ProjectVariantModel;
  internal final inspectionCamera = app.editor.viewport.InspectionCameraPanel();
  internal final sceneCard = app.editor.viewport.SceneControlsCard();
  internal var inspectionCameraRequested = false;
  internal final console = EditorConsoleLog();
  internal var logLines:Array<String> {
    get return console.logLines;
  }
  internal var gridVisible:Bool = true;
  internal var cosmeticThreadsVisible:Bool = true;
  internal var simulationOverlaysVisible:Bool = true;
  internal var collisionsVisible:Bool = true;
  internal var collisionNearMillimetres:Float = 10.0;
  internal var gridSnapEnabled:Bool = false;
  internal var gridSpacing:Float = 0.25;
  /** The viewport's lighting preset number, from the saved setting. */
  internal var lightingPreset:Int = 0;
  internal final chrome = EditorChromeState();
  internal var viewportWidth:Float = Main.DEFAULT_WINDOW_WIDTH;
  internal var viewportHeight:Float = Main.DEFAULT_WINDOW_HEIGHT;
  internal var toolbarDensity:EditorToolbarDensity = Full;
  public private(set) var mode:EditorMode = EditorMode.Design;
  internal function setMode(next:EditorMode):Void mode = next;
  public private(set) var preferences:AppPreferences;
  /** The open Editor Settings dialog's state, or null while it is closed. */
  public private(set) var settingsPanel:Null<SettingsPanelController> = null;
  public private(set) var shortcutsPanel:Null<ShortcutsPanelController> = null;
  /** "general" or "shortcuts": the Editor Settings tab shown. */
  public private(set) var settingsTab:String = "general";
  internal function setSettingsPanels(settings:Null<SettingsPanelController>,
      shortcuts:Null<ShortcutsPanelController>):Void {
    settingsPanel = settings;
    shortcutsPanel = shortcuts;
  }
  internal function setSettingsTab(tab:String):Void settingsTab = tab;
  /** The user's shortcut choices, applied to `commands` and saved with the settings. */
  public private(set) var shortcutBindings:ShortcutBindings;
  internal function setShortcutBindings(bindings:ShortcutBindings):Void shortcutBindings = bindings;
  /** Samples per pixel the 3D viewport asks for; one is off. Kept when the viewport is replaced. */
  public private(set) var antialiasing:Int = AppPreferences.DEFAULT_ANTIALIASING;
  // Start page example that is queued to open; it runs a few frames later so "Opening..." is visible first.
  internal var startLoading:Null<ExampleEntry> = null;
  internal var projectOpenStartedAt:Float = 0.0;
  internal var projectFrameControl:Null<ProjectLoadControl> = null;
  internal var startLoadDelay:Int = 0;
  // Whether the queued document gets a tab of its own; the project the editor is launched with uses the first one.
  internal var startInOwnTab:Bool = false;
  // The manifest the user reviewed for the queued project, checked again just before its code runs.
  internal var startManifest:Null<ProjectManifestSnapshot> = null;
  // The worker-thread build behind startLoading, when the example is a project.
  internal var startJob:Null<ExampleLoadJob> = null;
  internal var startFailure:Null<String> = null;
  internal var startLoadingPhase:String = "Starting";
  internal var startLoadingElapsedSeconds:Int = 0;
  internal var startLoadingCancelling:Bool = false;
  internal final startExamples = app.editor.chrome.ExampleBrowser();
  internal var lastRecordedPath:Null<String> = null;
  // Each mode keeps the layout it was left in; the mode set itself is never persisted.
  internal final modeSnapshots:Map<String, DockWorkspaceSnapshot> = Map();
  // Mode to return to when the simulation stops after Play switched into Simulate.
  internal var modeBeforePlay:Null<EditorMode> = null;
  public final catalogBrowser = app.core.ui.CatalogBrowser();
  public var extrusionBrowser:ExtrusionBrowser {
    get return ExtrusionBrowser.of(this);
  }
  internal var componentLab:Null<ComponentLab> = null;
  internal var characterPreview:Null<CharacterPreview> = null;
  public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport> = null;
  internal function setPerspectiveViewport(viewport:Null<EditorPerspectiveViewport>):Void
    perspectiveViewport = viewport;
  internal final hostContext:Null<UiHostContext>;
  @:unobservable internal final hxonWatcher:HxonFileWatcher;
  /**
   * The editor's root, one description submitted every frame: a component over the editor's observed state, so a frame in
   * which nothing it read changed reuses the submitted tree, and otherwise only what read a change runs again.
   */
  @:unobservable final root:TrackedScope;
  @:unobservable internal var sceneInspector:Null<PropertyInspector> = null;
  @:unobservable internal var inspectorSelectionRevision:Int = -1;
  /** The selected object's rows, made again when the selection changes (`scenePropertiesKey`). */
  @:unobservable internal var sceneProperties:Null<Array<haxeon.ui.properties.PropertyDescriptor>> = null;
  @:unobservable internal var scenePropertiesKey:String = "";
  /**
   * The inspector state of the most recently selected objects, newest first, by `scenePropertiesKey`: an object selected
   * again shows its drafts, errors, open sections and scroll position as they were left.
   */
  @:unobservable internal var recentInspectors:Array<RecentInspector> = [];

  internal function inspectorState(key:String):PropertyInspectorController return InspectorPanel.inspectorState(this,
    key);
  internal var projectUiExtension:Null<ProjectUiExtension> = null;
  internal var projectUiReference:Null<String> = null;
  internal var projectUiError:Null<String> = null;
  public var projectInitialAction:Null<String> = null;
  internal var sketchScopeActive:Bool = false;
  internal var planScopeActive:Bool = false;
  /** The workbenches whose commands are in `commands`, and the ids of those. */
  internal var commandWorkbenches:Null<WorkbenchRegistry>;
  internal var workbenchCommandIds:Array<String> = [];
  var refinementFrameSubmitted:Bool = false;
  internal final semanticRecordPath:Null<String>;
  var lastRecordedSelection:String = "";
  internal var lastSemanticAction:Null<{action:String, data:Any}> = null;
  public var sensors:SensorConfiguration {
    get return session.sensors;
  }

  public function new(?fonts:FontCollection,
      ?workspaceFile:String,
      ?theme:Theme,
      ?options:{
        ?world:RobotWorld,
        ?hostContext:UiHostContext,
        ?setupScript:String,
        ?projectPath:String,
        ?recordPath:String,
        ?demo:Bool,
        ?files:SceneFileDialogs,
        ?projectVariant:String,
        ?recipeRegistry:machinekit.component.ComponentRegistry
      }) {
    final world = options?.world;
    final hostContext = options?.hostContext;
    final setupScript = options?.setupScript;
    final projectPath = options?.projectPath;
    final recordPath = options?.recordPath;
    final demo = options?.demo ?? false;
    final files = options?.files;
    final projectVariant = options?.projectVariant;
    final recipeRegistry = options?.recipeRegistry;
    this.recipeRegistry = recipeRegistry;
    this.hostContext = hostContext;
    var renderRoot:() -> View = () -> Text("");
    root = TrackedScope("editor", () -> renderRoot());
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    machinekit.pendant.device.PendantDisplayDriver.register();
    machinekit.pendant.device.PendantLedDriver.register();
    #end
    hxonWatcher = HxonFileWatcher(() -> {
      final events = hostContext?.events;
      if (events != null) events.post(() -> {});
    });
    semanticRecordPath = recordPath;
    workspacePath = workspaceFile == null || workspaceFile == ""
      ? EditorSessionManager.defaultWorkspacePath() : workspaceFile;
    preferences = AppPreferences.besideWorkspace(workspacePath);
    thumbnails = app.editor.chrome.DocumentThumbnails(workspacePath);
    sceneCard.attach(preferences.store);
    appearance = EditorAppearance(theme ?? EditorSessionManager.savedThemeFor(preferences));
    if (fonts != null) HxonCodeFont.load(fonts);
    ui = UiContext(null, fonts, appearance.theme);
    ui.setStyleSheet(EditorStyles.styles());
    commands = ui.commands;
    this.world = world ?? RobotWorld();
    simulation = ApplicationSimulation(this.world, ApplicationSimulation.MUJOCO);
    simulation.backgroundPacing = hostContext != null;
    session = ProjectDocumentSession(demo, recipeRegistry);
    storage = FileDockWorkspacePersistence(workspacePath);
    workspaceSaves = WorkspaceSaveWorker(storage, WORKSPACE_KEY);
    antialiasing = preferences.antialiasing;
    session.beforeReplace = simulation.clear;
    if (setupScript != null) {
      final scripted = session.openScript(setupScript);
      simulation.setBackend(scripted.backend);
      simulation.setTimestep(scripted.timestep);
    }
    // A window must paint its first frame before a project builds, so a hosted editor opens the launch
    // project on a worker thread once it is up. Without a window there is nothing to keep responsive.
    final initial = EditorSessionManager.openInitialProject(session, projectPath, projectVariant, hostContext != null);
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
    var onGetActiveSession:() -> ProjectDocumentSession = () -> session;
    var onStopForDesignVariant:() -> Void = () -> {};
    var onRebuildForDesignVariant:() -> Result<Void, String> = () -> Ok();
    var onRunDesignVariantJob:() -> Bool = () -> false;
    var onDesignVariantStateChanged:() -> Void = () -> {};
    documents = SceneDocumentController(session, (save, path, complete) -> {
      final chooser = files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, () -> onDocumentChanged(), () -> onCommitDrag(), () -> onCancelDrag());
    #if !wasm
    if (files != null) documents.confirmUnsaved = files.confirmUnsaved;
    #end
    projectVariants = ProjectVariantController(session,
      simulation, documents.requestRun, () -> onInvalidateView(), () -> onVariantApplied(), () -> onVariantBlocked(),
      () -> hostContext?.events);
    designVariantModel = ProjectVariantModel(() -> onGetActiveSession(), {
      isBlocked: () -> onVariantBlocked(),
      isSimulationActive: () -> simulation.isActive(),
      isSimulationRunning: () -> simulation.isRunning(),
      stopSimulation: () -> onStopForDesignVariant(),
      rebuildSimulation: () -> onRebuildForDesignVariant(),
      runPlayMode: () -> onRunDesignVariantJob(),
      onStateChanged: () -> onDesignVariantStateChanged()
    });
    missionController = MissionController(session, simulation, () -> onInvalidateView(),
      id -> onMissionSelect(id));
    treeModel = EditorSceneTree(session.scene, session.projectAssemblyDefinition,
      WorkbenchDomains.active(session.workbenches(), session)?.hierarchyProvider(session));
    workspace = EditorSessionManager.createWorkspaceModel();
    shortcutBindings = ShortcutBindings(commands, preferences.store);

    // Every non-nullable field is now initialized; bind live callbacks and finish setup.
    renderRoot = view;
    session.beforeReplace = () -> SimulationSessionController.clear(this);
    onDocumentChanged = documentChanged;
    onCommitDrag = commitActiveDrag;
    onCancelDrag = cancelActiveDrag;
    onInvalidateView = invalidateView;
    onVariantApplied = () -> {
      documentChanged();
      commands.execute("scene.fit-all");
    };
    onVariantBlocked = () -> documents.blocked() || simState.kinematicPreview != null;
    onGetActiveSession = () -> session;
    onStopForDesignVariant = () -> {
      SimulationSessionController.clear(this);
      leaveSimulationMode();
    };
    onRebuildForDesignVariant = () -> {
      if (simulation.rebuild(sensors, scene, session)) return Ok();
      return Err(simulation.error ?? "Simulation rebuild failed");
    };
    onRunDesignVariantJob = () -> commands.execute(simulation.isRunning() ? "sim.stop" : "sim.play");
    onDesignVariantStateChanged = () -> {
      documentChanged();
      invalidateView();
    };
    onMissionSelect = id -> {
      scene.selectTreeKey(session.assemblySceneId(id));
      invalidateView();
    };
    EditorSessionManager.initializeHost(this, {
      deferredProject: initial.deferredProject,
      projectPath: projectPath,
      projectVariant: projectVariant,
      designFailure: initial.designFailure,
      demo: demo
    });
  }

  /**
   * The per-frame update step, run before a build: samples live simulation state into the panels and the inspection
   * camera and advances viewport animation. Builds only read what it leaves.
   */
  public function updatePresentation(deltaSeconds:Float):Void
    PresentationViewportController.updatePresentation(this, deltaSeconds);

  /** Build the shared view tree for one host frame, after `updatePresentation`. */
  public function view():View return EditorChrome.buildShellView(this);

  /** Whether a menu, dialog or the palette is open over the workspace. Escape is theirs then. */
  internal function overlayOpen():Bool
    return documents.blocked() || settingsPanel != null || chrome.renameId != null || chrome.hasOpenPopover();

  /**
   * Whether Escape has a domain popover to close or a tool to leave when the canvas does not have the focus, as after
   * a click on a button that then disappears. A focused text field keeps the key, and so does a drag in the 3D view.
   */
  internal function canLeavePlanTool():Bool {
    if (overlayOpen() || perspectiveViewport?.dragging() == true) return false;
    if (ui.focus.focusedNode()?.semantics?.role == AccessibilityRole.TextField) return false;
    return activeDomain()?.canHandleEscape(session) == true;
  }

  /** What Escape does for the active domain: closes its open popover, or leaves the active tool. */
  internal function leavePlanTool():Void {
    if (activeDomain()?.handleEscape(session) == true) invalidateView();
  }

  /** Convenience entry point for a NativeKit host's layout phase. */
  public function submit(frame:LayoutFrame):RenderNode {
    EditorSessionManager.syncScopes(this);
    perspectiveViewport?.advanceCamera();
    updatePresentation(frame.deltaSeconds);
    final selectionKey = scene.treeSelectionKey();
    activeDomain()?.onSelectionChanged(session, selectionKey);
    if (selectionKey != lastRecordedSelection) {
      lastRecordedSelection = selectionKey;
      EditorSessionManager.recordSemantic(this, "selection", {id: selectionKey});
    }
    console.clearFailureIfSelectionChanged(selectionKey);
    final saveError = workspaceSaves.takeError();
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
    EditorSessionManager.pollExternalHxonChanges(this);
    activeDomain()?.tick(session, perspectiveViewport, invalidateView);
    SimulationSessionController.pollStop(this);
    SimulationSessionController.pollBuild(this);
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
    ExampleLoadController.poll(this);
    SimulationSessionController.pollRuntime(this);
    if (!refinementFrameSubmitted) return;
    refinementFrameSubmitted = false;
    final before = scene.visualRevision;
    final needsFrame = scene.advanceCadMeshRefinement();
    if ((needsFrame || scene.visualRevision != before) && hostContext != null) hostContext.requestFrame();
  }

  /** True from launch until the project named on the command line has opened, failed, or been cancelled. */
  public function openingProject():Bool return startLoading != null || simState.simulationBuild != null
    || simState.prepareAfterSimulationStop != null;

  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public function prepareSimulation(?after:() -> Void):Void SimulationSessionController.prepare(this, after);

  public function cancelSimulationBuild():Void SimulationSessionController.cancelBuild(this);

  public function stopSimulation():Void SimulationSessionController.stop(this);

  /**
   * Queues a project without changing workspace tabs. Shared editor chrome owns loading feedback;
   * the worker keeps the window responsive and tick() installs the result.
   */
  public function openProjectInBackground(path:String, ?variantId:String):Void
    ExampleLoadController.queueDocument(this, ExampleCatalog.launchEntry(path, variantId), false);

  /** Queues a file the user opened. Its tab comes with the finished project, so Cancel leaves the tabs as they are. */
  internal function openAcceptedInBackground(path:String, manifest:Null<ProjectManifestSnapshot>):Void
    ExampleLoadController.queueDocument(this, ExampleCatalog.launchEntry(path), true, manifest);

  /** CPU render completion; this measures frame submission, not monitor scan-out. */
  public function projectFrameRendered():Void ExampleLoadController.projectFrameRendered(this);

  /** Opens the Start page beside the 3D view. */
  public function showStartPage():Void ExampleLoadController.showStartPage(this);

  /** Queues the bundled example `id`, as its Start page card does; false when there is no such example. */
  public function openExampleById(id:String):Bool return ExampleLoadController.openExampleById(this, id);

  internal function projectLoadingFailure():Null<String> return startFailure ?? projectVariants.snapshot().error;

  /** Lists files that came with the one being opened, so that each is one click away on the Start page. */
  internal function rememberAlso(paths:Array<String>):Void {
    if (paths.length == 0) return;
    for (i in 0...paths.length) preferences.addRecent(paths[paths.length - 1 - i]);
    log("Also loaded, see Recent files on the Start page: " + paths.join(", "));
  }

  internal function requestOpenPath(path:String):Void {
    startFailure = null;
    openPathInNewTab(path);
  }

  public function invalidateView():Void hostContext?.requestFrame();

  public function context():UiContext return ui;

  public function syncHxonWatcher():Void {
    if (hostContext != null) _ = hxonWatcher.watch(session.watchedHxonDirectories());
  }

  public function dispose():Void {
    hxonWatcher.dispose();
    settingsPanel?.dispose();
    ExampleLoadController.abandonStartJob(this);
    simState.dispose(log);
    tabs.cancelAllVariants();
    projectUiExtension?.dispose();
    final saveError = workspaceSaves.close();
    if (saveError != null) log("Workspace save failed: " + saveError);
    simulation.dispose();
    world.close();
    files?.dispose();
    perspectiveViewport?.dispose();
    session.workbenches().disposeWorkbenches(this);
    extensions.dispose();
    characterPreview?.dispose();
    tabs.disposeAllSessions();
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
    {
      clipName: clipName,
      propPath: propPath,
      display: display,
      route: route,
      reachTarget: reachTarget,
      reachClip: reachClip
    });

  /** Opens a saved worker example (the rack-to-table demo unless told otherwise) and steps or starts its simulation. */
  public function enableWorkerDemo(advanceTicks:Int = 0,
      realtime:Bool = false, document:String = WORKER_RACK_TO_TABLE):Void
    EditorLauncher.enableWorkerDemo(this, advanceTicks, realtime, document);

  public function hasCharacterPreview():Bool return characterPreview != null;

  public function enableComponentLab(?storyId:String):Void {
    componentLab = ComponentLab(storyId);
    invalidateView();
  }

  /** Machine-readable application state paired with diagnostic frame captures. */
  public function diagnosticState():JsonValue return EditorLauncher.diagnosticState(this);

  public function resetWorkspace():Void EditorSessionManager.resetWorkspace(this);

  internal function fileBar(context:BuildContext, compact:Bool):View return EditorChrome.fileBar(this, context,
    compact);

  public function shortcutHint(commandId:String):String return EditorChrome.shortcutHint(this, commandId);

  internal function simulationStateLabel():String return EditorChrome.simulationStateLabel(this);

  internal function statusBar(context:BuildContext):View return EditorChrome.statusBar(this, context);

  internal function statusSelectionLabel():String return EditorChrome.statusSelectionLabel(this);

  internal function statusRuntimeLabel():String return EditorChrome.statusRuntimeLabel(this);

  internal function stopForVariants():Void _ = commands.execute("sim.stop");

  function updateReadOnlyRobots():Void {
    final simulatedIds = simulation.simulatedRobotIds();
    sensors.setReadOnlyRobots([for (id in world.robotIds()) if (!simulatedIds.contains(id)) id]);
  }

  internal function sceneAction(commandId:String, label:String, icon:Null<IconName>,
      ?classes:Array<StyleClass>):CommandButton {
    final action = CommandButton(commandId, commands, variant: commandId == "scene.apply-sketch"
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: label, leadingIcon: icon, classes:);
    return action;
  }

  internal function startRename(id:String):Void EditorSessionManager.startRename(this, id);

  internal function finishRename():Void EditorSessionManager.finishRename(this);

  public function openSettings():Void EditorSessionManager.openSettings(this);

  public function showSettingsTab(tab:String):Void EditorSessionManager.showSettingsTab(this, tab);

  public function closeSettings():Void EditorSessionManager.closeSettings(this);

  internal function viewportWithControls(context:BuildContext, content:View, availableWidth:Float):View
    return EditorToolbar.viewportWithControls(this, context, content, availableWidth);

  internal function gridSpacingLabel():String {
    final tenths = Math.round(gridSpacing * 10.0);
    return '${(tenths / 10).toInt()}' + "." + '${tenths % 10}';
  }

  internal function menuTriggerBounds(event:UiEvent):Rect {
    final root = ui.root;
    final node = root == null || event.currentTarget == null ? null : root.find(event.currentTarget);
    final resolved = node?.resolved;
    return resolved == null ? Rect(event.x, event.y, 0.0, 0.0) : resolved.clippedViewportBounds();
  }

  internal function editingCollisions():Array<SceneCollisionPair>
    return PresentationViewportController.editingCollisions(this);

  /** Defer launch requests until Simulate; opening a scene never adds a Design camera. */
  public function requestInspectionCamera():Void {
    inspectionCameraRequested = true;
    if (mode == EditorMode.Simulate) openInspectionCamera();
  }
  public function openInspectionCamera():Void EditorSessionManager.openInspectionCamera(this);

  internal function perspectivePanel(context:BuildContext, availableWidth:Float):View {
    return perspectiveViewport
      == null ? Text("Perspective rendering requires the desktop GPU host.") : viewportWithControls(context,
      perspectiveViewport.view(),
      availableWidth);
  }

  /**
   * Runs an edit that may fail on its CAD document: a rejected parameter, a feature that does not recompute, or
   * a kernel error (in the browser, also a kit with no web build), or one the scene refuses. The failure is reported
   * and the edit dropped.
   */
  public function runSceneEdit(label:String,
      action:() -> Bool):Void {
    // Cleared first, so that a refusal reported during the action stays in the status bar.
    console.clearFailure();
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

  public function documentChanged():Void EditorSessionManager.documentChanged(this);

  public function refreshScriptMaterialization(message:String):Void {
    try {
      final result = session.refreshScriptOverrides();
      simulation.setBackend(result.backend);
      simulation.setTimestep(result.timestep);
      documentChanged();
      log(message + "; Apply/Rebuild restarts simulation");
    } catch (error:Exception) reportFailure("Script override rejected: " + '$error');
  }

  public function canEditObjects():Bool return activeDomain()?.allowsGenericObjectEdits(session) != false
    && scene.part == null && session.scriptOwnership
    == null && !documents.blocked()
    && !simulation.isActive() && simState.kinematicPreview == null
    && (perspectiveViewport == null || !perspectiveViewport.dragging());

  internal function commitActiveDrag():Void EditorSessionManager.commitActiveDrag(this);

  /** Follows the current document's scene: its selection, and the objects created in it. */
  internal function observeScene():Void {
    scene.onSelectionChanged = updateCommandContext;
    scene.onSketchRefused = reason -> reportFailure("Could not apply sketch: " + reason);
    scene.model.onCreated = id -> PresentationViewportController.revealCreated(this, id);
  }

  /** Abandons the pointer gesture in progress. An open sketch stays open: only Cancel sketch or Discard drops it. */
  internal function cancelActiveDrag():Void EditorSessionManager.cancelActiveDrag(this);

  internal function updateCommandContext():Void EditorSessionManager.updateCommandContext(this);

  internal function attachSceneRecorder():Void {
    if (semanticRecordPath != null)
      scene.onSemanticAction = (action, data) -> EditorSessionManager.recordSemantic(this, action, data);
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

  public function log(message:String):Void console?.log(message);

  /** Logs a failed edit or command, and shows it in the status bar: the Console may be closed. */
  public function reportFailure(message:String):Void {
    console.reportFailure(message, scene.treeSelectionKey());
    invalidateView();
  }

  public function clearFailure():Void console.clearFailure();

  /** Opens the Console at a project load failure, which later messages may have pushed out of view. */
  internal function showLoadFailureInConsole(message:String):Void {
    console.ensureLogged(message);
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }

  internal function showFailureInConsole():Void {
    console.clearFailure();
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }
}
