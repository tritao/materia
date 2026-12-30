package materia.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.process.session.SessionRuntimeGeometry;
import materia.project.LiveDisplay.LiveJog;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.MissionController;
import materia.sim.ui.SensorPanel.ScriptOwnershipSurface;
import materia.sim.ui.SensorPanel.SensorPresentationSnapshot;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;

/** Runs a runtime preview step against the host scene's runtime geometry without exposing it to the shell. */
interface RuntimePreviewStep {
  public function advance(scene:SessionRuntimeGeometry):Bool;
}

/** The host's simulation and the document it runs, read by the simulation and machining workbenches. */
interface SimulationHostService {
  public var simulation:SimulationControlSurface {
    get;
  }
  /** The document in front; another one after a tab switch. */
  public var machineDocument:MachineDocumentSurface {
    get;
  }
  public var missionController:MissionController {
    get;
  }

  /** The simulation frame shown now, or null before the first. */
  public function framePresentation():Null<SimulationFrameSummary>;

  /** Whether a geometry preview is open, which locks what else moves the scene. */
  public function isGeometryPreviewOpen():Bool;

  /** Whether the document is a single part, which has no sensors to edit. */
  public function isPartDocument():Bool;

  /** Whether the document is the built-in demo scene. */
  public function isDemoDocument():Bool;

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

  /** Requests another host frame when per-frame runtime polling advances visible state. */
  public function requestFrame():Void;

  /** Advances `step` against the active scene's runtime geometry. */
  public function advanceRuntimePreview(step:RuntimePreviewStep):Bool;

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

/** The host's side of the transport commands: simulation builds, geometry previews, and the Simulate mode. */
interface SimulationTransportHost {
  /** The level Preview runs. */
  public var previewFidelity:SimulationFidelity {
    get;
    set;
  }
  /** Play, pause, and scrubbing of the open geometry preview; null without one. */
  public var previewTransport:Null<GeometryPreviewTransport> {
    get;
  }

  public function isPreviewPlaying():Bool;

  /** Why the document cannot be previewed at `level`, or null when it can. */
  public function previewBlock(level:SimulationFidelity):Null<String>;

  /** Whether the document or its sensors changed since the simulation was built. */
  public function isSimulationPending():Bool;

  /** Builds the simulation without blocking the editor, and runs `after` once it is ready. */
  public function prepareSimulation(?after:() -> Void):Void;

  public function enterSimulationMode():Void;

  /** Ends the simulation or the preview and returns to where it was started from. */
  public function stopSimulation():Void;

  public function openGeometryPreview():Void;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void;
}

/** Per-document active hobbing scenario slot read by `SimulationProjectHost` without coupling `app-core` to hobber. */
interface HobbingScenarioSource {
  public function currentScenario():Null<String>;
  public function setCurrentScenario(value:Null<String>):Void;
}

/** Slots of `WorkbenchHost.extensions`, `SceneSurface.extensions`, and `DocumentSessionSurface.extensions` holding simulation services. */
class SimulationHostServices {
  public static final HOST = ExtensionKey<SimulationHostService>("simulation.host-service",
    raw -> raw as? SimulationHostService);
  public static final TRANSPORT = ExtensionKey<SimulationTransportHost>("simulation.transport-host",
    raw -> raw as? SimulationTransportHost);
  public static final RUNTIME = ExtensionKey<ApplicationSimulation>("simulation.runtime",
    raw -> raw as? ApplicationSimulation);
  public static final STATE = ExtensionKey<SimulationHostState>("simulation.host-state",
    raw -> raw as? SimulationHostState);
  public static final SCENE = ExtensionKey<SimulationSceneHost>("simulation.scene-host",
    raw -> raw as? SimulationSceneHost);
  public static final COLLISION = ExtensionKey<SceneCollisionSource>("simulation.collision-source",
    raw -> raw as? SceneCollisionSource);
  public static final PROJECT = ExtensionKey<SimulationProjectHost>("simulation.project-host",
    raw -> raw as? SimulationProjectHost);
  public static final HOBBING_SCENARIO = ExtensionKey<HobbingScenarioSource>("hobber.scenario-source",
    raw -> raw as? HobbingScenarioSource);
}
