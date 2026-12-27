package app.project;

import app.core.project.SceneFileDialogs;

import app.Main.ReferenceEditorApp;
import app.core.ui.EditorMode;
import app.editor.chrome.DocumentTabBar.DocumentTab;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.project.DesignProject.DesignSelection;
import app.project.DesignProject.ProjectStart;
import app.simulation.SimulationSessionController;
import app.ui.EditorSessionManager;
import app.workbench.DocumentDomain.WorkbenchDomains;
import machinekit.ui.MissionController;
import projectkit.authoring.ProjectEdit;
import projectkit.authoring.ProjectModel.DocumentKind;
import projectkit.authoring.ProjectModel.ProjectLink;
import std.fs.Path;

/** Multi-tab document/project lifecycle, tab switching, and design-project link management for `ReferenceEditorApp`. */
class TabSessionController {
  public static function makeTab(app:ReferenceEditorApp, tabSession:ProjectDocumentSession):DocumentTab {
    final number = app.nextTabId++;
    final tabId = "tab-" + number;
    final untitledLabel = "Untitled " + number;
    final tabDocuments = SceneDocumentController(tabSession, (save, path, complete) -> {
      final chooser = app.files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, app.documentChanged, app.commitActiveDrag, app.cancelActiveDrag);
    #if !wasm
    if (app.files != null) tabDocuments.confirmUnsaved = app.files.confirmUnsaved;
    #end
    final tabVariants = ProjectVariantController(tabSession, app.simulation, tabDocuments.requestRun,
      app.invalidateView, () -> {
        app.documentChanged();
        app.commands.execute("scene.fit-all");
      }, () -> tabDocuments.blocked() || app.kinematicPreview != null, () -> app.hostContext?.events);
    final tabMission = MissionController(tabSession, app.simulation, app.invalidateView, id -> {
      app.scene.selectTreeKey(tabSession.assemblySceneId(id));
      app.invalidateView();
    });
    tabDocuments.busy = () -> app.startLoading != null
      || tabVariants.isLoading() || app.simulationBusy();
    tabSession.onPartSaved = saved -> refreshDependentAssemblies(app, saved);
    tabDocuments.openDesignProject = selection -> openProjectRoot(app, selection);
    tabDocuments.openInBackground = app.openAcceptedInBackground;
    tabDocuments.opened = () -> showDocument(app);
    tabDocuments.saved = () -> captureThumbnail(app);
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
      && !WorkbenchDomains.hasOpenDocument(app.session)
      && app.scene.records().length == 0;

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
    if (chosen != null && !EditorSessionManager.TRANSIENT_PANELS.contains(chosen)) app.workspace.activate(chosen);
    app.invalidateView();
  }

  /** Pictures the active document for its recent-files card. The document is already saved, so a failure is only logged. */
  public static function captureThumbnail(app:ReferenceEditorApp):Void {
    final path = app.recentPath();
    if (path == null) return;
    // Saving can refresh the assembly, which disposes the scene that the viewport shows.
    if (app.sceneGeneration != app.session.generation) EditorSessionManager.documentChanged(app);
    try app.thumbnails.captureAndSave(path, app.perspectiveViewport) catch (failure:Exception)
      app.log('No thumbnail for this save: $failure');
  }

  public static function requestOpenInTab(app:ReferenceEditorApp):Void {
    final chooser = app.files;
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
      final file = Path.of(design);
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

  public static function requestProjectTemplate(app:ReferenceEditorApp, kind:DocumentKind, name:String):Void {
    final chooser = app.files;
    if (chooser == null || app.documents.blocked() || app.simulation.isActive()) return;
    final current = app.session;
    chooser.chooseExport("Create project and startup design", name + ".project.hxon", (destination, failure) -> {
      if (current != app.session || app.documents.blocked() || app.simulation.isActive()) return;
      if (failure != null) app.documents.fail(failure);
      else if (destination != null) createProject(app, destination, Template(kind));
    });
  }

  public static function createProject(app:ReferenceEditorApp, destination:Path, start:ProjectStart):Void {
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
    if (app.sceneGeneration != app.session.generation) EditorSessionManager.documentChanged(app);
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

  public static function editProject(app:ReferenceEditorApp, project:DesignProject, link:ProjectLink,
      change:ProjectEdit):Void {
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

  public static function openProjectLink(app:ReferenceEditorApp, project:DesignProject, link:ProjectLink,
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
      } else {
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
      EditorSessionManager.documentChanged(app);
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
    final id = app.pendingTab;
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
      EditorSessionManager.switchMode(app, EditorMode.Design);
    }
    app.cancelActiveDrag();
    app.projectLinkEditor.reset();
    app.activeTabIndex = index;
    final tab = app.openTabs[index];
    app.session = tab.session;
    app.documents = tab.documents;
    app.projectVariants = tab.projectVariants;
    app.missionController = tab.missionController;
    app.sceneGeneration = -1;
    app.tabRevision++;
    EditorSessionManager.documentChanged(app);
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
    final nextSession = app.createSession();
    nextSession.beforeReplace = () -> SimulationSessionController.clear(app);
    final tab = makeTab(app, nextSession);
    app.openTabs.push(tab);
    activateTab(app, app.openTabs.length - 1);
  }

  public static function closeTab(app:ReferenceEditorApp, index:Int):Void {
    if (index < 0 || index >= app.openTabs.length || app.documents.blocked()) return;
    if (app.openTabs.length == 1 && isEmptyUntitledTab(app)) {
      ExampleLoadController.showStartPage(app);
      return;
    }
    final tab = app.openTabs[index];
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
    final removed = app.openTabs.splice(idx, 1)[0];
    removed.projectVariants.cancel();

    if (idx == app.activeTabIndex) {
      final nextIdx = idx >= app.openTabs.length ? app.openTabs.length - 1 : idx;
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
}
