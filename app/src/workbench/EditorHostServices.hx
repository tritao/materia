package app.workbench;

import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import materia.sim.blueprint.ui.BlueprintHostService;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import app.EditorApp;
import app.chrome.ProjectBrowserPanel;
import app.core.workbench.HostServices;
import app.core.workbench.HostServices.ConfirmationDialogService;
import app.core.workbench.HostServices.DocumentTabsHostService;
import app.core.workbench.HostServices.HostConfirmationRequest;
import app.project.TabSessionController;
import app.session.EditorHostRuntime;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.ui.LiveControls;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import std.bytes.Bytes;
import app.core.workbench.HostServices.InspectorHostService;
import app.core.workbench.HostServices.PanelHostService;
import app.core.workbench.HostServices.PlanToolService;
import app.core.workbench.HostServices.ProjectBrowserService;
import app.core.workbench.HostServices.ViewportHostService;
import app.simulation.SimulationSessionController;
import materia.cad.ui.CadHostService;
import materia.cad.ui.CadHostService.CadHostServices;
import materia.cad.ui.MechanicalDrawingSession.DrawingAssemblySource;
import haxeon.platform.event.EventPump;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import materia.material.MaterialDef;
import materia.sim.SimulationFidelity;
import materia.sim.blueprint.ui.BlueprintAssemblyCommands;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.MissionController;
import materia.sim.ui.SimulationControlSurface;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import materia.sim.ui.SimulationHostService;
import materia.sim.ui.SimulationHostService.RuntimePreviewStep;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;

/**
 * Puts the editor's services in the `WorkbenchHost.extensions` slots that built-in and plugin workbenches read. The
 * services are objects of their own, as the slots dispose what they hold and the editor outlives them.
 */
class EditorHostServices {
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
    slots.set<BlueprintHostService>(BlueprintHostServices.HOST,
      BlueprintHostService(() -> app.session.surfaces.assemblies.blueprint,
      () -> app.session.surfaces.assemblies.blueprint, () -> app.session.surfaces.assemblies.variants,
      {isBlocked: () -> app.documents.blocked() || app.simState.kinematicPreview != null,
      isSimulationActive: () -> app.simulation.isActive(),
      isSimulationRunning: () -> app.simulation.isRunning(),
      stopSimulation: () -> {
        SimulationSessionController.clear(app);
        app.leaveSimulationMode();
      },
        rebuildSimulation: () -> app.rebuildSimulation()
        ? Ok()
        : Err(app.simulation.error ?? "Simulation rebuild failed"),
        runPlayMode: () -> app.commands.execute(app.simulation.isRunning() ? "sim.stop" : "sim.play"),
        onStateChanged: () -> {
      app.documentChanged();
      app.invalidateView();
    }
    }));
    slots.set<DocumentTabsHostService>(HostServices.TABS, TabServices(app));
    final simulation = SimulationServices(app);
    slots.set<SimulationHostService>(SimulationHostServices.HOST, simulation);
    slots.set<SimulationTransportHost>(SimulationHostServices.TRANSPORT, simulation);
  }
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
    get return app.simulation;
  }
  public var machineDocument:MachineDocumentSurface {
    get return app.session.surfaces.machine;
  }
  public var missionController:MissionController {
    get return app.missionController;
  }
  public var previewFidelity:SimulationFidelity {
    get return app.previewFidelity;
    set(level) return app.previewFidelity = level;
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return app.previewTransport;
  }

  public function new(final app:EditorApp) {}

  public function framePresentation():Null<SimulationFrameSummary> return app.currentFramePresentation();
  public function isGeometryPreviewOpen():Bool return app.isKinematicPreviewOpen();
  public function isPartDocument():Bool return app.scene.cad.part != null;
  public function isDemoDocument():Bool return app.session.demoContent;

  public function isPreviewPlaying():Bool return app.kinematicPreview?.isPlaying() == true;
  public function previewBlock(level:SimulationFidelity):Null<String> return app.previewBlockFor(level);
  public function isSimulationPending():Bool return app.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void app.prepareSimulation(after);
  public function enterSimulationMode():Void app.enterSimulationMode();
  public function stopSimulation():Void app.stopSimulation();
  public function openGeometryPreview():Void app.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void app.closeGeometryPreview(reason);

  public function previewCursor():Null<FidelityPreviewCursorState> return app.kinematicPreview?.cursorSummary();
  public function previewStockTime():Float return app.kinematicPreview?.stockTime ?? 0.0;
  public function scriptOwnership():Null<ScriptOwnershipSurface> return app.session.scriptOwnership;
  public function reloadScript():Void EditorHostRuntime.reloadScript(app);
  public function refreshScriptMaterialization(message:String):Void app.refreshScriptMaterialization(message);
  public function sensorPresentation():Null<SensorPresentationSnapshot> return app.currentFramePresentation();
  public function simulatedCameraProblems():Array<String> {
    final cameras = app.simulation.simulatedCameras();
    return cameras == null ? [] : cameras.problems();
  }
  public function simulatedCameraStatus(id:String):String {
    final cameras = app.simulation.simulatedCameras();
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
