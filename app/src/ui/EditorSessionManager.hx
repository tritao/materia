package app.ui;

import app.Main.ReferenceEditorApp;
import app.editor.HierarchyPanel;
import app.editor.InspectorPanel;
import app.editor.chrome.ExampleCatalog;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.editor.chrome.ProjectBrowserPanel;
import app.editor.chrome.ProjectVariantView;
import app.editor.chrome.StartPanel;
import app.editor.commands.EditorDocumentCommands;
import app.editor.commands.SceneObjectCommands;
import app.editor.commands.SceneViewCommands;
import app.project.DesignProject;
import app.project.DesignProject.DesignSelection;
import app.project.DesignProject.ProjectStart;
import app.project.ExampleLoadController;
import app.project.ProjectDocumentSession;
import app.project.ProjectVariantController;
import app.project.SceneDocumentController;
import app.project.SceneFileDialogs;
import app.simulation.MachineControlModel;
import app.simulation.MissionController;
import app.simulation.SimulationSessionController;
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
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** Multi-tab document/project lifecycle, background jobs, workspace panels, commands, and modes for `ReferenceEditorApp`. */
class EditorSessionManager {
  public static function makeTab(app:ReferenceEditorApp,
      tabSession:ProjectDocumentSession):app.editor.chrome.DocumentTabBar.DocumentTab {
    final number = app.nextTabId++;
    final tabId = "tab-" + number;
    final untitledLabel = "Untitled " + number;
    var tabDocuments = new SceneDocumentController(tabSession, (save, path, complete) -> {
      var chooser = app.files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, app.documentChanged, app.commitActiveDrag, app.cancelActiveDrag);
    #if !wasm
    if (app.files != null) tabDocuments.confirmUnsaved = app.files.confirmUnsaved;
    #end
    var tabVariants = new ProjectVariantController(tabSession,
      app.simulation, tabDocuments.requestRun, app.invalidateView, () -> {
        app.documentChanged();
        app.commands.execute("scene.fit-all");
      }, () -> tabDocuments.blocked() || app.kinematicPreview != null, () -> app.hostContext?.events);
    var tabMission = new MissionController(tabSession, app.simulation, app.invalidateView, id -> {
      app.scene.selectTreeKey(tabSession.assemblySceneId(id));
      app.invalidateView();
    });
    tabDocuments.busy = () -> app.startLoading != null
      || tabVariants.isLoading() || app.simulationBusy();
    tabSession.onPartSaved = app.refreshDependentAssemblies;
    tabDocuments.openDesignProject = app.openProjectRoot;
    tabDocuments.openInBackground = app.openAcceptedInBackground;
    tabDocuments.opened = app.showDocument;
    tabDocuments.saved = app.captureThumbnail;
    return {
      id: tabId,
      untitledLabel: untitledLabel,
      session: tabSession,
      documents: tabDocuments,
      projectVariants: tabVariants,
      missionController: tabMission
    };
  }

  public static function isEmptyUntitledTab(app:ReferenceEditorApp):Bool
    return app.session.path == null && app.session.projectReference == null && !app.session.isDirty()
      && !app.domains.exists(d -> d.hasOpenDocument(app.session)) && app.scene.records().length == 0;

  /** New: reuses an empty untitled tab, and otherwise opens another one, so no document is replaced. */
  public static function requestNewInTab(app:ReferenceEditorApp):Void {
    if (isEmptyUntitledTab(app)) app.documents.requestNew();
    else openNewTab(app);
  }

  /** New part: like New, it never replaces a document. */
  public static function requestNewPartInTab(app:ReferenceEditorApp):Void {
    if (app.documents.blocked()) return;
    if (!isEmptyUntitledTab(app)) addTab(app);
    app.documents.requestNewPart();
  }

  /** Runs an action that installs a document, in the tab New would use. */
  public static function requestRunInTab(app:ReferenceEditorApp, action:() -> Void):Void {
    if (app.documents.blocked()) return;
    if (!isEmptyUntitledTab(app)) addTab(app);
    app.documents.requestRun(action);
  }

  /** Brings the document that was just opened in front of the Start page, keeping the panel its domain chose. */
  public static function showDocument(app:ReferenceEditorApp):Void {
    final chosen = app.activeDomain() == null ? null : app.workspace.activePanelId;
    app.workspace.activate("perspective");
    if (chosen != null && !ReferenceEditorApp.TRANSIENT_PANELS.contains(chosen)) app.workspace.activate(chosen);
    app.invalidateView();
  }

  /** Pictures the active document for its recent-files card. The document is already saved, so a failure is only logged. */
  public static function captureThumbnail(app:ReferenceEditorApp):Void {
    final path = app.recentPath();
    if (path == null) return;
    // Saving can refresh the assembly, which disposes the scene that the viewport shows.
    if (app.sceneGeneration != app.session.generation) documentChanged(app);
    try app.thumbnails.captureAndSave(path, app.perspectiveViewport) catch (failure:Exception)
      app.log('No thumbnail for this save: $failure');
  }

  public static function requestOpenInTab(app:ReferenceEditorApp):Void {
    var chooser = app.files;
    if (isEmptyUntitledTab(app) || chooser == null) {
      app.documents.requestOpen();
      return;
    }
    chooser.choose(false, app.session.path, (chosen, err) -> {
      if (err != null) {
        app.reportFailure("Open failed: " + err);
        return;
      }
      if (chosen == null || chosen == "") return;
      openPathInNewTab(app, chosen);
    });
  }

  public static function openPathInNewTab(app:ReferenceEditorApp, path:String):Void {
    if (app.documents.blocked()) return;
    for (i in 0...app.openTabs.length) {
      if (app.openTabs[i].session.path == path) {
        switchTab(app, i);
        showDocument(app);
        return;
      }
    }
    if (isEmptyUntitledTab(app)) app.documents.requestOpenPath(path);
    else app.documents.requestOpenBeside(path, load -> installInNewTab(app, load));
  }

  /** Adds a tab for a document only once it has loaded, so a declined or failed Open leaves the tabs as they were. */
  public static function installInNewTab(app:ReferenceEditorApp, load:(ProjectDocumentSession) -> Void):Void {
    final target = app.createSession();
    try load(target) catch (failure:Exception) {
      target.dispose();
      throw failure;
    }
    target.beforeReplace = () -> SimulationSessionController.clear(app);
    app.openTabs.push(makeTab(app, target));
    activateTab(app, app.openTabs.length - 1);
  }

  public static function requestNewProject(app:ReferenceEditorApp):Void {
    final chooser = app.files;
    if (chooser == null || app.documents.blocked() || app.simulation.isActive()) return;
    final current = app.session;
    final dialogs:SceneFileDialogs = chooser;
    dialogs.chooseImport("Choose the startup HXON building, assembly or part", (design, error) -> {
      if (current != app.session || app.documents.blocked() || app.simulation.isActive()) return;
      if (error != null) {
        app.documents.fail(error);
        return;
      }
      if (design == null) return;
      final file = std.fs.Path.of(design);
      dialogs.chooseProjectDestination(file, (destination, failure) -> {
        if (current != app.session || app.documents.blocked() || app.simulation.isActive()) return;
        if (failure != null) {
          app.documents.fail(failure);
          return;
        }
        if (destination != null) createProject(app, destination, Existing(file));
      });
    });
  }

  public static function requestProjectTemplate(app:ReferenceEditorApp,
      kind:projectkit.authoring.ProjectModel.DocumentKind, name:String):Void {
    final chooser = app.files;
    if (chooser == null || app.documents.blocked() || app.simulation.isActive()) return;
    final current = app.session;
    chooser.chooseExport("Create project and startup design", name + ".project.hxon", (destination, failure) -> {
      if (current != app.session || app.documents.blocked() || app.simulation.isActive()) return;
      if (failure != null) app.documents.fail(failure);
      else if (destination != null) createProject(app, destination, Template(kind));
    });
  }

  public static function createProject(app:ReferenceEditorApp,
      destination:std.fs.Path, start:ProjectStart):Void {
    try {
      final selection = DesignProject.create(destination, start);
      openProjectRoot(app, selection);
      if (app.session.designProject == selection.project) app.workspace.close("start");
    } catch (failure:Exception) {
      app.documents.fail(failure);
    }
    app.invalidateView();
  }

  public static function refreshDependentAssemblies(app:ReferenceEditorApp, saved:String):Void {
    for (tab in app.openTabs) {
      final warning = tab.session.refreshSavedPart(saved);
      if (warning != null) app.log(warning);
    }
    app.invalidateView();
  }

  /** Undo and redo can return an assembly to its saved state, where a postponed refresh can go ahead. */
  public static function retryPendingRefresh(app:ReferenceEditorApp):Void {
    _ = app.session.retryRefresh();
    if (app.sceneGeneration != app.session.generation) documentChanged(app);
  }

  public static function openProjectRoot(app:ReferenceEditorApp, selection:DesignSelection):Void {
    final project = selection.project;
    openProjectLink(app, project, selection.item.link, selection);
    if (app.session.designProject != project) return;
    // Keep other tabs on the same manifest revision, even if a link was removed.
    for (tab in app.openTabs) {
      if (tab.session.designProject?.path == project.path && tab.session != app.session)
        tab.session.attachProject(project);
    }
  }

  public static function editProject(app:ReferenceEditorApp,
      project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      change:projectkit.authoring.ProjectEdit):Void {
    if (app.documents.blocked() || app.simulation.isActive() || app.session.designProject != project
      || app.session.path != project.location(link)) {
      return;
    }
    try {
      final created = project.edit(change);
      app.projectLinkEditor.reset();
      for (tab in app.openTabs) {
        if (tab.session.designProject == project) tab.session.attachProject(project);
      }
      if (created != null) openProjectLink(app, project, created.item.link, created);
      else if (app.session.designProject == null) app.syncDomainLayout();
    } catch (failure:Exception) {
      app.documents.fail(failure);
    }
    app.invalidateView();
  }

  public static function openProjectLink(app:ReferenceEditorApp,
      project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      ?root:DesignSelection):Void {
    if (app.documents.blocked() || app.simulation.isActive()) return;
    final path = project.location(link);
    for (i in 0...app.openTabs.length) {
      final existing = app.openTabs[i].session;
      if (existing.path != path) continue;
      // The same assembly file can resolve its part IDs differently in another manifest.
      final mechanical = existing.mechanical;
      if (mechanical != null && existing.designProject?.path != project.path
        && mechanical.current.source.usesProjectDocuments()) {
        continue;
      }
      existing.attachProject(project);
      if (i != app.activeTabIndex) {
        activateTab(app, i);
      }
      else {
        app.syncDomainLayout();
        app.invalidateView();
      }
      return;
    }
    final reuse = isEmptyUntitledTab(app);
    final target = reuse ? app.session : app.createSession();
    try {
      target.openLinked(root ?? project.read(link.id));
    } catch (failure:Exception) {
      if (!reuse) target.dispose();
      app.documents.fail(failure);
      return;
    }
    if (reuse) {
      documentChanged(app);
      app.invalidateView();
    } else {
      target.beforeReplace = () -> SimulationSessionController.clear(app);
      app.openTabs.push(makeTab(app, target));
      activateTab(app, app.openTabs.length - 1);
    }
  }

  public static function cycleTab(app:ReferenceEditorApp, delta:Int):Void {
    if (app.openTabs.length <= 1 || app.documents.blocked()) return;
    var next = (app.activeTabIndex + delta) % app.openTabs.length;
    if (next < 0) next += app.openTabs.length;
    requestTab(app, next);
  }

  /** Switches tabs for the user, who is asked first when that would discard a simulation. */
  public static function requestTab(app:ReferenceEditorApp, index:Int):Void {
    if (index == app.activeTabIndex || index < 0 || index >= app.openTabs.length || app.documents.blocked()) return;
    if (!app.simulation.isActive()) {
      switchTab(app, index);
      return;
    }
    app.pendingTab = app.openTabs[index].id;
    app.invalidateView();
  }

  /** Answers the question `requestTab` asked. */
  public static function resolvePendingTab(app:ReferenceEditorApp, switching:Bool):Void {
    var id = app.pendingTab;
    app.pendingTab = null;
    if (switching) {
      for (i in 0...app.openTabs.length) {
        if (app.openTabs[i].id == id) {
          switchTab(app, i);
          break;
        }
      }
    }
    app.invalidateView();
  }

  public static function activateTab(app:ReferenceEditorApp, index:Int):Void {
    if (index < 0 || index >= app.openTabs.length) return;
    app.pendingTab = null;
    if (app.simulation.isActive() || app.kinematicPreview != null) {
      app.closeGeometryPreview();
      SimulationSessionController.clear(app);
      app.log("Simulation stopped");
      app.modeBeforePlay = null;
      switchMode(app, EditorMode.Design);
    }
    app.cancelActiveDrag();
    app.projectLinkEditor.reset();
    app.activeTabIndex = index;
    var tab = app.openTabs[index];
    app.session = tab.session;
    app.documents = tab.documents;
    app.projectVariants = tab.projectVariants;
    app.missionController = tab.missionController;
    app.sceneGeneration = -1;
    app.tabRevision++;
    documentChanged(app);
    app.invalidateView();
  }

  public static function switchTab(app:ReferenceEditorApp, index:Int):Void {
    if (index == app.activeTabIndex || index < 0 || index >= app.openTabs.length) return;
    if (app.documents.blocked()) return;
    activateTab(app, index);
  }

  public static function openNewTab(app:ReferenceEditorApp):Void {
    if (app.documents.blocked()) return;
    addTab(app);
    showDocument(app);
  }

  /** Adds an empty tab and switches to it, leaving the panels as they are until it has its document. */
  public static function addTab(app:ReferenceEditorApp):Void {
    var nextSession = app.createSession();
    nextSession.beforeReplace = () -> SimulationSessionController.clear(app);
    var tab = makeTab(app, nextSession);
    app.openTabs.push(tab);
    activateTab(app, app.openTabs.length - 1);
  }

  public static function closeTab(app:ReferenceEditorApp, index:Int):Void {
    if (index < 0 || index >= app.openTabs.length || app.documents.blocked()) return;
    if (app.openTabs.length == 1 && isEmptyUntitledTab(app)) {
      ExampleLoadController.showStartPage(app);
      return;
    }
    var tab = app.openTabs[index];
    if (tab.session.isDirty()) {
      if (index != app.activeTabIndex) activateTab(app, index);
      app.documents.requestRun(() -> removeTab(app, tab.id));
    } else {
      removeTab(app, tab.id);
    }
  }

  public static function removeTab(app:ReferenceEditorApp, tabId:String):Void {
    var idx = -1;
    for (i in 0...app.openTabs.length) {
      if (app.openTabs[i].id == tabId) {
        idx = i;
        break;
      }
    }
    if (idx < 0) return;
    // The editor always has a document: an empty one takes the place of the last, behind the Start page.
    final last = app.openTabs.length == 1;
    if (last) addTab(app);
    var removed = app.openTabs.splice(idx, 1)[0];
    removed.projectVariants.cancel();

    if (idx == app.activeTabIndex) {
      var nextIdx = idx >= app.openTabs.length ? app.openTabs.length - 1 : idx;
      activateTab(app, nextIdx);
    } else {
      if (idx < app.activeTabIndex) app.activeTabIndex--;
      app.tabRevision++;
      app.invalidateView();
    }
    SimulationSessionController.finishStop(app);
    removed.session.dispose();
    if (last) ExampleLoadController.showStartPage(app);
  }

  // Check all dirty documents before closing the window. A cancelled prompt
  // leaves every tab open and keeps the document under review active.
  public static function confirmCloseTabs(app:ReferenceEditorApp, start:Int, close:() -> Void):Void {
    for (index in start...app.openTabs.length) {
      if (app.openTabs[index].session.isDirty()) {
        if (app.activeTabIndex != index) activateTab(app, index);
        app.documents.requestClose(() -> confirmCloseTabs(app, index + 1, close));
        return;
      }
    }
    close();
  }

  /** Whether `ExampleCatalog.begin` installs the example itself, instead of returning a job that prepares it. */
  public static function opensAtOnce(entry:ExampleEntry):Bool {
    #if wasm
    return false;
    #else
    return switch (entry.kind) {
      case Project(_): false;
      default: true;
    };
    #end
  }

  /**
   * Installs the queued document once it is ready. One that wants a tab of its own reuses an empty untitled tab, or
   * adds one that goes away again when installing fails.
   */
  public static function installQueued(app:ReferenceEditorApp, install:() -> Void):Void {
    if (!app.startInOwnTab || isEmptyUntitledTab(app)) {
      install();
      return;
    }
    final previous = app.activeTabIndex;
    addTab(app);
    final added = app.openTabs[app.activeTabIndex].id;
    try install() catch (failure:Exception) {
      removeTab(app, added);
      if (app.activeTabIndex != previous) activateTab(app, previous);
      throw failure;
    }
  }

  public static function createWorkspaceModel():DockWorkspaceModel {
    var result = new DockWorkspaceModel();
    result.register(new DockPanelDescriptor("start", "Start", true, true, IconName.Grid));
    result.register(new DockPanelDescriptor("design-documents", "Documents", true, true, IconName.Hierarchy));
    result.register(new DockPanelDescriptor("hierarchy", "Hierarchy", false, true, IconName.Hierarchy));
    result.register(new DockPanelDescriptor("perspective", "3D", false, true, IconName.Cube));
    result.register(new DockPanelDescriptor("inspector", "Inspector", false, true, IconName.Sliders));
    result.register(new DockPanelDescriptor("console", "Console", true, true, IconName.Terminal));
    result.register(new DockPanelDescriptor("project", "Project", true, true, IconName.Activity));
    BuiltinWorkbenches.standard().registerPanelDescriptors(result);
    result.setDefaultLayout(EditorWorkspaceLayout.defaultLayout());
    return result;
  }

  public static function buildWorkspacePanelContents(app:ReferenceEditorApp):Array<DockPanelContent> {
    return [DockPanelContent.observing("design-documents", context -> {
      final project = app.session.designProject;
      if (project == null) return new Text("No document project open");
      final current:DesignProject = project;
      return ProjectBrowserPanel.documents(current, app.session.path,
        link -> openProjectLink(app, current, link),
        link -> app.projectLinkEditor.build(current, link, app.files,
        change -> editProject(app, current, link, change)),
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
    var style = ReferenceEditorApp.fillStyle();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.background = app.appearance.theme.tokens.surface;
    var rows:Array<Keyed> = [];
    var stale = app.session.staleEdits();
    if (stale.length > 0) {
      rows.push(new Keyed("stale-heading", new Text("Stale project edits: " + stale.length)));
      for (index in 0...stale.length) rows.push(new Keyed("stale:" + index, new Text(stale[index])));
      rows.push(new Keyed("stale-discard",
        app.sceneAction("editor.discard-stale-edits", "Discard stale edits", IconName.Trash)));
    }
    var logStyle = ReferenceEditorApp.fillStyle();
    logStyle.padding = new Insets(4.0, 2.0, 4.0, 2.0);
    logStyle.background = app.appearance.theme.tokens.surface;
    var logView = new TextField(style: logStyle, label: "Console output",
      textColor: app.appearance.theme.tokens.textPrimary, multiline: true, document: app.consoleDocument,
      readOnly: true,
      followTail: true, classes: [EditorStyles.ConsoleLog]);
    var copyAll = new CommandButton("console.copy-all", app.commands, displayLabel: "Copy all",
      leadingIcon: IconName.Copy,
      classes: [EditorStyles.ToolbarButton]);
    var headerStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 8.0
    };
    rows.unshift(new Keyed("header",
      new Row([
        new Keyed("heading", app.sectionHeading("CONSOLE")),
        new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        new Keyed("copy-all", copyAll)
      ],
      headerStyle)));
    rows.push(new Keyed("log", logView));
    return new Column(rows, style);
  }

  public static function openInspectionCamera(app:ReferenceEditorApp):Void {
    if (app.mode != EditorMode.Simulate) return;
    app.inspectionCameraRequested = false;
    app.inspectionCamera.showDocked();
    if (!app.workspace.isOpen("inspection-camera")) {
      var target = app.workspace.isOpen("inspector")
        ? "inspector" : app.workspace.isOpen("sensors") ? "sensors" : "perspective";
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
      var panel = entry.panel;
      app.commands.register(new Command("workspace.show." + entry.name,
        "Show " + (app.workspace.get(panel)?.title ?? panel),
        () -> {
          EditorWorkspaceLayout.showPanel(app.workspace, panel);
          app.invalidateView();
        }, null, null, () -> app.workspace.isOpen(panel)));
    }
    SceneObjectCommands.install(app);
    EditorDocumentCommands.install(app);
    for (domain in app.domains) domain.registerCommands(app.commands, app);
    app.commands.register(new Command("workspace.save", "Save workspace", () -> {
      app.saveWorkspace();
      app.log("Workspace saved");
    }));
    app.commands.register(new Command("editor.toggle-dark-theme", "Toggle dark theme", () -> {
      var dark = !app.appearance.dark;
      app.preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(dark ? "dark" : "light"));
      // Also apply directly: a --dark launch can differ from the saved scheme, so the set may not change it.
      app.applyTheme(dark ? Theme.dark() : Theme.light());
    }, null, null, () -> app.appearance.dark));
    var openPalette = new Command("editor.command-palette", "Open command palette", () -> {
      app.paletteVisible = true;
      app.contextMenuVisible = false;
      app.invalidateView();
    }, new Shortcut(UiKey.K, UiModifier.Control), () -> !app.documents.blocked());
    openPalette.addShortcut(new Shortcut(UiKey.P, UiModifier.Control));
    app.commands.register(openPalette);
    app.commands.register(new Command("editor.settings",
      "Editor Settings...",
      app.openSettings,
      new Shortcut(UiKey.Comma, UiModifier.Control),
      () -> !app.documents.blocked()));
    SceneViewCommands.install(app);
    app.commands.register(new Command("editor.new-tab", "New document tab", app.openNewTab,
      new Shortcut(UiKey.T, UiModifier.Control), () -> !app.documents.blocked()));
    app.commands.register(new Command("editor.close-tab", "Close document tab", () -> closeTab(app, app.activeTabIndex),
      new Shortcut(UiKey.W, UiModifier.Control), () -> !app.documents.blocked()));
    app.commands.register(new Command("editor.next-tab", "Next document tab", () -> cycleTab(app, 1),
      new Shortcut(UiKey.Tab, UiModifier.Control), () -> app.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(new Command("editor.prev-tab", "Previous document tab", () -> cycleTab(app, -1),
      new Shortcut(UiKey.Tab, UiModifier.Control | UiModifier.Shift),
      () -> app.openTabs.length > 1 && !app.documents.blocked()));
    app.commands.register(new Command("start.show", "Show Start page", app.showStartPage));
    app.commands.register(new Command("console.copy-all", "Copy console output", () -> {
      app.ui.clipboard.writeText(app.consoleDocument.text);
      app.log("Console output copied");
    }));
    for (candidate in EditorMode.all()) {
      var target = candidate;
      app.commands.register(new Command("editor.mode." + target.id,
        target.label + " mode",
        () -> switchMode(app, target),
        new Shortcut(target == EditorMode.Design ? UiKey.Value1 : UiKey.Value2, UiModifier.Control),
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
      var ownership = app.session.scriptOwnership;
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
      app.treeModel = new EditorSceneTree(app.scene, app.session.projectAssemblyDefinition,
        app.domains.find(d -> d.isActive(app.session))?.hierarchyProvider(app.session));
      app.treeModel.canChangeVisibility = () -> !app.documents.blocked();
      app.treeModel.onVisibilityChanged = () -> {
        app.invalidateView();
      };
      app.treeModel.setFilter(app.hierarchySearch);
      app.inspectionCamera.dispose();
      app.perspectiveViewport?.dispose();
      var nextViewport = app.hostContext == null ? null : new EditorPerspectiveViewport("scene-perspective",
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
    var saved = app.modeSnapshots.get(next.id);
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
    var previous = app.modeBeforePlay;
    app.modeBeforePlay = null;
    if (previous == null || app.mode != EditorMode.Simulate) return;
    switchMode(app, previous);
    // The restored layout keeps whichever tab was in front when the mode was left, which can be the Start
    // page if simulation began there. After a simulation the model is what should be showing.
    if (app.perspectiveViewport != null) app.workspace.activate("perspective");
  }
}
