package materia.sim.ui;

import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SceneCollision.SceneCollisionSource;
import materia.sim.runtime.SessionRuntimeGeometry;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;

/** Runs a runtime preview step against the host scene's runtime geometry without exposing it to the shell. */
interface RuntimePreviewStep {
  public function advance(scene:SessionRuntimeGeometry):Bool;
}

/** The host's simulation, read by the simulation workbench and what extensions add to it. */
interface SimulationHostService {
  public var simulation:SimulationControlSurface {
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

  /** The simulated participant the host's panels have selected, or null when it has no selection. */
  public function selectedParticipantId():Null<String>;

  /** Requests another host frame when per-frame runtime polling advances visible state. */
  public function requestFrame():Void;

  /** Advances `step` against the active scene's runtime geometry. */
  public function advanceRuntimePreview(step:RuntimePreviewStep):Bool;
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

/** Slots of `WorkbenchHost.extensions`, `SceneSurface.extensions`, and `DocumentSessionSurface.extensions` holding simulation services. */
class SimulationHostServices {
  public static final HOST = ExtensionKey<SimulationHostService>("simulation.host-service",
    raw -> raw as? SimulationHostService);
  public static final TRANSPORT = ExtensionKey<SimulationTransportHost>("simulation.transport-host",
    raw -> raw as? SimulationTransportHost);
  public static final STATE = ExtensionKey<SimulationHostState>("simulation.host-state",
    raw -> raw as? SimulationHostState);
  public static final SCENE = ExtensionKey<SimulationSceneHost>("simulation.scene-host",
    raw -> raw as? SimulationSceneHost);
  public static final COLLISION = ExtensionKey<SceneCollisionSource>("simulation.collision-source",
    raw -> raw as? SceneCollisionSource);
  public static final PROJECT = ExtensionKey<SimulationProjectHost>("simulation.project-host",
    raw -> raw as? SimulationProjectHost);
}
