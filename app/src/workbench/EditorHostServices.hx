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
import materia.cad.ui.CadHostService;
import materia.cad.ui.SceneCadAdapter;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import materia.material.MaterialDef;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.SimulationFidelity;
import materia.sim.blueprint.ui.BlueprintAssemblyCommands;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintHostService;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.ApplicationSimulation;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.LiveControls;
import materia.sim.ui.MissionController;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.SimulationControlSurface;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import materia.sim.ui.SimulationEditorExtension;
import materia.sim.ui.SimulationHostService;
import materia.sim.ui.SimulationHostService.RuntimePreviewStep;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;
import materia.sim.ui.SimulationHostState;
import materia.sim.ui.SimulationPlaybackAdapter;
import materia.sim.ui.SimulationSessionController;
import materia.sim.ui.SimulationSessionController.SimulationSessionHost;
import std.bytes.Bytes;

/**
 * Puts the editor's services in the `WorkbenchHost.extensions` slots that built-in and plugin workbenches read. The
 * services are objects of their own, as the slots dispose what they hold and the editor outlives them.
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
    final documents = DocumentServices(app);
    slots.set<CadHostService>(CadHostServices.HOST, documents);
    final runtime = ApplicationSimulation.of(app);
    final simState = SimulationHostState.of(app);
    final sessionHost = AppSimulationSessionHost(app, runtime, simState);
    slots.set<BlueprintHostService>(BlueprintHostServices.HOST,
      BlueprintHostService(() -> app.session.surfaces.assemblies.blueprint,
      () -> app.session.surfaces.assemblies.blueprint, () -> app.session.surfaces.assemblies.variants,
      {isBlocked: () -> app.documents.blocked() || simState.kinematicPreview != null,
      isSimulationActive: () -> runtime.isActive(),
      isSimulationRunning: () -> runtime.isRunning(),
      stopSimulation: () -> {
        SimulationSessionController.clear(sessionHost);
        app.leaveSimulationMode();
      },
        rebuildSimulation: () -> app.rebuildSimulation()
        ? Ok()
        : Err(runtime.error ?? "Simulation rebuild failed"),
        runPlayMode: () -> app.commands.execute(runtime.isRunning() ? "sim.stop" : "sim.play"),
        onStateChanged: () -> {
      app.documentChanged();
      app.invalidateView();
    }
    }));
    slots.set<DocumentTabsHostService>(HostServices.TABS, TabServices(app));
    final simulation = SimulationServices(app, runtime, simState);
    slots.set<SimulationHostService>(SimulationHostServices.HOST, simulation);
    slots.set<SimulationTransportHost>(SimulationHostServices.TRANSPORT, simulation);
  }
}

/** Exposes `EditorApp`'s narrow runtime surfaces to `materia.sim.ui.SimulationSessionController`. */
private class AppSimulationSessionHost implements SimulationSessionHost {
  public function new(final app:EditorApp,
      final runtime:ApplicationSimulation,
      final state:SimulationHostState) {}

  public function workbenchHost():WorkbenchHost return app;
  public function simulationRuntime():ApplicationSimulation return runtime;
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

/** What the document in front offers the CAD, assembly, and CNC workbenches. */
private class DocumentServices implements CadHostService {
  public function new(final app:EditorApp) {}

  public function customMaterials():Null<Array<MaterialDef>> return app.session.customMaterials;
  public function drawingAssembly():Null<DrawingAssemblySource> return app.session.extensions
    .get(BlueprintAssemblySession.DOC_KEY);
  public function canExportAssemblyStep():Bool return BlueprintAssemblyCommands.exportable(app) != null;
  public function exportAssemblyStep():Void BlueprintAssemblyCommands.exportBlueprint(app, Step);
}

/** The editor's document tabs, edit locks, and viewport picking. */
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

/** The editor's simulation, its geometry preview, and the Simulate mode. */
private class SimulationServices implements SimulationHostService implements SimulationTransportHost {
  public var simulation:SimulationControlSurface {
    get return runtime;
  }
  public var machineDocument:MachineDocumentSurface {
    get return app.session.surfaces.machine;
  }
  public var missionController:MissionController {
    get return app.missionController;
  }
  public var previewFidelity:SimulationFidelity {
    get return simState.resolvePreviewFidelity(runtime, app.session.surfaces.simulation);
    set(level) {
      simState.chosenPreviewFidelity = level;
      return level;
    }
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return simState.previewTransport;
  }

  public function new(final app:EditorApp,
      final runtime:ApplicationSimulation,
      final simState:SimulationHostState) {}

  public function framePresentation():Null<SimulationFrameSummary>
    return simState.currentFramePresentation(runtime.isActive());
  public function isGeometryPreviewOpen():Bool return simState.kinematicPreview != null;
  public function isPartDocument():Bool return SceneCadAdapter.existing(app.scene)?.part != null;
  public function isDemoDocument():Bool return app.session.demoContent;

  public function isPreviewPlaying():Bool return simState.kinematicPreview?.isPlaying() == true;
  public function previewBlock(level:SimulationFidelity):Null<String>
    return runtime.previewBlock(level, app.session.surfaces.simulation);
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void app.prepareSimulation(after);
  public function enterSimulationMode():Void app.enterSimulationMode();
  public function stopSimulation():Void app.stopSimulation();
  public function openGeometryPreview():Void app.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);

  public function previewCursor():Null<FidelityPreviewCursorState>
    return simState.kinematicPreview?.cursorSummary();
  public function previewStockTime():Float return simState.kinematicPreview?.stockTime ?? 0.0;
  public function scriptOwnership():Null<ScriptOwnershipSurface> return app.session.scriptOwnership;
  public function reloadScript():Void EditorHostRuntime.reloadScript(app);
  public function refreshScriptMaterialization(message:String):Void app.refreshScriptMaterialization(message);
  public function sensorPresentation():Null<SensorPresentationSnapshot>
    return simState.currentFramePresentation(runtime.isActive());
  public function simulatedCameraProblems():Array<String> {
    final cameras = runtime.simulatedCameras();
    return cameras == null ? [] : cameras.problems();
  }
  public function simulatedCameraStatus(id:String):String {
    final cameras = runtime.simulatedCameras();
    return cameras == null ? "Not simulated" : cameras.status(id);
  }
  public function requestFrame():Void {
    app.hostContext?.requestFrame();
  }
  public function advanceRuntimePreview(step:RuntimePreviewStep):Bool return step.advance(app.scene.simulated);
  public function takeLiveDisplayNotices():Array<String> return app.scene.takeLiveDisplayNotices();
  public function hasLiveDisplays():Bool return app.scene.hasLiveDisplays();
  public function advanceLiveDisplays(controls:LiveControls):Bool return app.scene.advanceLiveDisplays(controls);
  public function takeLiveJogs():Array<LiveJog> return app.scene.takeLiveJogs();
  public function applyLiveJogs(jogs:Array<LiveJog>):Void app.session.applyLiveJogs(jogs);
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
