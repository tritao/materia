package materia.machine.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.machine.sim.ui.MissionController;
import materia.machine.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.machine.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.SimulationHostService;

/** The host's simulation and the document it runs, read by the machine, sensor and machining panels. */
interface MachineSimulationHostService extends SimulationHostService {
  /** `simulation`, with its robots and toolpaths. */
  public var machineSimulation:MachineSimulationSurface {
    get;
  }
  /** The document in front; another one after a tab switch. */
  public var machineDocument:MachineDocumentSurface {
    get;
  }
  public var missionController:MissionController {
    get;
  }

  /** The position of the open geometry preview; null without one. */
  public function previewCursor():Null<FidelityPreviewCursorState>;
  public function previewStockTime():Float;

  /** The script that configures the document's sensors; null when none does. */
  public function scriptOwnership():Null<ScriptOwnershipSurface>;
  public function reloadScript():Void;
  public function refreshScriptMaterialization(message:String):Void;

  /** The sensor readings of the frame shown now, or null before the first. */
  public function sensorPresentation():Null<SensorPresentationSnapshot>;
  public function simulatedCameraProblems():Array<String>;
  public function simulatedCameraStatus(id:String):String;

  /** Returns and clears pending notices from live displays on the active scene. */
  public function takeLiveDisplayNotices():Array<String>;

  /** Whether the active scene currently has live displays requiring updates. */
  public function hasLiveDisplays():Bool;

  /** Advances live displays using `controls`; returns true when a frame should be requested. */
  public function advanceLiveDisplays(controls:LiveControls):Bool;

  /** Returns and clears pending joint jog requests emitted by live displays. */
  public function takeLiveJogs():Array<LiveJog>;

  /** Applies joint jog requests emitted by live displays to the active document. */
  public function applyLiveJogs(jogs:Array<LiveJog>):Void;
}

/** Per-document active hobbing scenario slot read by `SimulationProjectHost` without coupling `app-core` to hobber. */
interface HobbingScenarioSource {
  public function currentScenario():Null<String>;
  public function setCurrentScenario(value:Null<String>):Void;
}

/** Slots holding the machine simulation services, beside those of `SimulationHostServices`. */
class MachineSimulationServices {
  public static final HOST = ExtensionKey<MachineSimulationHostService>("machine.simulation.host-service",
    raw -> raw as? MachineSimulationHostService);
  public static final RUNTIME = ExtensionKey<ApplicationSimulation>("simulation.runtime",
    raw -> raw as? ApplicationSimulation);
  public static final HOBBING_SCENARIO = ExtensionKey<HobbingScenarioSource>("hobber.scenario-source",
    raw -> raw as? HobbingScenarioSource);
}
