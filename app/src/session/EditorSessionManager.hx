package app.session;

import app.core.ui.SceneDisplaySettings;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.scene.EditorSceneTree;
import app.viewport.EditorPerspectiveViewport;
import app.viewport.PresentationViewportController;

import app.EditorApp;
import app.chrome.ProjectBrowserPanel;
import app.chrome.ProjectVariantView;
import app.chrome.StartPanel;
import app.commands.EditorDocumentCommands;
import app.commands.SceneObjectCommands;
import app.commands.SceneViewCommands;
import app.core.ui.AppPreferences;
import app.core.ui.AppSettings;
import app.core.ui.EditorAppearance;
import app.core.ui.EditorDockWorkspace;
import app.core.ui.EditorMode;
import app.core.ui.EditorStyles;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.EditorWorkspaceLayout.SimulateLayoutOptions;
import app.core.workbench.DocumentDomain.WorkbenchDomains;
import app.core.workbench.EditorPluginBundle;
import app.persistence.DesignProject;
import app.project.ExampleLoadController;
import app.project.TabSessionController;
import app.scene.HierarchyPanel;
import app.scene.InspectorPanel;
import app.workbench.BuiltinWorkbenches;
import materia.machine.artifacts.MachineArtifacts;
import materia.sim.ui.SimulationEditorExtension;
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
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspaceStorage;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutBindings;
import haxeon.ui.settings.ShortcutsPanel.ShortcutsPanelController;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.ui.MachineControlModel;
import materia.sim.ui.SimulationWorkbench;
import std.collections.ReadonlyArray;
import std.json.Json;

/** Startup options passed from `EditorApp.new` into `EditorSessionManager.initializeHost`. */
typedef HostStartupOptions = {
  final deferredProject:Null<String>;
  final projectPath:Null<String>;
  final projectVariant:Null<String>;
  final designFailure:Null<Exception>;
  final demo:Bool;
}

/** Workspace panels, commands, document-change reconciliation, and editor modes for `EditorApp`. */
class EditorSessionManager {
  /** Opens an initial launch project/design synchronously or defers it when a window is attached. */
  public static function openInitialProject(session:app.project.ProjectDocumentSession,
      projectPath:Null<String>, projectVariant:Null<String>,
      hosted:Bool):{
        deferredProject:Null<String>,
        designFailure:Null<Exception>
      } {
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
      if (hosted) {
        deferredProject = projectPath;
      } else {
        final generated = MachineArtifacts.sourceLoader().load(projectPath,
          session.artifactValidation(), null, null, projectVariant);
        session.openGeneratedProject(generated, projectPath);
      }
    }
    return {deferredProject: deferredProject, designFailure: designFailure};
  }

  /** Wires preferences, close handling, initial viewport, panels, layout restore, and commands after field init. */
  public static function initializeHost(app:EditorApp, startup:HostStartupOptions):Void {
    app.commands.onInvoked = (id, result) -> {
      switch (result.status) {
        case Rejected(message) | Failed(message):
          app.reportFailure((app.commands.get(id)?.label ?? id) + ": " + message);
        default:
      }
      if (app.semanticRecordPath != null) {
        recordSemantic(app, "command",
          {
            id: id,
            status: '${result.status}',
            changed: result.changed,
            selected: app.scene.selectedId,
            documentPath: app.session.path,
            documentDirty: app.session.isDirty()
          });
      }
    };
    app.attachSceneRecorder();
    // The settings dialog edits the store directly; apply what it changes.
    app.preferences.store.onChanged(AppSettings.ANTIALIASING, _ -> {
      if (app.preferences.antialiasing != app.antialiasing) app.setAntialiasing(app.preferences.antialiasing, false);
    });
    app.preferences.store.onChanged(AppSettings.COLOR_SCHEME, _ -> {
      final dark = app.preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark";
      if (dark != app.appearance.dark) applyTheme(app, dark ? Theme.dark() : Theme.light());
    });
    app.preferences.store.onChanged("editors/3d", _ -> readViewSettings(app));
    app.preferences.store.onChanged("", _ -> {
      if (app.settingsPanel != null) app.invalidateView();
    });
    app.documents.busy = () -> app.startLoading != null
      || app.projectVariants.isLoading() || app.playback.isBusy();
    app.documents.openDesignProject = selection -> TabSessionController.openProjectRoot(app, selection);
    app.documents.openInBackground = app.openAcceptedInBackground;
    app.documents.opened = () -> TabSessionController.showDocument(app);
    app.documents.saved = () -> TabSessionController.captureThumbnail(app);
    app.tabs.openTabs.push({
      id: "tab-1",
      untitledLabel: "Untitled",
      session: app.session,
      documents: app.documents,
      projectVariants: app.projectVariants,
      missionController: app.missionController
    });
    final activeHost = app.hostContext;
    if (activeHost != null) {
      activeHost.onCloseRequested = close -> {
        app.tabs.cancelAllVariants();
        // A running build must not keep the window from closing: cancel it and let the normal prompt run.
        if (app.startJob != null) {
          ExampleLoadController.abandonStartJob(app);
          app.startLoading = null;
        }
        // The process may not exit while a program is still being planned on a worker thread (see ProgramPlanner).
        function finishClose():Void TabSessionController.confirmCloseTabs(app, 0, () -> {
          app.playback.shutdownPlanners();
          close();
        });
        app.playback.queueAfterStop(finishClose);
      };
    }
    app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
    app.treeModel.onVisibilityChanged = () -> {
      app.invalidateView();
    };
    if (activeHost != null) {
      final viewport = EditorPerspectiveViewport("scene-perspective", app.scene, activeHost, plugins: app.plugins);
      app.setPerspectiveViewport(viewport);
      viewport.selectionTree = app.treeModel;
      viewport.setSampleCount(app.antialiasing);
      viewport.setLightingPreset(app.lightingPreset);
      PresentationViewportController.configure(app);
    }
    for (line in if (SceneModelingSurfaces.existing(app.scene)?.partDocument() != null) [
      "Part ready",
      "Double-click a dimension, type a value and press Enter to apply it. Escape cancels."
    ] else if (startup.demo) [
      "Demo scene ready",
      "Select a box; edit position or visibility",
      "Middle-drag to orbit; Shift+middle to pan; right-drag + WASD to fly; scroll to zoom"
    ] else [
      "Scene ready",
      "Use Add to create an object"
    ]) {
      app.log(line);
    }
    readViewSettings(app);
    app.observeScene();
    app.updateCommandContext();

    app.plugins.notifyHostInit(app);
    if (activeHost != null) {
      final gpuHost = activeHost;
      app.playback.setLaserRendererFactory(() -> materia.scene.SceneRenderer.createBorrowedId(gpuHost.gpuRendererId));
      app.thumbnails.setBorrowedRendererIdProvider(() -> gpuHost.gpuRendererId);
    }
    app.workspacePanelContents = buildWorkspacePanelContents(app);
    app.session.workbenches().registerPanels(app.workspace, app.workspacePanelContents, app);
    app.workspace.listen(() -> {
      app.session.workbenches().notifyWorkspaceChanged(app.workspace, app);
    });
    DockWorkspaceStorage.restoreOrDefault(app.workspace, app.storage, EditorApp.WORKSPACE_KEY);
    if (app.mode != EditorMode.Simulate) app.workspace.close("inspection-camera");
    // Layouts saved before transient panels existed can still contain them; they open only on request.
    for (id in TRANSIENT_PANELS) {
      if (app.workspace.isOpen(id)) app.workspace.close(id);
    }
    app.syncDomainLayout();
    final initialViewport = app.perspectiveViewport;
    if (startup.designFailure != null) {
      app.documents.fail(startup.designFailure);
    } else if (startup.deferredProject != null) {
      app.openProjectInBackground(startup.deferredProject, startup.projectVariant);
    } else if (startup.projectPath != null && initialViewport != null) {
      app.workspace.activate("perspective");
      app.scene.select("scene");
      initialViewport.frameSelected();
      app.activeDomain()?.onDocumentLoaded(app.session, app.workspace, initialViewport);
    }
    app.workspace.listen(() -> queueWorkspaceSave(app));
    installCommands(app);
    app.setShortcutBindings(ShortcutBindings(app.commands, app.preferences.store));
  }

  public static function syncDomainLayout(app:EditorApp):Void {
    for (domain in WorkbenchDomains.all(app.session.workbenches())) {
      domain.syncLayout(app.workspace, app.session, app.mode == EditorMode.Design, false,
        app.perspectiveViewport != null);
    }
    if (app.session.designProject == null) app.workspace.close("design-documents");
    else app.workspace.open("design-documents", "hierarchy");
    final variants = materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(app.session);
    if (variants == null || variants.availableVariants.length == 0) app.workspace.close("project-variants");
    else app.workspace.open("project-variants", "inspector");
  }

  public static function pollExternalHxonChanges(app:EditorApp):Void {
    if (!app.hxonWatcher.isWatching() || app.documents.blocked() || app.playback.isActive()) return;
    final pending = app.hxonWatcher.takePending();
    if (pending.paths.length == 0 && !pending.rescan) return;
    final reloaded = app.session.applyExternalHxonChanges(pending.paths, pending.rescan);
    final invalidatedFiles:Map<String, Bool> = Map();
    function invalidateOnce(path:Null<String>):Void {
      if (path == null || path == "") return;
      final file = app.thumbnails.fileFor(path);
      if (file == null || invalidatedFiles.exists(file)) return;
      invalidatedFiles.set(file, true);
      app.thumbnails.invalidate(path);
    }
    for (changedPath in pending.paths) invalidateOnce(changedPath);
    if (reloaded) {
      invalidateOnce(app.recentPath());
      invalidateOnce(app.session.path);
      app.syncHxonWatcher();
      if (app.session.externalChangeNotice != null) app.log(app.session.externalChangeNotice);
      else app.log("Hot-reloaded external HXON change");
      app.invalidateView();
    }
  }

  public static function commitActiveDrag(app:EditorApp):Void {
    final machinePanel = SimulationWorkbench.existingMachineControlPanel(app);
    var changed = machinePanel != null && machinePanel.dragging();
    machinePanel?.commitGesture();
    final viewport = app.perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      final pointer = viewport.commitDrag();
      if (pointer != null) app.ui.pointerCancel(pointer.id, pointer.x, pointer.y);
      changed = true;
    }
    if (!changed) return;
  }

  /** Abandons the pointer gesture in progress. An open sketch stays open: only Cancel sketch or Discard drops it. */
  public static function cancelActiveDrag(app:EditorApp):Void {
    SimulationWorkbench.existingMachineControlPanel(app)?.cancelGesture();
    final viewport = app.perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      final pointer = viewport.cancelDrag();
      if (pointer != null) app.ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }
  }

  public static function updateCommandContext(app:EditorApp):Void {
    if (app.perspectiveViewport != null) {
      final pointer = app.perspectiveViewport.cancelOffsetOnSelectionChange();
      if (pointer != null) app.ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }
    final extension = app.projectUiExtension;
    if (extension != null) {
      try {
        extension.select(app.scene.selectedId);
        final requested = extension.requestedSelection();
        if (requested != null && app.scene.selectedId != requested) {
          app.scene.select(requested);
          return;
        }
      } catch (error:Exception) app.log("Project UI extension: " + '$error');
    }
    final context = app.scene.context();
    if (app.semanticRecordPath != null) {
      context.onPropertyEdit = edit -> {
        recordSemantic(app, "property.edit", edit);
      };
    }
    app.ui.setCommandContext(context);
  }

  public static function recordSemantic(app:EditorApp, action:String, data:Any):Void {
    final path = app.semanticRecordPath;
    if (path == null) return;
    app.lastSemanticAction = {action: action, data: data};
    try {
      final line = Json.print(CanonicalJson.toJsonValue({
        kind: "action",
        at: std.time.Clock.unixTime(),
        action: action,
        data: data
      }));
      if (std.fs.Files.appendText(path, line + "\n") is Err(error)) {
        println('Materia recording failed: ${error.describe()}');
      }
    } catch (error:Exception) println('Materia recording failed: $error');
  }

  /** Synchronizes sketch and plan command scopes and sketch dock panel with the active document state. */
  public static function syncScopes(app:EditorApp):Void {
    final cad = SceneModelingSurfaces.existing(app.scene);
    final sketching = cad?.hasActiveSketchEdit() == true;
    if (sketching != app.sketchScopeActive) {
      app.sketchScopeActive = sketching;
      if (sketching) {
        final scope = (cad ?? throw Exception("Missing modeling surface")).sketchCommandScope();
        app.sketchScope = scope;
        app.commands.pushScope(scope);
        // The sketch panel opens beside the inspector while sketching and goes away with it.
        app.workspace.open("sketch", "inspector");
        // The sketch is drawn in the 3D view, so bring it forward if another tab (the Start page) is showing.
        if (app.workspace.isOpen("perspective")) app.workspace.activate("perspective");
        app.workspace.activate("sketch");
        // Starting a sketch turns the view to face its plane; the Look at button does it again after orbiting.
        // In a part only a face sketch turns the view, and it keeps the zoom so the face stays in sight.
        final part = cad?.partDocument();
        // In a scene part, leaving the sketch keeps the flat view so creating a sheet base can tilt to 3/4 cleanly;
        // in a `.part.hxon` file, a face sketch saves and restores the user's 3D view.
        if (part == null) app.perspectiveViewport?.lookAtSketch(true);
        else if (part.sketchWantsFaceView())
          app.perspectiveViewport?.enterSketchView();
      } else {
        final scope = app.sketchScope;
        if (scope != null) _ = app.commands.popScope(scope);
        if (app.workspace.isOpen("sketch")) app.workspace.close("sketch");
        app.perspectiveViewport?.leaveSketchView();
      }
    }
    final open = app.activeDomain()?.designModeOnly(app.session) == true;
    if (open != app.planScopeActive) {
      app.planScopeActive = open;
      if (open) app.commands.pushScope(EditorApp.PLAN_SCOPE);
      else _ = app.commands.popScope(EditorApp.PLAN_SCOPE);
    }
  }
  public static function createWorkspaceModel(?plugins:EditorPluginBundle):DockWorkspaceModel {
    final workbenches = (plugins ?? BuiltinWorkbenches.defaultBundle()).createWorkbenches();
    final placements = workbenches.collectPanelPlacements();
    final result = EditorDockWorkspace(placements);
    result.register(DockPanelDescriptor("start", "Start", true, true, IconName.Grid));
    result.register(DockPanelDescriptor("design-documents", "Documents", true, true, IconName.Hierarchy));
    result.register(DockPanelDescriptor("hierarchy", "Hierarchy", false, true, IconName.Hierarchy));
    result.register(DockPanelDescriptor("perspective", "3D", false, true, IconName.Cube));
    result.register(DockPanelDescriptor("inspector", "Inspector", false, true, IconName.Sliders));
    result.register(DockPanelDescriptor("console", "Console", true, true, IconName.Terminal));
    result.register(DockPanelDescriptor("project", "Project", true, true, IconName.Activity));
    workbenches.registerPanelDescriptors(result);
    result.setDefaultLayout(EditorWorkspaceLayout.layoutForWorkspace(result,
      EditorWorkspaceLayout.buildDefaultLayout(placements)));
    return result;
  }

  public static function buildWorkspacePanelContents(app:EditorApp):Array<DockPanelContent> {
    return [DockPanelContent.observing("design-documents", context -> {
      final project = app.session.designProject;
      if (project == null) return Text("No document project open");
      final current:DesignProject = project;
      return ProjectBrowserPanel.documents(current, app.session.path,
        link -> TabSessionController.openProjectLink(app, current, link),
        link -> app.projectLinkEditor.build(current, link, app.files,
        change -> TabSessionController.editProject(app, current, link, change)),
        context.theme.tokens, app.tabs.openTabs, app.playback.isActive());
    }), DockPanelContent.observing("start",
      context -> StartPanel.build(app, context),
      (context, width) -> StartPanel.build(app, context, width)), DockPanelContent.observing("hierarchy",
      context -> HierarchyPanel.build(app, context)), DockPanelContent.observingWithWidth("perspective",
      app.perspectivePanel),
      DockPanelContent.observing("inspector", context -> InspectorPanel.build(app, context)),
      DockPanelContent.observing("console", context -> consolePanel(app, context)),
      DockPanelContent.observing("project",
      context -> ProjectVariantView.build(app.projectVariants, app.appearance.theme.tokens,
      app.playback.isPreviewOpen(), app.stopForVariants))];
  }

  /** Retained by what it observes; the log's text area observes its document. */
  public static function consolePanel(app:EditorApp, _context:BuildContext):View {
    final style = EditorStyles.fillStyle();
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
    final logStyle = EditorStyles.fillStyle();
    logStyle.padding = Insets(4.0, 2.0, 4.0, 2.0);
    logStyle.background = app.appearance.theme.tokens.surface;
    final logView = TextField(style: logStyle, label: "Console output",
      textColor: app.appearance.theme.tokens.textPrimary, multiline: true, document: app.console.document,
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
        Keyed("heading", EditorStyles.sectionHeading("CONSOLE", app.appearance.theme.tokens)),
        Keyed("space", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        Keyed("copy-all", copyAll)
      ],
      headerStyle)));
    rows.push(Keyed("log", logView));
    return Column(rows, style);
  }

  public static function openInspectionCamera(app:EditorApp):Void {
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
  public static function installCommands(app:EditorApp):Void {
    DockWorkspaceCommands.install(app.workspace, app.commands, "workspace");
    for (entry in EditorWorkspaceLayout.generalPanels(EditorWorkspaceLayout.placementsOf(app.workspace))) {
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
    app.commands.register(Command("workspace.save", "Save workspace", () -> {
      saveWorkspace(app);
      app.log("Workspace saved");
    }));
    app.commands.register(Command("editor.toggle-dark-theme", "Toggle dark theme", () -> {
      final dark = !app.appearance.dark;
      app.preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(dark ? "dark" : "light"));
      // Also apply directly: a --dark launch can differ from the saved scheme, so the set may not change it.
      applyTheme(app, dark ? Theme.dark() : Theme.light());
    }, null, null, () -> app.appearance.dark));
    final openPalette = Command("editor.command-palette", "Open command palette", () -> {
      app.chrome.paletteVisible = true;
      app.chrome.contextMenuVisible = false;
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
      () -> TabSessionController.closeTab(app, app.tabs.activeTabIndex),
      Shortcut(UiKey.W, UiModifier.Control), () -> !app.documents.blocked()));
    app.commands.register(Command("editor.next-tab", "Next document tab",
      () -> TabSessionController.cycleTab(app, 1),
      Shortcut(UiKey.Tab, UiModifier.Control), () -> app.tabs.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(Command("editor.prev-tab", "Previous document tab",
      () -> TabSessionController.cycleTab(app, -1),
      Shortcut(UiKey.Tab, UiModifier.Control | UiModifier.Shift),
      () -> app.tabs.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(Command("start.show", "Show Start page", app.showStartPage));
    app.commands.register(Command("console.copy-all", "Copy console output", () -> {
      app.ui.clipboard.writeText(app.console.document.text);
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
  public static function syncWorkbenchCommands(app:EditorApp):Void {
    final current = app.session.workbenches();
    if (current == app.commandWorkbenches) return;
    for (id in app.workbenchCommandIds) _ = app.commands.unregister(id);
    app.workbenchCommandIds = [];
    app.commandWorkbenches = current;
    app.workbenchCommandIds = current.registerCommands(app.commands, app);
  }

  public static function documentChanged(app:EditorApp):Void {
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
      app.session.workbenches().notifyDocumentChanged(app);
      app.syncDomainLayout();
      app.projectUiExtension?.dispose();
      app.projectUiExtension = null;
      app.projectUiReference = null;
      app.projectUiError = null;
      final ownership = app.session.scriptOwnership;
      if (ownership != null) {
        app.playback.configure(ownership.backend(), ownership.timestep());
      }
      app.log("Document configuration replaced");
      app.console.clearFailure();
      app.sceneGeneration = app.session.generation;
      app.chrome.visibilityPopupVisible = false;
      if (MachineControlModel.axes(app.session.surfaces.machine).length > 0) {
        if (!app.workspace.isOpen("machine-control")) app.workspace.open("machine-control", "inspector");
        app.workspace.activate("machine-control");
      }
      app.treeModel = EditorSceneTree(app.scene, app.session.projectAssemblyDefinition,
        app.activeDomain()?.hierarchyProvider(app.session));
      app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
      app.treeModel.onVisibilityChanged = () -> {
        app.invalidateView();
      };
      app.treeModel.setFilter(app.chrome.hierarchySearch);
      app.inspectionCamera.dispose();
      app.perspectiveViewport?.dispose();
      final nextViewport = app.hostContext == null ? null : EditorPerspectiveViewport("scene-perspective",
        app.scene,
        app.hostContext,
        plugins: app.plugins);
      app.setPerspectiveViewport(nextViewport);
      if (nextViewport != null) {
        nextViewport.selectionTree = app.treeModel;
        nextViewport.setSampleCount(app.antialiasing);
        nextViewport.setLightingPreset(app.lightingPreset);
        PresentationViewportController.configure(app);
        app.activeDomain()?.onDocumentLoaded(app.session, app.workspace, nextViewport);
        if (SceneModelingSurfaces.existing(app.scene)?.partDocument() != null) {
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
    app.chrome.paletteVisible = false;
    app.chrome.contextMenuVisible = false;
  }

  /** Switches dock layout and toolbar emphasis; the document, selection, and history are untouched. */
  public static function switchMode(app:EditorApp, next:EditorMode):Void {
    if (next == app.mode) return;
    SimulationWorkbench.existingMachineControlPanel(app)?.cancelGesture();
    if (next != EditorMode.Simulate) app.closeGeometryPreview("Simulate mode was left");
    app.modeSnapshots.set(app.mode.id, layoutSnapshot(app));
    app.setMode(next);
    final hasMissions = app.session.hasMissions();
    final hasHobbing = app.session.prefersInspectionCamera();
    // The mode's default layout backs "Reset workspace" while it is active.
    app.workspace.setDefaultLayout(EditorWorkspaceLayout.layoutForWorkspace(app.workspace,
      next.layout(EditorWorkspaceLayout.placementsOf(app.workspace),
      SimulateLayoutOptions(hasMissions ? [] : ["mission"],
      MachineControlModel.axes(app.session.surfaces.machine).length > 0 ? "machine-control" : null))));
    final saved = app.modeSnapshots.get(next.id);
    if (saved != null) app.workspace.restorePersisted(saved);
    if (next != EditorMode.Simulate) app.workspace.close("inspection-camera");
    else if (app.inspectionCameraRequested || (saved == null && hasHobbing))
      openInspectionCamera(app);
    if (next == EditorMode.Simulate && saved == null
      && MachineControlModel.axes(app.session.surfaces.machine).length > 0) {
      app.workspace.activate("machine-control");
    } else if (next == EditorMode.Simulate && hasMissions) {
      if (!app.workspace.isOpen("mission")) app.workspace.open("mission", "sensors");
      app.workspace.activate("mission");
    }
    app.log(next.label + " mode");

    app.invalidateView();
    queueWorkspaceSave(app);
  }

  /** Play enters Simulate and remembers where to return; Stop and Design restore it. */
  public static function enterSimulationMode(app:EditorApp):Void {
    if (app.mode == EditorMode.Simulate) return;
    app.modeBeforePlay = app.mode;
    switchMode(app, EditorMode.Simulate);
  }

  public static function leaveSimulationMode(app:EditorApp):Void {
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
  public static final TRANSIENT_PANELS:ReadonlyArray<String> = ["start", "sketch"];

  /** The current layout without the transient panels, for the per-mode memory and the workspace file. */
  public static function layoutSnapshot(app:EditorApp):DockWorkspaceSnapshot {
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
  public static function persistedWorkspace(app:EditorApp):DockWorkspaceSnapshot
    return (app.mode == EditorMode.Design
      || !app.modeSnapshots.exists(EditorMode.Design.id)) ? layoutSnapshot(app)
      : app.modeSnapshots.get(EditorMode.Design.id);

  public static function saveWorkspace(app:EditorApp):Void {
    try {
      final error = app.workspaceSaves.saveNow(persistedWorkspace(app));
      if (error != null) app.log("Workspace save failed: " + error);
    } catch (error:Exception) app.log("Workspace save failed: " + '$error');
  }

  public static function queueWorkspaceSave(app:EditorApp):Void {
    try app.workspaceSaves.schedule(persistedWorkspace(app));
    catch (error:Exception) app.log("Workspace save failed: " + '$error');
  }

  public static function resetWorkspace(app:EditorApp):Void {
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

  public static function applyTheme(app:EditorApp, theme:Theme):Void {
    app.appearance = EditorAppearance(theme);
    app.ui.setTheme(app.appearance.theme);
    app.invalidateView();
    app.hostContext?.requestFrame();
  }

  /** Copies the saved grid and lighting settings into the fields the viewport and toolbar read. */
  public static function readViewSettings(app:EditorApp):Void {
    final store = app.preferences.store;
    app.gridVisible = store.getBool(AppSettings.GRID_VISIBLE);
    app.cosmeticThreadsVisible = store.getBool(SceneDisplaySettings.COSMETIC_THREADS);
    app.simulationOverlaysVisible = store.getBool(SimulationEditorExtension.SIMULATION_OVERLAYS);
    app.collisionsVisible = store.getBool(SimulationEditorExtension.COLLISIONS_VISIBLE);
    app.collisionNearMillimetres = store.getFloat(SimulationEditorExtension.COLLISION_NEAR);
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
  public static function openSettings(app:EditorApp):Void {
    final settings = app.settingsPanel ?? SettingsPanelController(app.preferences.store, app.invalidateView);
    final shortcuts = app.shortcutsPanel ?? ShortcutsPanelController(app.shortcutBindings, app.invalidateView);
    app.setSettingsPanels(settings, shortcuts);
    app.chrome.closePopovers();
    app.invalidateView();
  }

  public static function showSettingsTab(app:EditorApp, tab:String):Void {
    if (tab != "general" && tab != "shortcuts") throw 'Unknown settings tab: $tab';
    app.setSettingsTab(tab);
    app.invalidateView();
  }

  public static function closeSettings(app:EditorApp):Void {
    final settings = app.settingsPanel;
    if (settings == null) return;
    settings.dispose();
    app.setSettingsPanels(null, null);
    app.invalidateView();
  }

  public static function startRename(app:EditorApp, id:String):Void {
    final item = app.scene.object(id);
    if (item == null || !app.canEditObjects()) return;
    app.chrome.renameId = id;
    app.chrome.renameValue = item.label;
    app.chrome.hierarchyMenuVisible = false;
    app.invalidateView();
  }

  public static function finishRename(app:EditorApp):Void {
    final id = app.chrome.renameId;
    if (id == null) return;
    try {
      app.scene.setName(id, app.chrome.renameValue);
      app.chrome.renameId = null;
      app.console.clearFailure();
      app.invalidateView();
    } catch (error:Exception) app.reportFailure("Rename failed: " + '$error');
  }
}

/** File-backed workspace dock layout persistence for `EditorApp`. */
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
