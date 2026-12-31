package materia.machine.sim.ui;

import materia.sim.ui.SimulationHostState;
import materia.sim.ui.SimulationControlSurface;
import app.core.project.AssemblyDocumentSurface;
import app.core.ui.SimulationShellBridge;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.SimulationFidelity;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.machine.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.machine.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import materia.sim.ui.SimulationHostService.RuntimePreviewStep;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;

/** `SimulationHostService` and `SimulationTransportHost` wired from `SimulationShellBridge` on `onHostInit`. */
class EditorSimulationHostService implements MachineSimulationHostService implements SimulationTransportHost {
  public var simulation:SimulationControlSurface {
    get return runtime;
  }
  public var machineSimulation:MachineSimulationSurface {
    get return runtime;
  }
  public var machineDocument:MachineDocumentSurface {
    get return EditorMachineDocument.of(host.documentSession as? AssemblyDocumentSurface
      ?? throw Exception("Document session has no assembly"));
  }
  public var missionController:MissionController {
    get return bridge.mission() as? MissionController ?? throw Exception("The shell has no mission controller");
  }
  public var previewFidelity:SimulationFidelity {
    get return simState.resolvePreviewFidelity(playback, simulationProject());
    set(level) {
      simState.chosenPreviewFidelity = level;
      return level;
    }
  }
  public var previewTransport:Null<GeometryPreviewTransport> {
    get return simState.previewTransport;
  }

  public function new(final host:WorkbenchHost,
      final bridge:SimulationShellBridge,
      final runtime:ApplicationSimulation,
      final playback:EditorPlaybackRuntime,
      final simState:SimulationHostState) {}

  function simulationProject()
    return host.documentSession.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");

  public function framePresentation():Null<SimulationFrameSummary>
    return simState.currentFramePresentation(runtime.isActive());
  public function isGeometryPreviewOpen():Bool return simState.kinematicPreview != null;
  public function isPartDocument():Bool return bridge.isPartDocument();
  public function isDemoDocument():Bool return bridge.isDemoDocument();
  public function selectedParticipantId():Null<String>
    return SensorConfiguration.of(host.documentSession).robotId;

  public function isPreviewPlaying():Bool return simState.kinematicPreview?.isPlaying() == true;
  public function previewBlock(level:SimulationFidelity):Null<String>
    return runtime.previewBlock(level, simulationProject());
  public function isSimulationPending():Bool return bridge.isSimulationPending();
  public function prepareSimulation(?after:() -> Void):Void bridge.prepareSimulation(after);
  public function enterSimulationMode():Void bridge.enterSimulationMode();
  public function stopSimulation():Void bridge.stopSimulation();
  public function openGeometryPreview():Void bridge.openGeometryPreview();
  public function closeGeometryPreview(?reason:String):Void bridge.closeGeometryPreview(reason);

  public function previewCursor():Null<FidelityPreviewCursorState>
    return simState.kinematicPreview?.cursorSummary();
  public function previewStockTime():Float return simState.kinematicPreview?.stockTime() ?? 0.0;
  public function scriptOwnership():Null<ScriptOwnershipSurface> return bridge.scriptedDocument() as? ScriptOwnershipSurface;
  public function reloadScript():Void bridge.reloadScript();
  public function refreshScriptMaterialization(message:String):Void bridge.refreshScriptMaterialization(message);
  public function sensorPresentation():Null<SensorPresentationSnapshot>
    return simState.currentFramePresentation(runtime.isActive()) as? ApplicationPresentationSnapshot;
  public function simulatedCameraProblems():Array<String> {
    final cameras = runtime.simulatedCameras();
    return cameras == null ? [] : cameras.problems();
  }
  public function simulatedCameraStatus(id:String):String {
    final cameras = runtime.simulatedCameras();
    return cameras == null ? "Not simulated" : cameras.status(id);
  }
  public function requestFrame():Void bridge.requestFrame();
  public function advanceRuntimePreview(step:RuntimePreviewStep):Bool {
    final scene = host.sceneSurface.extensions.get(SimulationHostServices.SCENE);
    return scene == null ? false : step.advance(scene);
  }
  public function takeLiveDisplayNotices():Array<String> return bridge.takeLiveDisplayNotices();
  public function hasLiveDisplays():Bool return bridge.hasLiveDisplays();
  public function advanceLiveDisplays(controls:LiveControls):Bool return bridge.advanceLiveDisplays(controls);
  public function takeLiveJogs():Array<LiveJog> return bridge.takeLiveJogs();
  public function applyLiveJogs(jogs:Array<LiveJog>):Void bridge.applyLiveJogs(jogs);
}
