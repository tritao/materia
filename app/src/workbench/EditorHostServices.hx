package app.workbench;

import app.EditorApp;
import app.chrome.ProjectBrowserPanel;
import app.core.ui.SceneSurface;
import app.core.ui.SimulationPlaybackHost;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.ConfirmationDialogService;
import app.core.workbench.HostServices.DocumentTabsHostService;
import app.core.workbench.HostServices.HostConfirmationRequest;
import app.core.workbench.HostServices.InspectorHostService;
import app.core.workbench.HostServices.PanelHostService;
import app.core.workbench.HostServices.PlanToolService;
import app.core.workbench.HostServices.ProjectBrowserService;
import app.core.workbench.HostServices.ViewportHostService;
import app.core.workbench.Workbench.WorkbenchHost;
import app.project.TabSessionController;
import app.session.EditorHostRuntime;
import haxeon.platform.event.EventPump;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import materia.cad.ui.SceneCadAdapter;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.ApplicationSimulation;
import materia.sim.ui.EditorSimulationHostService.SimulationShellBridge;
import materia.sim.ui.EditorSimulationHostService.SimulationShellBridgeSlot;
import materia.sim.ui.LiveControls;
import materia.sim.ui.MissionController;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationEditorExtension;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostState;
import materia.sim.ui.SimulationPlaybackAdapter;
import materia.sim.ui.SimulationSessionController.SimulationSessionHost;
import std.bytes.Bytes;

/**
 * Registers the editor shell's generic `WorkbenchHost.extensions` services and narrow domain bridges.
 * Domain host services (`CadHostService`, `BlueprintHostService`, `SimulationHostService`,
 * `SimulationTransportHost`) are registered by their owning `EditorExtension.onHostInit` hooks.
 */
class EditorHostServices {
  /** Creates the default `ApplicationSimulation` without touching `app` (safe before `EditorApp` finishes field init). */
  public static function createSimulation(plugins:app.core.workbench.EditorPluginBundle,
      backgroundPacing:Bool):ApplicationSimulation {
    final simulation = SimulationEditorExtension.createSimulation(plugins);
    simulation.backgroundPacing = backgroundPacing;
    return simulation;
  }

  /** Creates the simulation playback host for `app` and registers all simulation runtime slots before panels initialize. */
  public static function attachSimulation(app:EditorApp,
      simulation:ApplicationSimulation):SimulationPlaybackHost {
    final state = SimulationHostState();
    final sessionHost = AppSimulationSessionHost(app, simulation, state);
    final adapter = SimulationPlaybackAdapter(simulation, state, sessionHost);
    final slots = app.extensions;
    slots.set<ApplicationSimulation>(SimulationHostServices.RUNTIME, simulation);
    slots.set<SimulationHostState>(SimulationHostServices.STATE, state);
    slots.set<SimulationPlaybackHost>(HostServices.PLAYBACK, adapter);
    return adapter;
  }

  /** Creates a `MissionController` bound to an existing `ApplicationSimulation` and CNC job capability. */
  public static function createMissionControllerFor(simulation:ApplicationSimulation,
      session:app.project.ProjectDocumentSession,
      escaping invalidate:() -> Void,
      escaping onSelect:(String) -> Void):MissionController
    return MissionController(session.surfaces.machine, simulation, invalidate, onSelect,
      materia.machine.ui.ProcessJobCapabilities.CncJobCapability.of);

  /** Creates a `MissionController` bound to the host's simulation runtime and CNC job capability. */
  public static function createMissionController(app:EditorApp,
      session:app.project.ProjectDocumentSession,
      escaping invalidate:() -> Void,
      escaping onSelect:(String) -> Void):MissionController
    return createMissionControllerFor(ApplicationSimulation.of(app), session, invalidate, onSelect);

  /** Called once by the editor's constructor, before any workbench registers its commands and panels. */
  public static function register(app:EditorApp):Void {
    final slots = app.extensions;
    final shell = ShellServices(app);
    slots.set<PanelHostService>(HostServices.PANELS, shell);
    slots.set<ProjectBrowserService>(HostServices.PROJECT_BROWSER, shell);
    slots.set<PlanToolService>(HostServices.PLAN_TOOL, shell);
    slots.set<ViewportHostService>(HostServices.VIEWPORT, shell);
    slots.set<InspectorHostService>(HostServices.INSPECTOR, shell);
    slots.set(HostServices.CATALOG, app.catalogBrowser);
    slots.set<ConfirmationDialogService>(HostServices.CONFIRMATION, ConfirmationDialogHost());
    slots.set<DocumentTabsHostService>(HostServices.TABS, TabServices(app));
    slots.set<SimulationShellBridge>(SimulationShellBridgeSlot.KEY, AppSimulationShellBridge(app));
  }
}

/** Exposes `EditorApp`'s narrow runtime surfaces to `materia.sim.ui.SimulationSessionController`. */
private class AppSimulationSessionHost implements SimulationSessionHost {
  public function new(final app:EditorApp,
      final runtime:ApplicationSimulation,
      final state:SimulationHostState) {}

  public function workbenchHost():WorkbenchHost return app;
  @:borrowed public function simulationRuntime():ApplicationSimulation return runtime;
  public function simulationState():SimulationHostState return state;
  public function sensorConfiguration():SensorConfiguration return SensorConfiguration.of(app.session);
  public function simulationScene():SimulationSceneHost return app.scene.simulated;
  public function simulationProject():SimulationProjectHost return app.session.surfaces.simulation;
  public function sceneSurface():SceneSurface return app.scene;
  public function documentGeneration():Int return app.session.generation;
  public function eventPump():Null<EventPump> return app.hostContext?.events;
  public function leaveSimulationMode():Void app.leaveSimulationMode();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);
  public function log(message:String):Void app.log(message);
  public function reportFailure(message:String):Void app.reportFailure(message);
  public function clearFailure():Void app.console.clearFailure();
  public function invalidateView():Void app.invalidateView();
  public function requestFrame():Void {
    app.hostContext?.requestFrame();
  }
  public function missionFailure():Null<String> return app.missionController.status()?.progress?.failure;
  public function updateWorkbenchFrame():Void app.session.workbenches().updateFrame(app);
}

/** Exposes `EditorApp`'s shell callbacks to `materia.sim.ui.EditorSimulationHostService`. */
private class AppSimulationShellBridge implements SimulationShellBridge {
  public function new(final app:EditorApp) {}

  public function machineDocument():MachineDocumentSurface return app.session.surfaces.machine;
  public function missionController():MissionController return app.missionController;
  public function isPartDocument():Bool return SceneCadAdapter.existing(app.scene)?.part != null;
  public function isDemoDocument():Bool return app.session.demoContent;
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void app.prepareSimulation(after);
  public function enterSimulationMode():Void app.enterSimulationMode();
  public function stopSimulation():Void app.stopSimulation();
  public function openGeometryPreview():Void app.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);
  public function scriptOwnership():Null<ScriptOwnershipSurface> return app.session.scriptOwnership;
  public function reloadScript():Void EditorHostRuntime.reloadScript(app);
  public function refreshScriptMaterialization(message:String):Void app.refreshScriptMaterialization(message);
  public function requestFrame():Void {
    app.hostContext?.requestFrame();
  }
  public function takeLiveDisplayNotices():Array<String> return app.scene.takeLiveDisplayNotices();
  public function hasLiveDisplays():Bool return app.scene.hasLiveDisplays();
  public function advanceLiveDisplays(controls:LiveControls):Bool return app.scene.advanceLiveDisplays(controls);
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
    return app.tabs.openTabs.any(tab -> (tab.session.surfaces.machine:Any) == surface);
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
