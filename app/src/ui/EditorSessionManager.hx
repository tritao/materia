package app.ui;

import app.core.ui.AppPreferences;
import app.core.ui.AppSettings;
import app.core.ui.EditorAppearance;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;

import app.Main.ReferenceEditorApp;
import app.editor.HierarchyPanel;
import app.editor.InspectorPanel;
import app.editor.chrome.ProjectBrowserPanel;
import app.editor.chrome.ProjectVariantView;
import app.editor.chrome.StartPanel;
import app.editor.commands.EditorDocumentCommands;
import app.editor.commands.SceneObjectCommands;
import app.editor.commands.SceneViewCommands;
import app.project.DesignProject;
import app.project.TabSessionController;
import app.workbench.BuiltinWorkbenches;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.docking.DockWorkspaceModel.DockWorkspaceCommands;
import haxeon.ui.docking.DockWorkspaceSnapshot;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspacePersistence;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutsPanel.ShortcutsPanelController;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.ui.MachineControlModel;
import materia.project.FileAccess;

/** Workspace panels, commands, document-change reconciliation, and editor modes for `ReferenceEditorApp`. */
class EditorSessionManager {
  public static function createWorkspaceModel():DockWorkspaceModel {
    final result = DockWorkspaceModel();
    result.register(DockPanelDescriptor("start", "Start", true, true, IconName.Grid));
    result.register(DockPanelDescriptor("design-documents", "Documents", true, true, IconName.Hierarchy));
    result.register(DockPanelDescriptor("hierarchy", "Hierarchy", false, true, IconName.Hierarchy));
    result.register(DockPanelDescriptor("perspective", "3D", false, true, IconName.Cube));
    result.register(DockPanelDescriptor("inspector", "Inspector", false, true, IconName.Sliders));
    result.register(DockPanelDescriptor("console", "Console", true, true, IconName.Terminal));
    result.register(DockPanelDescriptor("project", "Project", true, true, IconName.Activity));
    BuiltinWorkbenches.standard().registerPanelDescriptors(result);
    result.setDefaultLayout(EditorWorkspaceLayout.defaultLayout());
    return result;
  }

  public static function buildWorkspacePanelContents(app:ReferenceEditorApp):Array<DockPanelContent> {
    return [DockPanelContent.observing("design-documents", context -> {
      final project = app.session.designProject;
      if (project == null) return Text("No document project open");
      final current:DesignProject = project;
      return ProjectBrowserPanel.documents(current, app.session.path,
        link -> TabSessionController.openProjectLink(app, current, link),
        link -> app.projectLinkEditor.build(current, link, app.files,
        change -> TabSessionController.editProject(app, current, link, change)),
        context.theme.tokens, app.openTabs, app.simulation.isActive());
    }), DockPanelContent.observing("start",
      context -> StartPanel.build(app, context),
      (context, width) -> StartPanel.build(app, context, width)), DockPanelContent.observing("hierarchy",
      context -> HierarchyPanel.build(app, context)), DockPanelContent.observingWithWidth("perspective",
      app.perspectivePanel),
      DockPanelContent.observing("inspector", context -> InspectorPanel.build(app, context)),
      DockPanelContent.observing("console", context -> consolePanel(app, context)),
      DockPanelContent.observing("project",
      context -> ProjectVariantView.build(app.projectVariants, app.appearance.theme.tokens,
      app.kinematicPreview != null, app.stopForVariants))];
  }

  /** Retained by what it observes; the log's text area observes its document. */
  public static function consolePanel(app:ReferenceEditorApp, _context:BuildContext):View {
    final style = ReferenceEditorApp.fillStyle();
    style.padding = Insets(12.0, 12.0, 12.0, 12.0);
    style.background = app.appearance.theme.tokens.surface;
    final rows:Array<Keyed> = [];
    final stale = app.session.staleEdits();
    if (stale.length > 0) {
      rows.push(Keyed("stale-heading", Text("Stale project edits: " + stale.length)));
      for (index in 0...stale.length) rows.push(Keyed("stale:" + index, Text(stale[index])));
      rows.push(Keyed("stale-discard",
        app.sceneAction("editor.discard-stale-edits", "Discard stale edits", IconName.Trash)));
    }
    final logStyle = ReferenceEditorApp.fillStyle();
    logStyle.padding = Insets(4.0, 2.0, 4.0, 2.0);
    logStyle.background = app.appearance.theme.tokens.surface;
    final logView = TextField(style: logStyle, label: "Console output",
      textColor: app.appearance.theme.tokens.textPrimary, multiline: true, document: app.consoleDocument,
      readOnly: true,
      followTail: true, classes: [EditorStyles.ConsoleLog]);
    final copyAll = CommandButton("console.copy-all", app.commands, displayLabel: "Copy all",
      leadingIcon: IconName.Copy,
      classes: [EditorStyles.ToolbarButton]);
    final headerStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 8.0
    };
    rows.unshift(Keyed("header",
      Row([
        Keyed("heading", app.sectionHeading("CONSOLE")),
        Keyed("space", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        Keyed("copy-all", copyAll)
      ],
      headerStyle)));
    rows.push(Keyed("log", logView));
    return Column(rows, style);
  }

  public static function openInspectionCamera(app:ReferenceEditorApp):Void {
    if (app.mode != EditorMode.Simulate) return;
    app.inspectionCameraRequested = false;
    app.inspectionCamera.showDocked();
    if (!app.workspace.isOpen("inspection-camera")) {
      final target = if (app.workspace.isOpen("inspector")) "inspector" else if (app.workspace.isOpen("sensors"))
        "sensors" else "perspective";
      app.workspace.dock("inspection-camera",
        target,
        target == "perspective"
        ? haxeon.ui.docking.DockNode.DockDropZone.Right : haxeon.ui.docking.DockNode.DockDropZone.Bottom);
    }
    app.workspace.activate("inspection-camera");
    app.invalidateView();
  }

  /** Registers the commands of the editor itself, then those of the open document's workbenches. */
  public static function installCommands(app:ReferenceEditorApp):Void {
    DockWorkspaceCommands.install(app.workspace, app.commands, "workspace");
    for (entry in EditorWorkspaceLayout.GENERAL_PANELS) {
      final panel = entry.panel;
      app.commands.register(Command("workspace.show." + entry.name,
        "Show " + (app.workspace.get(panel)?.title ?? panel),
        () -> {
          EditorWorkspaceLayout.showPanel(app.workspace, panel);
          app.invalidateView();
        }, null, null, () -> app.workspace.isOpen(panel)));
    }
    SceneObjectCommands.install(app);
    EditorDocumentCommands.install(app);
    for (domain in app.domains) domain.registerCommands(app.commands, app);
    app.commands.register(Command("workspace.save", "Save workspace", () -> {
      app.saveWorkspace();
      app.log("Workspace saved");
    }));
    app.commands.register(Command("editor.toggle-dark-theme", "Toggle dark theme", () -> {
      final dark = !app.appearance.dark;
      app.preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(dark ? "dark" : "light"));
      // Also apply directly: a --dark launch can differ from the saved scheme, so the set may not change it.
      app.applyTheme(dark ? Theme.dark() : Theme.light());
    }, null, null, () -> app.appearance.dark));
    final openPalette = Command("editor.command-palette", "Open command palette", () -> {
      app.paletteVisible = true;
      app.contextMenuVisible = false;
      app.invalidateView();
    }, Shortcut(UiKey.K, UiModifier.Control), () -> !app.documents.blocked());
    openPalette.addShortcut(Shortcut(UiKey.P, UiModifier.Control));
    app.commands.register(openPalette);
    app.commands.register(Command("editor.settings",
      "Editor Settings...",
      app.openSettings,
      Shortcut(UiKey.Comma, UiModifier.Control),
      () -> !app.documents.blocked()));
    SceneViewCommands.install(app);
    app.commands.register(Command("editor.new-tab", "New document tab", () -> TabSessionController.openNewTab(app),
      Shortcut(UiKey.T, UiModifier.Control), () -> !app.documents.blocked()));
    app.commands.register(Command("editor.close-tab", "Close document tab",
      () -> TabSessionController.closeTab(app, app.activeTabIndex),
      Shortcut(UiKey.W, UiModifier.Control), () -> !app.documents.blocked()));
    app.commands.register(Command("editor.next-tab", "Next document tab",
      () -> TabSessionController.cycleTab(app, 1),
      Shortcut(UiKey.Tab, UiModifier.Control), () -> app.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(Command("editor.prev-tab", "Previous document tab",
      () -> TabSessionController.cycleTab(app, -1),
      Shortcut(UiKey.Tab, UiModifier.Control | UiModifier.Shift),
      () -> app.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(Command("start.show", "Show Start page", app.showStartPage));
    app.commands.register(Command("console.copy-all", "Copy console output", () -> {
      app.ui.clipboard.writeText(app.consoleDocument.text);
      app.log("Console output copied");
    }));
    for (candidate in EditorMode.all()) {
      final target = candidate;
      app.commands.register(Command("editor.mode." + target.id,
        target.label + " mode",
        () -> switchMode(app, target),
        Shortcut(target == EditorMode.Design ? UiKey.Value1 : UiKey.Value2, UiModifier.Control),
        () -> !app.documents.blocked(),
        () -> app.mode == target));
    }
    syncWorkbenchCommands(app);
  }

  /** Offers the commands of the open document's workbenches in place of those of the one before. */
  public static function syncWorkbenchCommands(app:ReferenceEditorApp):Void {
    final current = app.session.workbenches();
    if (current == app.commandWorkbenches) return;
    for (id in app.workbenchCommandIds) _ = app.commands.unregister(id);
    app.workbenchCommandIds = [];
    app.commandWorkbenches = current;
    app.workbenchCommandIds = current.registerCommands(app.commands, app);
  }

  public static function documentChanged(app:ReferenceEditorApp):Void {
    app.startFailure = null;
    app.closeGeometryPreview("the document changed");
    syncWorkbenchCommands(app);
    final recent = app.recentPath();
    if (app.preferences != null && recent != null && recent != app.lastRecordedPath) {
      app.lastRecordedPath = recent;
      app.preferences.addRecent(recent);
    }
    app.attachSceneRecorder();
    app.cancelActiveDrag();
    if (app.sceneGeneration != app.session.generation) {
      app.drawingSession.invalidate();
      app.extrusionBrowser.clearDocumentContext();
      app.syncDomainLayout();
      app.projectUiExtension?.dispose();
      app.projectUiExtension = null;
      app.projectUiReference = null;
      app.projectUiError = null;
      final ownership = app.session.scriptOwnership;
      if (ownership != null) {
        app.simulation.setBackend(ownership.backend());
        app.simulation.setTimestep(ownership.timestep());
      }
      app.log("Document configuration replaced");
      app.lastFailure = null;
      app.sceneGeneration = app.session.generation;
      app.visibilityPopupVisible = false;
      if (MachineControlModel.axes(app.session).length > 0) {
        if (!app.workspace.isOpen("machine-control")) app.workspace.open("machine-control", "inspector");
        app.workspace.activate("machine-control");
      }
      app.treeModel = EditorSceneTree(app.scene, app.session.projectAssemblyDefinition,
        app.domains.find(d -> d.isActive(app.session))?.hierarchyProvider(app.session));
      app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
      app.treeModel.onVisibilityChanged = () -> {
        app.invalidateView();
      };
      app.treeModel.setFilter(app.hierarchySearch);
      app.inspectionCamera.dispose();
      app.perspectiveViewport?.dispose();
      final nextViewport = app.hostContext == null ? null : EditorPerspectiveViewport("scene-perspective",
        app.scene,
        app.hostContext);
      app.perspectiveViewport = nextViewport;
      if (nextViewport != null) {
        nextViewport.selectionTree = app.treeModel;
        nextViewport.setSampleCount(app.antialiasing);
        nextViewport.setLightingPreset(app.lightingPreset);
        PresentationViewportController.configure(app);
        app.activeDomain()?.onDocumentLoaded(app.session, app.workspace, nextViewport);
        if (app.scene.part != null) {
          app.workspace.activate("perspective");
          app.scene.select("scene");
          nextViewport.frameSelected();
        }
      }
      app.sceneInspector = null;
      app.sceneProperties = null;
      app.recentInspectors = [];
    }
    app.projectVariants?.update();
    app.syncHxonWatcher();
    app.observeScene();
    app.updateCommandContext();
    app.paletteVisible = false;
    app.contextMenuVisible = false;
  }

  /** Switches dock layout and toolbar emphasis; the document, selection, and history are untouched. */
  public static function switchMode(app:ReferenceEditorApp, next:EditorMode):Void {
    if (next == app.mode) return;
    app.machineControlPanel.cancelGesture();
    if (next != EditorMode.Simulate) app.closeGeometryPreview("Simulate mode was left");
    app.modeSnapshots.set(app.mode.id, app.layoutSnapshot());
    app.mode = next;
    // The mode's default layout backs "Reset workspace" while it is active.
    app.workspace.setDefaultLayout(next == EditorMode.Simulate
      ? EditorWorkspaceLayout.simulateLayout(app.session.missions != null,
      MachineControlModel.axes(app.session).length > 0) : next.layout());
    final saved = app.modeSnapshots.get(next.id);
    if (saved != null) app.workspace.restorePersisted(saved);
    if (next != EditorMode.Simulate) app.workspace.close("inspection-camera");
    else if (app.inspectionCameraRequested || (saved == null && app.session.hobbingScenario != null))
      openInspectionCamera(app);
    if (next == EditorMode.Simulate && saved == null && MachineControlModel.axes(app.session).length > 0) {
      app.workspace.activate("machine-control");
    } else if (next == EditorMode.Simulate && app.session.missions != null) {
      if (!app.workspace.isOpen("mission")) app.workspace.open("mission", "sensors");
      app.workspace.activate("mission");
    }
    app.log(next.label + " mode");

    app.invalidateView();
    app.queueWorkspaceSave();
  }

  /** Play enters Simulate and remembers where to return; Stop and Design restore it. */
  public static function enterSimulationMode(app:ReferenceEditorApp):Void {
    if (app.mode == EditorMode.Simulate) return;
    app.modeBeforePlay = app.mode;
    switchMode(app, EditorMode.Simulate);
  }

  public static function leaveSimulationMode(app:ReferenceEditorApp):Void {
    final previous = app.modeBeforePlay;
    app.modeBeforePlay = null;
    if (previous == null || app.mode != EditorMode.Simulate) return;
    switchMode(app, previous);
    // The restored layout keeps whichever tab was in front when the mode was left, which can be the Start
    // page if simulation began there. After a simulation the model is what should be showing.
    if (app.perspectiveViewport != null) app.workspace.activate("perspective");
  }

  /**
   * Panels that belong to the session rather than to a layout. They are opened by an explicit action
   * (launch, or the Show Start page command) and are left out of every saved layout, so switching modes
   * or restarting can never bring them back on their own.
   */
  public static final TRANSIENT_PANELS:Array<String> = ["start", "sketch"];

  /** The current layout without the transient panels, for the per-mode memory and the workspace file. */
  public static function layoutSnapshot(app:ReferenceEditorApp):DockWorkspaceSnapshot {
    final snapshot = app.workspace.snapshot();
    var root = snapshot.root;
    var active = snapshot.activePanelId;
    for (id in TRANSIENT_PANELS) {
      root = root.remove(id);
      // The tab that was in front goes with the panel; the model is what should be showing instead.
      if (active == id) active = root.contains("perspective") ? "perspective" : null;
    }
    return DockWorkspaceSnapshot(root, active);
  }

  // Only the Design layout is written, so a session ending in another mode reopens in Design.
  public static function persistedWorkspace(app:ReferenceEditorApp):DockWorkspaceSnapshot
    return (app.mode == EditorMode.Design
      || !app.modeSnapshots.exists(EditorMode.Design.id)) ? layoutSnapshot(app)
      : app.modeSnapshots.get(EditorMode.Design.id);

  public static function saveWorkspace(app:ReferenceEditorApp):Void {
    try {
      final error = app.workspaceSaves.saveNow(persistedWorkspace(app));
      if (error != null) app.log("Workspace save failed: " + error);
    } catch (error:Exception) app.log("Workspace save failed: " + '$error');
  }

  public static function queueWorkspaceSave(app:ReferenceEditorApp):Void {
    try app.workspaceSaves.schedule(persistedWorkspace(app));
    catch (error:Exception) app.log("Workspace save failed: " + '$error');
  }

  public static function resetWorkspace(app:ReferenceEditorApp):Void {
    app.modeSnapshots.remove(app.mode.id);
    app.workspace.reset();
    app.log("Workspace reset");
    app.invalidateView();
  }

  /** `REFERENCE_EDITOR_WORKSPACE`, else the user's configuration directory; settings and recent files are kept beside it. */
  public static function defaultWorkspacePath():String {
    #if wasm
    // The page keeps the workspace with the editor's other files (app.project.BrowserFiles); it has no environment or home.
    return "build/reference-editor-workspace.json";
    #else
    final configured = std.process.Environment.variable("REFERENCE_EDITOR_WORKSPACE");
    if (configured != null && configured != "") return configured;
    final directory = std.process.Environment.configurationDirectory();
    if (directory == null) throw "No home directory to keep the editor's workspace in; set REFERENCE_EDITOR_WORKSPACE";
    return directory.join("Materia/workspace.json").toString();
    #end
  }

  public static function savedThemeFor(preferences:AppPreferences):Theme
    return preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark" ? Theme.dark() : Theme.light();

  public static function applyTheme(app:ReferenceEditorApp, theme:Theme):Void {
    app.appearance = EditorAppearance(theme);
    app.ui.setTheme(app.appearance.theme);
    app.invalidateView();
    app.hostContext?.requestFrame();
  }

  /** Copies the saved grid and lighting settings into the fields the viewport and toolbar read. */
  public static function readViewSettings(app:ReferenceEditorApp):Void {
    final store = app.preferences.store;
    app.gridVisible = store.getBool(AppSettings.GRID_VISIBLE);
    app.cosmeticThreadsVisible = store.getBool(AppSettings.COSMETIC_THREADS);
    app.simulationOverlaysVisible = store.getBool(AppSettings.SIMULATION_OVERLAYS);
    app.collisionsVisible = store.getBool(AppSettings.COLLISIONS_VISIBLE);
    app.collisionNearMillimetres = store.getFloat(AppSettings.COLLISION_NEAR);
    app.gridSnapEnabled = store.getBool(AppSettings.GRID_SNAP);
    app.gridSpacing = store.getFloat(AppSettings.GRID_SPACING);
    app.lightingPreset = Math.max(0, AppSettings.LIGHTING_PRESETS.indexOf(store.getString(AppSettings.LIGHTING)))
      .toInt();
    final viewport = app.perspectiveViewport;
    if (viewport != null) {
      viewport.setLightingPreset(app.lightingPreset);
      viewport.setCosmeticThreads(app.cosmeticThreadsVisible);
    }
    app.invalidateView();
  }

  /** Opens the Editor Settings dialog on its first category. */
  public static function openSettings(app:ReferenceEditorApp):Void {
    if (app.settingsPanel == null) {
      app.settingsPanel = SettingsPanelController(app.preferences.store,
        app.invalidateView);
    }
    if (app.shortcutsPanel == null) {
      app.shortcutsPanel = ShortcutsPanelController(app.shortcutBindings, app.invalidateView);
    }
    app.paletteVisible = false;
    app.contextMenuVisible = false;
    app.toolbarMenuVisible = false;
    app.invalidateView();
  }

  public static function showSettingsTab(app:ReferenceEditorApp, tab:String):Void {
    if (tab != "general" && tab != "shortcuts") throw 'Unknown settings tab: $tab';
    app.settingsTab = tab;
    app.invalidateView();
  }

  public static function closeSettings(app:ReferenceEditorApp):Void {
    if (app.settingsPanel == null) return;
    app.settingsPanel.dispose();
    app.settingsPanel = null;
    app.shortcutsPanel = null;
    app.invalidateView();
  }

  public static function startRename(app:ReferenceEditorApp, id:String):Void {
    final item = app.scene.object(id);
    if (item == null || !app.canEditObjects()) return;
    app.renameId = id;
    app.renameValue = item.label;
    app.hierarchyMenuVisible = false;
    app.invalidateView();
  }

  public static function finishRename(app:ReferenceEditorApp):Void {
    final id = app.renameId;
    if (id == null) return;
    try {
      app.scene.setName(id, app.renameValue);
      app.renameId = null;
      app.lastFailure = null;
      app.invalidateView();
    } catch (error:Exception) app.reportFailure("Rename failed: " + '$error');
  }
}

/** File-backed workspace dock layout persistence for `ReferenceEditorApp`. */
class FileDockWorkspacePersistence implements DockWorkspacePersistence {
  final path:String;

  public function new(path:String) this.path = path;

  public function load(key:String):Null<String> {
    return std.fs.Files.metadata(path).isOk() ? FileAccess.readText(path) : null;
  }

  public function save(key:String, value:String):Void {
    final slash = path.findLast("/");
    final backslash = path.findLast("\\");
    final separator = if (slash == null) backslash else if (backslash == null) slash else if (slash.isBefore(backslash))
      backslash else slash;
    final directory = separator == null ? "" : path.slice(path.startIndex(), separator);
    if (directory != ""
      && !std.fs.Files.metadata(directory).isOk()) {
      FileAccess.createDirectory(directory);
    }
    final temporary = path + ".tmp";
    FileAccess.writeText(temporary, value);
    if (std.fs.Files.rename(temporary, path) is Err(error)) {
      throw Exception('Could not replace $path: ${error.describe()}');
    }
  }
}
