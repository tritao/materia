package materia.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.SimulationFidelity;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;
import materia.sim.ui.SimulationHostService.RuntimePreviewStep;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.SimulationHostService.SimulationTransportHost;

/** Minimal app-shell hooks backing `EditorSimulationHostService` without coupling `materia.sim.ui` to `app`. */
interface SimulationShellBridge {
  public function machineDocument():MachineDocumentSurface;
  public function missionController():MissionController;
  public function isPartDocument():Bool;
  public function isDemoDocument():Bool;
  public function isSimulationPending():Bool;
  public function prepareSimulation(?after:() -> Void):Void;
  public function enterSimulationMode():Void;
  public function stopSimulation():Void;
  public function openGeometryPreview():Void;
  public function closeGeometryPreview(?reason:String):Void;
  public function scriptOwnership():Null<ScriptOwnershipSurface>;
  public function reloadScript():Void;
  public function refreshScriptMaterialization(message:String):Void;
  public function eventPump():Null<EventPump>;
  public function leaveSimulationMode():Void;
  public function requestFrame():Void;
  public function takeLiveDisplayNotices():Array<String>;
  public function hasLiveDisplays():Bool;
  public function advanceLiveDisplays(controls:LiveControls):Bool;
  public function takeLiveJogs():Array<LiveJog>;
  public function applyLiveJogs(jogs:Array<LiveJog>):Void;
}

/** Slot of `WorkbenchHost.extensions` holding the host's `SimulationShellBridge`. */
class SimulationShellBridgeSlot {
  public static final KEY = ExtensionKey<SimulationShellBridge>("simulation.shell-bridge",
    raw -> raw as? SimulationShellBridge);

  public static function of(host:WorkbenchHost):Null<SimulationShellBridge> return host.extensions.get(KEY);
}

/** `SimulationHostService` and `SimulationTransportHost` wired from `SimulationShellBridge` on `onHostInit`. */
class EditorSimulationHostService implements SimulationHostService implements SimulationTransportHost {
  public var simulation:SimulationControlSurface {
    get return runtime;
  }
  public var machineDocument:MachineDocumentSurface {
    get return bridge.machineDocument();
  }
  public var missionController:MissionController {
    get return bridge.missionController();
  }
  public var previewFidelity:SimulationFidelity {
    get return simState.resolvePreviewFidelity(runtime, simulationProject());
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
      final simState:SimulationHostState) {}

  function simulationProject()
    return host.documentSession.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");

  public function framePresentation():Null<SimulationFrameSummary>
    return simState.currentFramePresentation(runtime.isActive());
  public function isGeometryPreviewOpen():Bool return simState.kinematicPreview != null;
  public function isPartDocument():Bool return bridge.isPartDocument();
  public function isDemoDocument():Bool return bridge.isDemoDocument();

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
  public function previewStockTime():Float return simState.kinematicPreview?.stockTime ?? 0.0;
  public function scriptOwnership():Null<ScriptOwnershipSurface> return bridge.scriptOwnership();
  public function reloadScript():Void bridge.reloadScript();
  public function refreshScriptMaterialization(message:String):Void bridge.refreshScriptMaterialization(message);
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
