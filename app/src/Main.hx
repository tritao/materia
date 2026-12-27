package app;

import app.core.ui.SceneCollisionPair;
import app.project.DesignProject.DesignSelection;
import app.project.DesignProject.ProjectStart;
import app.core.project.DocumentSessionSurface;
import app.core.ui.AppPreferences;
import app.core.ui.AppSettings;
import app.simulation.ApplicationPresentationSnapshot;
import app.simulation.ApplicationSimulation;
import app.core.hxon.HxonCodeFont;
import app.project.DesignProject;
import app.core.ui.EditorAppearance;
import app.ui.EditorLauncher;
import app.core.ui.EditorMode;
import app.ui.EditorPerspectiveViewport;
import app.ui.EditorScene;
import app.ui.EditorSceneTree;
import app.ui.EditorSessionManager;
import app.ui.EditorSessionManager.FileDockWorkspacePersistence;
import app.core.ui.EditorStyles;
import app.core.ui.EditorToolbarLayout;
import app.project.ExampleLoadController;
import app.project.TabSessionController;
import app.simulation.SimulationSessionController;
import app.core.ui.EditorWorkspaceLayout;
import app.ui.PresentationViewportController;
import app.core.ui.SceneSurface;
import projectkit.scene.HxonFileWatcher;
import machinekit.ui.MachineControlModel;
import machinekit.ui.MachineControlPanel;
import machinekit.ui.MachineControlPanel.MachineControlHost;
import machinekit.ui.MissionController;
import processkit.moonraker.PrinterLink;
import machinekit.ui.PrinterMirror;
import app.project.ProjectDocumentSession;
import app.simulation.ProjectKinematicPreview;
import projectkit.scene.ProjectLoadControl;
import app.project.ProjectManifestSnapshot;
import app.project.ProjectSourceLoader;
import app.project.ProjectVariantController;
import app.project.SceneCollision;
import app.project.SceneDocumentController;
import app.core.project.SceneFileDialogs;
import machinekit.ui.SensorConfiguration;
import machinekit.ui.SensorPanel.ScriptOwnershipSurface;
import machinekit.ui.SensorPanel.SensorPanelHost;
import machinekit.ui.SensorPanel.SensorPresentationSnapshot;
import machinekit.ui.SimulationControlSurface;
import machinekit.ui.SimulationControlSurface.JointEditHandle;
import machinekit.ui.SimulationControlSurface.MachineDocumentSurface;
import app.simulation.SimulationBuildJob;
import app.simulation.SimulationStopJob;
import app.core.ui.ViewportAnnotations;
import machinekit.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import app.project.WorkspaceSaveWorker;
import app.core.ui.EditorToolbarLayout.EditorToolbarDensity;
import app.project.ProjectLoadJob.ExampleLoadJob;
import humankit.sim.CharacterPreview;
import app.editor.chrome.EditorChrome;
import app.editor.chrome.EditorMenus;
import app.editor.chrome.EditorToolbar;
import app.editor.chrome.ExampleCatalog;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import machinekit.ui.FidelityPanel;
import machinekit.ui.FidelityPanel.FidelityPreviewHost;
import machinekit.ui.FidelityPanel.GeometryPreviewTransport;
import app.editor.InspectorPanel;
import app.editor.InspectorPanel.RecentInspector;
import app.editor.ProjectUiExtension;
import app.core.ui.ReadScope;
import app.editor.blueprint.ProjectVariantModel;
import app.core.workbench.Workbench.WorkbenchHost;
import app.workbench.DocumentDomain.DocumentDomainHandler;
import app.workbench.DocumentDomain.WorkbenchDomains;
import app.workbench.WorkbenchCapabilities.EditorWorkbenchHost;
import app.workbench.WorkbenchCapabilities.ExtrusionWorkbenchHost;
import app.workbench.WorkbenchCapabilities.PrinterWorkbenchHost;
import app.workbench.WorkbenchCapabilities.SimulationWorkbenchHost;
import app.core.workbench.WorkbenchRegistry;
import cadkit.CadKitError;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import cadkit.ui.SketchCommands;
import cadkit.ui.SketchCommands.SketchViewportHost;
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
import machinekit.ui.ExtrusionBrowser;
import machinekit.ui.ExtrusionLibraryPanel.ExtrusionPanelHost;
import machinekit.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.project.AtomicWrite;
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
@:allow(app.CoreProjectSourceTests)
@:allow(app.project.ExampleLoadController)
@:allow(app.project.TabSessionController)
@:allow(app.simulation.SimulationSessionController)
@:allow(app.ui.EditorLauncher)
@:allow(app.ui.EditorSessionManager)
@:allow(app.ui.PresentationViewportController)
@:allow(app.MachineTendingProjectTests)
@:allow(app.MachiningProjectTests)
@:allow(app.editor.cad.CadInspectorSections)
@:allow(app.editor.chrome.EditorChrome)
@:allow(app.editor.commands.EditorDocumentCommands)
@:allow(app.editor.chrome.EditorMenus)
@:allow(app.editor.chrome.EditorToolbar)
@:allow(app.editor.chrome.ExampleCatalog)
@:allow(app.editor.HierarchyPanel)
@:allow(app.editor.viewport.InspectionCameraPanel)
@:allow(app.editor.InspectorPanel)
@:allow(app.editor.ProjectUiExtension)
@:allow(app.editor.ObservableInspectorHeading)
@:allow(app.recipe.RecipeDocumentDomain)
@:allow(app.workbench.BimWorkbench)
@:allow(app.workbench.BlueprintDocumentDomain)
@:allow(app.editor.commands.SceneObjectCommands)
@:allow(app.editor.commands.SceneViewCommands)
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
class ReferenceEditorApp implements UiApplication implements UiDiagnosticsProvider implements EditorWorkbenchHost implements ExtrusionWorkbenchHost implements ExtrusionPanelHost implements PrinterWorkbenchHost implements SimulationWorkbenchHost implements FidelityPreviewHost implements SketchViewportHost implements MachineControlHost implements SensorPanelHost implements Observable implements std.Disposable {
  public function lookAtSketch():Bool return perspectiveViewport?.lookAtSketch() ?? false;
  public function toggleSketchSlice():Void perspectiveViewport?.toggleSlice();
  public function isSketchSliced():Bool return perspectiveViewport?.isSliced() == true;
  public var machineSession:MachineDocumentSurface {
    get return session;
  }
  public var machineSimulation:SimulationControlSurface {
    get return simulation;
  }
  public function isSimulationStopping():Bool return simulationStop != null;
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
  public function lastFailureMessage():Null<String> return lastFailure;
  public function viewportWidthPx():Float return viewportWidth;
  public function isSimulationTransitioning():Bool return simulationBuild != null || simulationStop != null;
  public function previewBlockFor(level:nativekit.sim.SimulationFidelity):Null<String>
    return simulation.previewBlock(level, session);
  public function activeFidelityLabel():String return simulation.fidelityLabel();
  public function kinematicPreviewCursor():Null<machinekit.process.KinematicPreview> return kinematicPreview?.cursor;
  public function kinematicPreviewStockTime():Float return kinematicPreview?.stockTime ?? 0.0;
  public var extrusionScene:ExtrusionSceneSurface {
    get return session.scene;
  }
  public function isKinematicPreviewOpen():Bool return kinematicPreview != null;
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
  public function hasOpenDocumentPath(path:String):Bool {
    for (tab in openTabs) {
      if (tab.session.path == path || tab.session.projectReference == path) return true;
    }
    return false;
  }
  public function extrusionRecipeDocument():Null<cadkit.parametric.Document> return session.recipeDocument;
  public function extrusionFrameSettings():Null<machinekit.extrusion.ExtrusionFrameBuilder>
    return session.extrusionFrameSettings();
  public function extrusionFrameProblems(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Array<String>
    return session.extrusionFrameProblems(proposed);
  public function resizeExtrusionFrame(proposed:machinekit.extrusion.ExtrusionFrameBuilder):Bool
    return session.resizeExtrusionFrame(proposed);
  public function openGeneratedFrameArtifact(bytes:std.bytes.Bytes, path:String):Void {
    final generated = app.project.ProjectArtifactLoader().load(bytes);
    AtomicWrite.bytes(path, bytes);
    if (TabSessionController.isEmptyUntitledTab(this)) {
      session.openGeneratedProject(generated, path);
      documentChanged();
    } else {
      TabSessionController.installInNewTab(this, target -> target.openGeneratedProject(generated, path));
    }
    TabSessionController.showDocument(this);
  }
  public function hasViewport():Bool return perspectiveViewport != null;
  public function beginExtrusionPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void):Void
    perspectiveViewport?.beginExtrusionPick(onPick, onCancel);
  public function cancelExtrusionPick():Void perspectiveViewport?.cancelExtrusionPick();
  public function openExternalUrl(url:String):Bool
    return nativekit.ffi.NativeKit.nk_shell_open_url(url) == nativekit.ffi.NativeKitTypes.Result.Ok;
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
      final chosen = chosenPreviewFidelity;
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
    final preview = kinematicPreview;
    return preview != null && preview.cursor.playing;
  }

  /** Whether the transport may act: nothing is being built or stopped, and the open document can be simulated. */
  public function isSimulationActive():Bool return simulation.isActive();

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
    final old = kinematicPreview;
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
    final candidate = ProjectKinematicPreview(session, scene, simulation.timestep);
    closeGeometryPreview();
    kinematicPreview = candidate;
    previewTransport = GeometryPreviewTransport(candidate.cursor, log);
    enterSimulationMode();
  }

  public private(set) var session:ProjectDocumentSession;
  final recipeRegistry:Null<machinekit.component.ComponentRegistry>;

  /** Every tab, including a staged or restored one, uses this editor host's recipes. */
  function createSession():ProjectDocumentSession return ProjectDocumentSession(false, recipeRegistry);

  final openTabs:Array<app.editor.chrome.DocumentTabBar.DocumentTab> = [];
  var activeTabIndex:Int = 0;
  var tabRevision:Int = 0;
  @:unobservable var nextTabId:Int = 2;

  function makeTab(tabSession:ProjectDocumentSession):app.editor.chrome.DocumentTabBar.DocumentTab
    return TabSessionController.makeTab(this, tabSession);

  /** The path the active document has in the recent files: its design project's when it is part of one. */
  function recentPath():Null<String> return session.designProject?.path ?? session.path;

  function openPathInNewTab(path:String):Void TabSessionController.openPathInNewTab(this, path);

  function createProject(destination:std.fs.Path, start:ProjectStart):Void
    TabSessionController.createProject(this, destination, start);

  final projectLinkEditor = app.editor.ProjectLinkEditor();

  function editProject(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      change:projectkit.authoring.ProjectEdit):Void TabSessionController.editProject(this, project, link, change);

  function openProjectLink(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      ?root:DesignSelection):Void TabSessionController.openProjectLink(this, project, link, root);

  /** The tab, by ID, that waits for the user to give up the simulation of the active one. */
  var pendingTab:Null<String> = null;

  function switchTab(index:Int):Void TabSessionController.switchTab(this, index);

  function openNewTab():Void TabSessionController.openNewTab(this);

  function closeTab(index:Int):Void TabSessionController.closeTab(this, index);

  @:allow(app.workbench.BimWorkbench) function activeDomain():Null<DocumentDomainHandler>
    return WorkbenchDomains.active(session.workbenches(), session);

  function syncDomainLayout():Void {
    for (domain in WorkbenchDomains.all(session.workbenches())) {
      domain.syncLayout(workspace, session, mode == EditorMode.Design, false,
        perspectiveViewport != null);
    }
    if (session.designProject == null) workspace.close("design-documents");
    else workspace.open("design-documents", "hierarchy");
    if (session.availableVariants.length == 0) workspace.close("project-variants");
    else workspace.open("project-variants", "inspector");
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
  var sceneGeneration:Int = 0;
  @:allow(tests.BlueprintEditorTests) @:allow(tests.LinkedPartSuppressionTests) @:allow(tests.PatternEditorTests) @:allow(InspectorResizeTests) @:allow(SceneTreeHoverTests) @:allow(app.editor.HierarchyPanel) @:allow(app.editor
    .commands.SceneObjectCommands) var treeModel:EditorSceneTree;
  internal final missionPanel = machinekit.ui.MissionPanel();
  public private(set) var missionController:MissionController;
  public private(set) var projectVariants:ProjectVariantController;
  public final designVariantModel:ProjectVariantModel;
  @:allow(tests.CncRetention) internal final cncPanel = machinekit.ui.CncPanel();
  public final drawingSession = cadkit.ui.MechanicalDrawingSession();
  @:allow(tests.MachineControlRetention) @:allow(app.editor
    .commands.EditorDocumentCommands) @:allow(app.workbench.SimulationWorkbench) final machineControlPanel =
    MachineControlPanel();
  @:allow(tests.HeadlessEditorProfile) internal final inspectionCamera = app.editor.viewport.InspectionCameraPanel();
  final sceneCard = app.editor.viewport.SceneControlsCard();
  var inspectionCameraRequested = false;
  static inline final MAX_LOG_LINES:Int = 1000;
  static inline final PRINTER_MIRRORING = "Mirror is on: the model follows the real printer.";
  final logLines:Array<String> = [];
  // The console view edits nothing: it is a read-only text area over this document, so its text is
  // selectable and copyable. logLengths holds each entry's code-point length for trimming old lines.
  final consoleDocument:TextDocument = TextDocument("");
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
  @:allow(app.editor.viewport.InspectionCameraPanel) @:allow(app.editor
    .commands.SceneViewCommands) var lightingPreset:Int = 0;
  var paletteVisible:Bool = false;
  var toolbarMenuVisible:Bool = false;
  var viewportWidth:Float =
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
  final startExamples = app.editor.chrome.ExampleBrowser();
  var lastRecordedPath:Null<String> = null;
  // Each mode keeps the layout it was left in; the mode set itself is never persisted.
  final modeSnapshots:Map<String, DockWorkspaceSnapshot> = Map();
  // Mode to return to when the simulation stops after Play switched into Simulate.
  var modeBeforePlay:Null<EditorMode> = null;
  var contextMenuVisible:Bool = false;
  @:allow(SceneAddMenuDiagnostics) @:allow(app.editor.HierarchyPanel) var hierarchyAddVisible:Bool = false;
  @:allow(app.editor.HierarchyPanel) var hierarchySearch:String = "";
  public final catalogBrowser = app.core.ui.CatalogBrowser();
  public final extrusionBrowser = ExtrusionBrowser();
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
  @:allow(app.editor.viewport.InspectionCameraPanel) final hostContext:Null<UiHostContext>;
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

  function inspectorState(key:String):PropertyInspectorController return InspectorPanel.inspectorState(this, key);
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
    .viewport.InspectionCameraPanel) internal function currentFramePresentation():Null<ApplicationPresentationSnapshot>
    return simulation.isActive() || kinematicPreview != null ? activeFramePresentation : idleFramePresentation;
  @:unobservable var syncedPerspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:unobservable var syncedPerspectiveFrame:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable var syncedPerspectiveActive:Bool = false;
  @:unobservable var annotationPreviewKey:String = "";
  @:unobservable var annotationPreview:Array<ViewportRobotAnnotation> = [];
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
    cncPanel.attachReport(app.workbench.CncWorkbench.hobbingReport());
    machineControlPanel.attachExtension(app.workbench.CncWorkbench.hobberCupControls());
    var renderRoot:() -> View = () -> Text("");
    root = TrackedScope("editor", () -> renderRoot());
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    machinekit.pendant.device.PendantDisplayDriver.register();
    machinekit.pendant.device.PendantLedDriver.register();
    #end
    printerLink = PrinterLink(hostContext?.events);
    hxonWatcher = HxonFileWatcher(() -> {
      final events = hostContext?.events;
      if (events != null) events.post(() -> {});
    });
    semanticRecordPath = recordPath;
    workspacePath = workspaceFile == null || workspaceFile == "" ? defaultWorkspacePath() : workspaceFile;
    preferences = AppPreferences.besideWorkspace(workspacePath);
    thumbnails = app.editor.chrome.DocumentThumbnails(workspacePath);
    sceneCard.attach(preferences.store);
    appearance = EditorAppearance(theme ?? savedThemeFor(preferences));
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
    var deferredProject:Null<String> = null;
    var designFailure:Null<Exception> = null;
    var opened = false;
    if (projectPath != null) {
      try opened = if (projectVariant != null && projectPath.endsWith(".project.hxon"))
        session.openDesignVariant(projectPath, projectVariant)
      else session.tryOpenDesign(projectPath)
      catch (failure:Exception) designFailure = failure;
    }
    if (projectPath != null && !opened && designFailure == null) {
      if (hostContext != null) {
        deferredProject = projectPath;
      }
      else {
        final generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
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
    workspace = createWorkspaceModel();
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
    onVariantBlocked = () -> documents.blocked() || kinematicPreview != null;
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
      final dark = preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark";
      if (dark != appearance.dark) applyTheme(dark ? Theme.dark() : Theme.light());
    });
    preferences.store.onChanged("editors/3d", _ -> readViewSettings());
    preferences.store.onChanged("", _ -> {
      if (settingsPanel != null) invalidateView();
    });
    documents.busy = () -> startLoading != null
      || projectVariants.isLoading() || simulationBusy();
    session.onPartSaved = saved -> TabSessionController.refreshDependentAssemblies(this, saved);
    documents.openDesignProject = selection -> TabSessionController.openProjectRoot(this, selection);
    documents.openInBackground = openAcceptedInBackground;
    documents.opened = () -> TabSessionController.showDocument(this);
    documents.saved = () -> TabSessionController.captureThumbnail(this);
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
          ExampleLoadController.abandonStartJob(this);
          startLoading = null;
        }
        // The process may not exit while a program is still being planned on a worker thread (see ProgramPlanner).
        function finishClose():Void TabSessionController.confirmCloseTabs(this, 0, () -> {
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
      final viewport = EditorPerspectiveViewport("scene-perspective", scene, gpuHost);
      perspectiveViewport = viewport;
      viewport.selectionTree = treeModel;
      viewport.setSampleCount(antialiasing);
      viewport.setLightingPreset(lightingPreset);
      PresentationViewportController.configure(this);
    }
    for (line in if (scene.part != null) [
      "Part ready",
      "Double-click a dimension, type a value and press Enter to apply it. Escape cancels."
    ] else if (demo) [
      "Demo scene ready",
      "Select a box; edit position or visibility",
      "Middle-drag to orbit; Shift+middle to pan; right-drag + WASD to fly; scroll to zoom"
    ] else [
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
    workspace.listen(() -> {
      session.workbenches().notifyWorkspaceChanged(workspace, this);
    });
    DockWorkspaceStorage.restoreOrDefault(workspace, storage, WORKSPACE_KEY);
    if (mode != EditorMode.Simulate) workspace.close("inspection-camera");
    // Layouts saved before transient panels existed can still contain them; they open only on request.
    for (id in EditorSessionManager.TRANSIENT_PANELS) {
      if (workspace.isOpen(id)) workspace.close(id);
    }
    syncDomainLayout();
    final initialViewport = perspectiveViewport;
    if (designFailure != null) documents.fail(designFailure);
    else if (deferredProject != null) openProjectInBackground(deferredProject, projectVariant);
    else if (projectPath != null && initialViewport != null) {
      workspace.activate("perspective");
      scene.select("scene");
      initialViewport.frameSelected();
      activeDomain()?.onDocumentLoaded(session, workspace, initialViewport);
    }
    workspace.listen(queueWorkspaceSave);
    printerLink.onStatus = status -> SimulationSessionController.followPrinter(this, status);
    printerLink.onEvent = (text, failed) -> SimulationSessionController.printerReported(this, text, failed);
    cncPanel.printerControls = machinekit.ui.CncPanel.PrinterControls(printerLink, commands);
    EditorSessionManager.installCommands(this);
    shortcutBindings = ShortcutBindings(commands, preferences.store);
  }

  /**
   * The per-frame update step, run before a build: samples live simulation state into the panels and the inspection
   * camera and advances viewport animation. Builds only read what it leaves.
   */
  public function updatePresentation(deltaSeconds:Float):Void
    PresentationViewportController.updatePresentation(this, deltaSeconds);

  /** Build the shared view tree for one host frame, after `updatePresentation`. */
  public function view():View {
    if (componentLab != null) return componentLab.view(ui);
    final workspaceView = DockWorkspace(workspace, workspacePanelContents,
      availableHeight: Math.max(0.0, viewportHeight - EditorChrome.TOOLBAR_HEIGHT - EditorChrome.STATUS_HEIGHT));
    final layers:Array<StackChild> = [StackChild("workspace",
      workspaceView,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    final documentDialog = EditorMenus.makeDocumentDialog(this);
    if (documentDialog != null) {
      layers.push(StackChild("document-dialog",
        documentDialog,
        0.0,
        0.0,
        100,
        LayoutAxis.grow(),
        LayoutAxis.grow()));
    }
    final shellStyle = fillStyle();
    shellStyle.background = appearance.canvas;
    final shell = AppShell(
      Stack(layers),
      // No hand-written key: the toolbar and its command buttons track the fields they read.
      ReadScope("editor-top-bar", context -> EditorChrome.topBar(this, context)),
      null,
      null,
      shellStyle,
      null,
      ReadScope("editor-status-bar", context -> statusBar(context))
    );
    final windowLayers:Array<StackChild> = [StackChild("shell",
      shell,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    if (documentDialog == null) {
      for (layer in EditorMenus.layers(this)) windowLayers.push(layer);
    }
    return Stack(windowLayers);
  }

  /** The sketch command scope (its tool letters, Escape, undo) is active exactly while a sketch is being edited. */
  var sketchScopeActive:Bool = false;
  /** Which sections of the sketch panel are folded away (by name), and a revision for reactive rebuilds. */
  internal var sketchFolded:Map<String, Bool> = Map();
  internal var sketchPanelRevision:Int = 0;

  function syncSketchScope():Void {
    final sketching = scene.hasActiveSketchEdit();
    if (sketching == sketchScopeActive) return;
    sketchScopeActive = sketching;
    if (sketching) {
      commands.pushScope(SketchCommands.SCOPE);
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
      commands.popScope(SketchCommands.SCOPE);
      if (workspace.isOpen("sketch")) workspace.close("sketch");
      perspectiveViewport?.leaveSketchView();
    }
  }

  /** The scope of the Escape that leaves a plan tool, apart from the global one so that both can have the key. */
  @:allow(app.workbench.BimWorkbench) static inline final PLAN_SCOPE = "plan";
  var planScopeActive:Bool = false;

  /** The plan's command scope is active whenever the active domain owns Escape handling. */
  function syncPlanScope():Void {
    final open = activeDomain()?.designModeOnly(session) == true;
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
   * Whether Escape has a domain popover to close or a tool to leave when the canvas does not have the focus, as after
   * a click on a button that then disappears. A focused text field keeps the key, and so does a drag in the 3D view.
   */
  @:allow(app.workbench.BimWorkbench) function canLeavePlanTool():Bool {
    if (overlayOpen() || perspectiveViewport?.dragging() == true) return false;
    if (ui.focus.focusedNode()?.semantics?.role == AccessibilityRole.TextField) return false;
    return activeDomain()?.canHandleEscape(session) == true;
  }

  /** What Escape does for the active domain: closes its open popover, or leaves the active tool. */
  @:allow(app.workbench.BimWorkbench) function leavePlanTool():Void {
    if (activeDomain()?.handleEscape(session) == true) invalidateView();
  }

  /** Convenience entry point for a NativeKit host's layout phase. */
  public function submit(frame:LayoutFrame):RenderNode {
    syncSketchScope();
    syncPlanScope();
    perspectiveViewport?.advanceCamera();
    updatePresentation(frame.deltaSeconds);
    final selectionKey = scene.treeSelectionKey();
    activeDomain()?.onSelectionChanged(session, selectionKey);
    if (selectionKey != lastRecordedSelection) {
      lastRecordedSelection = selectionKey;
      recordSemantic("selection", {id: selectionKey});
    }
    if (lastFailure != null && selectionKey != lastFailureSelection) lastFailure = null;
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
    pollExternalHxonChanges();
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
  public function openingProject():Bool return startLoading != null || simulationBuild != null
    || prepareAfterSimulationStop != null;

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
  function openAcceptedInBackground(path:String, manifest:Null<ProjectManifestSnapshot>):Void
    ExampleLoadController.queueDocument(this, ExampleCatalog.launchEntry(path), true, manifest);

  /** CPU render completion; this measures frame submission, not monitor scan-out. */
  public function projectFrameRendered():Void ExampleLoadController.projectFrameRendered(this);

  /** Opens the Start page beside the 3D view. */
  public function showStartPage():Void ExampleLoadController.showStartPage(this);

  /** Queues the bundled example `id`, as its Start page card does; false when there is no such example. */
  public function openExampleById(id:String):Bool return ExampleLoadController.openExampleById(this, id);

  function projectLoadingFailure():Null<String> return startFailure ?? projectVariants.snapshot().error;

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
    ExampleLoadController.abandonStartJob(this);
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
    final saveError = workspaceSaves.close();
    if (saveError != null) log("Workspace save failed: " + saveError);
    simulation.dispose();
    world.close();
    files?.dispose();
    perspectiveViewport?.dispose();
    session.workbenches().disposeWorkbenches(this);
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
    {
      clipName: clipName,
      propPath: propPath,
      display: display,
      route: route,
      reachTarget: reachTarget,
      reachClip: reachClip
    });

  /** The saved worker documents: the rack-to-table demo, and the gallery of every case the worker is built for. */
  public static inline final WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  public static inline final WORKER_GALLERY = "app/examples/worker-gallery.materia";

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

  function fileBar(context:BuildContext, compact:Bool):View return EditorChrome.fileBar(this, context, compact);

  public function shortcutHint(commandId:String):String return EditorChrome.shortcutHint(this, commandId);

  function simulationStateLabel():String return EditorChrome.simulationStateLabel(this);

  function statusBar(context:BuildContext):View return EditorChrome.statusBar(this, context);

  function statusSelectionLabel():String return EditorChrome.statusSelectionLabel(this);

  function statusRuntimeLabel():String return EditorChrome.statusRuntimeLabel(this);

  static function createWorkspaceModel():DockWorkspaceModel return EditorSessionManager.createWorkspaceModel();

  function buildWorkspacePanelContents():Array<DockPanelContent>
    return EditorSessionManager.buildWorkspacePanelContents(this);

  function stopForVariants():Void _ = commands.execute("sim.stop");

  function updateReadOnlyRobots():Void {
    final simulatedIds = simulation.simulatedRobotIds();
    sensors.setReadOnlyRobots([for (id in world.robotIds()) if (!simulatedIds.contains(id)) id]);
  }

  function sceneAction(commandId:String, label:String, icon:Null<IconName>, ?classes:Array<StyleClass>):CommandButton {
    final action = CommandButton(commandId, commands, variant: commandId == "scene.apply-sketch"
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: label, leadingIcon: icon, classes:);
    return action;
  }

  function startRename(id:String):Void EditorSessionManager.startRename(this, id);

  function finishRename():Void EditorSessionManager.finishRename(this);

  static function savedThemeFor(preferences:AppPreferences):Theme return EditorSessionManager.savedThemeFor(preferences);

  function savedTheme():Theme return savedThemeFor(preferences);

  function applyTheme(theme:Theme):Void EditorSessionManager.applyTheme(this, theme);

  function readViewSettings():Void EditorSessionManager.readViewSettings(this);

  public function openSettings():Void EditorSessionManager.openSettings(this);

  public function showSettingsTab(tab:String):Void EditorSessionManager.showSettingsTab(this, tab);

  public function closeSettings():Void EditorSessionManager.closeSettings(this);

  static function textLines(lines:Array<String>):View return Column([for (index in 0...lines.length)
    Keyed("line:" + index, Text(lines[index]))]);

  @:allow(app.editor.ProjectUiExtension) static function actionRowStyle():LayoutStyle {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap,
      rowGap = 4.0
    };
    return style;
  }

  static function actionColumnStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return style;
  }

  function viewportWithControls(context:BuildContext, content:View, availableWidth:Float):View
    return EditorToolbar.viewportWithControls(this, context, content, availableWidth);

  function gridSpacingLabel():String {
    final tenths = Math.round(gridSpacing * 10.0);
    return '${(tenths / 10).toInt()}' + "." + '${tenths % 10}';
  }

  function menuTriggerBounds(event:UiEvent):Rect {
    final root = ui.root;
    final node = root == null || event.currentTarget == null ? null : root.find(event.currentTarget);
    final resolved = node?.resolved;
    return resolved == null ? Rect(event.x, event.y, 0.0, 0.0) : resolved.clippedViewportBounds();
  }

  function editingCollisions():Array<SceneCollisionPair> return PresentationViewportController.editingCollisions(this);

  /** Defer launch requests until Simulate; opening a scene never adds a Design camera. */
  public function requestInspectionCamera():Void {
    inspectionCameraRequested = true;
    if (mode == EditorMode.Simulate) openInspectionCamera();
  }
  public function openInspectionCamera():Void EditorSessionManager.openInspectionCamera(this);

  function perspectivePanel(context:BuildContext, availableWidth:Float):View {
    return perspectiveViewport
      == null ? Text("Perspective rendering requires the desktop GPU host.") : viewportWithControls(context,
      perspectiveViewport.view(),
      availableWidth);
  }

  @:allow(app.editor.ObservableInspectorHeading) @:allow(app.editor.InspectorPanel)
  @:allow(app.editor.ProjectUiExtension) @:allow(app.recipe.RecipeDocumentDomain) @:allow(app.workbench.CadWorkbench) @:allow(app.workbench.SimulationWorkbench) function sectionHeading(label:String,
      ?style:LayoutStyle):Text {
    return Text(label, style, appearance.theme.tokens.textSecondary,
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

  public function startPrinterMirror():Void SimulationSessionController.startPrinterMirror(this);

  public function stopPrinterMirror(?why:String):String return SimulationSessionController.stopPrinterMirror(this, why);

  /** The workbenches whose commands are in `commands`, and the ids of those. */
  var commandWorkbenches:Null<WorkbenchRegistry>;
  var workbenchCommandIds:Array<String> = [];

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
    && !simulation.isActive() && kinematicPreview == null
    && (perspectiveViewport == null || !perspectiveViewport.dragging());

  function commitActiveDrag():Void {
    var changed = machineControlPanel.dragging();
    machineControlPanel.commitGesture();
    final viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      final pointer = viewport.commitDrag();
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

  function revealCreated(id:String):Void PresentationViewportController.revealCreated(this, id);

  /** Abandons the pointer gesture in progress. An open sketch stays open: only Cancel sketch or Discard drops it. */
  function cancelActiveDrag():Void {
    var viewport = perspectiveViewport;
    if (viewport != null && extrusionBrowser.picking) viewport.cancelExtrusionPick();
    machineControlPanel.cancelGesture();
    viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      final pointer = viewport.cancelDrag();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }

  }

  function updateCommandContext():Void {
    if (perspectiveViewport != null) {
      final pointer = perspectiveViewport.cancelOffsetOnSelectionChange();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }
    final extension = projectUiExtension;
    if (extension != null) {
      try {
        extension.select(scene.selectedId);
        final requested = extension.requestedSelection();
        if (requested != null && scene.selectedId != requested) {
          scene.select(requested);
          return;
        }

      } catch (error:Exception) log("Project UI extension: " + '$error');
    }
    final context = scene.context();
    if (semanticRecordPath != null) {
      context.onPropertyEdit = edit -> {
        recordSemantic("property.edit", edit);
      };
    }
    ui.setCommandContext(context);
  }

  function updateProjectUiExtension():Void ProjectUiExtension.updateHost(this);

  function projectUiPanel():Null<View> return ProjectUiExtension.panelFor(this);

  function projectUiAction(id:String):Void ProjectUiExtension.runAction(this, id);

  function syncProjectUi():Void ProjectUiExtension.syncColours(this);

  function attachSceneRecorder():Void {
    if (semanticRecordPath != null) scene.onSemanticAction = (action, data) -> recordSemantic(action, data);
  }

  function recordSemantic(action:String, data:Any):Void {
    if (semanticRecordPath == null) return;
    lastSemanticAction = {action: action, data: data};
    try {
      final line = Json.print(CanonicalJson.toJsonValue({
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

  function persistedWorkspace():DockWorkspaceSnapshot return EditorSessionManager.persistedWorkspace(this);

  function layoutSnapshot():DockWorkspaceSnapshot return EditorSessionManager.layoutSnapshot(this);

  function saveWorkspace():Void EditorSessionManager.saveWorkspace(this);

  function queueWorkspaceSave():Void EditorSessionManager.queueWorkspaceSave(this);

  public function log(message:String):Void {
    if (logLines == null) return;
    logLines.push(message);
    final before = consoleDocument.codepointCount;
    consoleDocument.replace(before, before, "> " + message + "\n");
    logLengths.push(consoleDocument.codepointCount - before);
    while (logLines.length > MAX_LOG_LINES) {
      logLines.shift();
      final dropped = logLengths.shift();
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

  @:allow(app.editor.InspectorPanel)
  @:allow(app.editor.ProjectUiExtension) @:allow(app.workbench.CadWorkbench) @:allow(app.workbench.SimulationWorkbench) static function fillStyle():LayoutStyle
    return EditorStyles.fillStyle();

  static function defaultWorkspacePath():String return EditorSessionManager.defaultWorkspacePath();
}
