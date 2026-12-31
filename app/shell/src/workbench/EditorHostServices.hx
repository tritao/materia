package app.workbench;

import materia.project.LiveDisplay.LiveInputs;
import app.core.ui.SimulationShellBridge.SimulationShellBridgeSlot;
import app.core.ui.SimulationShellBridge;
import app.core.ui.ShellMission;
import app.core.project.ScriptedDocument;
import app.core.ui.SceneModelingSurface.SceneModelingSurfaces;
import app.EditorApp;
import app.chrome.ProjectBrowserPanel;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.ConfirmationDialogService;
import app.core.workbench.HostServices.DocumentTabsHostService;
import app.core.workbench.HostServices.DomainServicesHost;
import app.core.workbench.HostServices.HostConfirmationRequest;
import app.core.workbench.HostServices.InspectorHostService;
import app.core.workbench.HostServices.PanelHostService;
import app.core.workbench.HostServices.PlanToolService;
import app.core.workbench.HostServices.ProjectBrowserService;
import app.core.workbench.HostServices.ViewportHostService;
import app.project.TabSessionController;
import app.session.EditorHostRuntime;
import haxeon.platform.event.EventPump;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import materia.project.LiveDisplay.LiveJog;
import std.bytes.Bytes;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/**
 * Registers the editor shell's generic `WorkbenchHost.extensions` services and narrow domain bridges.
 * Domain host services and `SimulationPlaybackHost` are registered by their owning
 * `EditorExtension.onHostInit` hooks.
 */
class EditorHostServices {
  /** Called once by the editor's constructor, before any workbench registers its commands and panels. */
  public static function register(app:EditorApp):Void {
    final slots = app.extensions;
    app.simulation.install(app);
    final shell = ShellServices(app);
    slots.set<PanelHostService>(HostServices.PANELS, shell);
    slots.set<ProjectBrowserService>(HostServices.PROJECT_BROWSER, shell);
    slots.set<PlanToolService>(HostServices.PLAN_TOOL, shell);
    slots.set<ViewportHostService>(HostServices.VIEWPORT, shell);
    slots.set<InspectorHostService>(HostServices.INSPECTOR, shell);
    slots.set(HostServices.CATALOG, app.catalogBrowser);
    slots.set<ConfirmationDialogService>(HostServices.CONFIRMATION, ConfirmationDialogHost());
    slots.set<DocumentTabsHostService>(HostServices.TABS, TabServices(app));
    slots.set<DomainServicesHost>(HostServices.DOMAIN_SERVICES, DomainServicesRegistry());
    slots.set<SimulationShellBridge>(SimulationShellBridgeSlot.KEY, AppSimulationShellBridge(app));
  }
}

/** Exposes `EditorApp`'s shell callbacks to the runtime's host services. */
private class AppSimulationShellBridge implements SimulationShellBridge {
  public function new(final app:EditorApp) {}

  public function mission():ShellMission return app.missionController;
  public function isPartDocument():Bool return SceneModelingSurfaces.existing(app.scene)?.partDocument() != null;
  public function isDemoDocument():Bool return app.session.demoContent;
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void app.prepareSimulation(after);
  public function enterSimulationMode():Void app.enterSimulationMode();
  public function stopSimulation():Void app.stopSimulation();
  public function openGeometryPreview():Void app.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);
  public function scriptedDocument():Null<ScriptedDocument> return app.session.scriptOwnership;
  public function reloadScript():Void EditorHostRuntime.reloadScript(app);
  public function refreshScriptMaterialization(message:String):Void app.refreshScriptMaterialization(message);
  public function eventPump():Null<EventPump> return app.hostContext?.events;
  public function leaveSimulationMode():Void app.leaveSimulationMode();
  public function requestFrame():Void {
    app.hostContext?.requestFrame();
  }
  public function takeLiveDisplayNotices():Array<String> return app.scene.takeLiveDisplayNotices();
  public function hasLiveDisplays():Bool return app.scene.hasLiveDisplays();
  public function advanceLiveDisplays(controls:LiveInputs):Bool return app.scene.advanceLiveDisplays(controls);
  public function takeLiveJogs():Array<LiveJog> return app.scene.takeLiveJogs();
  public function applyLiveJogs(jogs:Array<LiveJog>):Void app.session.applyLiveJogs(jogs);
}

/** Panels, project browser, Escape routing, viewport gestures, and inspector state. */
private class ShellServices implements PanelHostService implements ProjectBrowserService implements PlanToolService implements ViewportHostService implements InspectorHostService {
  public function new(final app:EditorApp) {}

  public function openDrawingPanel(id:String):Void app.showDrawingPanel(id);

  public function buildProjectBrowser(context:BuildContext):Null<View> {
    final sections = app.activeDomain()?.projectSections(app.session, app.showDrawingPanel);
    return sections == null ? null
      : ProjectBrowserPanel.build(app.session.label(), sections, context.theme.tokens);
  }

  public function canLeavePlanTool():Bool return app.canLeavePlanTool();
  public function leavePlanTool():Void app.leavePlanTool();

  public function isViewportDragging():Bool return app.perspectiveViewport?.dragging() == true;
  public function cancelViewportPointPick():Void app.perspectiveViewport?.cancelPointPick();

  public function inspectorController(key:String):PropertyInspectorController return app.inspectorState(key);
  public function inspectorBuilt(inspector:PropertyInspector):Void app.sceneInspector = inspector;
}

/** The editor's document tabs, edit locks, and viewport point picking. */
private class TabServices implements DocumentTabsHostService {
  public function new(final app:EditorApp) {}

  public function requestNewSceneTab():Void TabSessionController.requestNewInTab(app);
  public function isEmptyUntitledTab():Bool return TabSessionController.isEmptyUntitledTab(app);
  public function hasOpenDocumentPath(path:String):Bool return app.tabs.hasOpenPath(path);
  public function openGeneratedArtifact(bytes:Bytes, path:String):Void
    TabSessionController.openGeneratedFrameArtifact(app, bytes, path);
  public function isDocumentSurfaceOpen(surface:Any):Bool
    return app.tabs.openTabs.any(tab -> app.simulation.presentsDocument(tab.session, surface));
  public function documentEditLock():Null<String> return EditorHostRuntime.extrusionDocumentLock(app);
  public function pendingDocumentReason():Null<String> return EditorHostRuntime.extrusionPendingReason(app);
  public function beginPointPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void, ?prompt:String):Void
    app.perspectiveViewport?.beginPointPick(prompt ?? "Pick a surface point (Esc cancels)", onPick, onCancel);
  public function cancelPointPick():Void app.perspectiveViewport?.cancelPointPick();
  public function eventPump():Null<EventPump> return app.hostContext?.events;
}

/** Collects generic modal confirmation providers registered by workbenches for the shell dialog layer. */
private class ConfirmationDialogHost implements ConfirmationDialogService {
  final providers:Array<{key:String, provider:() -> Null<HostConfirmationRequest>}> = [];

  public function new() {}

  public function registerProvider(key:String, escaping provider:() -> Null<HostConfirmationRequest>):Void {
    for (i in 0...providers.length) {
      if (providers[i].key == key) {
        providers[i] = {key: key, provider: provider};
        return;
      }
    }
    providers.push({key: key, provider: provider});
  }

  public function pendingConfirmation():Null<HostConfirmationRequest> {
    for (entry in providers) {
      final asked = entry.provider();
      if (asked != null) return asked;
    }
    return null;
  }
}

/** Collects typed domain `@:service` tables contributed by built-in workbenches for runtime desktop extensions. */
private class DomainServicesRegistry implements DomainServicesHost {
  final contributors:Array<{domain:String, build:() -> Array<ServiceMethodInfo>}> = [];
  var cachedMethods:Null<Array<ServiceMethodInfo>> = null;

  public function new() {}

  public function registerDomain(domain:String, escaping build:() -> Array<ServiceMethodInfo>):Void {
    final key = domain.trim();
    if (key.isEmpty()) return;
    cachedMethods = null;
    for (i in 0...contributors.length) {
      if (contributors[i].domain == key) {
        contributors[i] = {domain: key, build: build};
        return;
      }
    }
    contributors.push({domain: key, build: build});
  }

  public function methods():Array<ServiceMethodInfo> {
    final cached = cachedMethods;
    if (cached != null) return cached;
    final out:Array<ServiceMethodInfo> = [];
    for (entry in contributors) {
      for (method in entry.build()) out.push(method);
    }
    cachedMethods = out;
    return out;
  }

  public function domains():Array<String> return [for (entry in contributors) entry.domain];
}
