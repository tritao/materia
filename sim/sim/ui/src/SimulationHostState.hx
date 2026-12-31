package materia.sim.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SceneCollision;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.PlaybackRuntime.GeometryPreview;
import materia.sim.ui.PlaybackRuntime.PlaybackFrame;
import materia.sim.ui.PlaybackRuntime.SimulationBuildHandle;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.Observable;

/** Simulation lifecycle jobs, kinematic preview transport, presentation frames, and collision state for the editor. */
class SimulationHostState implements Observable {
  public var simulationBuild:Null<SimulationBuildHandle> = null;
  public var simulationStop:Null<SimulationStopJob> = null;
  /** The phase of `simulationBuild` the transport bar shows. */
  public var simulationBuildPhase:String = "";
  public var closeAfterSimulationStop:Null<() -> Void> = null;
  /** A build asked for while the last simulation's native resources were still in release. */
  public var prepareAfterSimulationStop:Null<() -> Void> = null;
  public var afterSimulationBuild:Null<() -> Void> = null;
  public var resumeAfterSimulationBuild:Bool = false;
  public var chosenPreviewFidelity:Null<SimulationFidelity> = null;
  public var kinematicPreview:Null<GeometryPreview> = null;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public var previewTransport:Null<GeometryPreviewTransport> = null;
  public var activeFramePresentation:Null<PlaybackFrame> = null;
  @:unobservable public var idleFramePresentation:Null<PlaybackFrame> = null;
  public var sceneCollision:Null<SceneCollision> = null;
  public var collisionSummary:Null<String> = null;
  @:unobservable public var syncedViewport:Null<Any> = null;
  @:unobservable public var syncedPerspectiveFrame:Null<PlaybackFrame> = null;
  @:unobservable public var syncedPerspectiveActive:Bool = false;
  public var reportedMissionFailure:Null<String> = null;

  public function new() {}

  /** Returns the `SimulationHostState` attached to `host`, or throws when none is registered. */
  public static function of(host:WorkbenchHost):SimulationHostState {
    final found = host.extensions.get(SimulationHostServices.STATE);
    if (found == null) throw "No SimulationHostState is registered on this host";
    return found;
  }

  /** Returns the `SimulationHostState` attached to `host`, or null when absent. */
  public static function existing(host:WorkbenchHost):Null<SimulationHostState>
    return host.extensions.get(SimulationHostServices.STATE);

  /** The level Preview runs: the user's choice while the open project supports it, else the first level it supports. */
  public function resolvePreviewFidelity(runtime:PlaybackRuntime,
      project:SimulationProjectHost):SimulationFidelity {
    final chosen = chosenPreviewFidelity;
    if (chosen != null && runtime.previewBlock(chosen, project) == null) return chosen;
    for (level in FidelityPanel.LEVELS) {
      if (runtime.previewBlock(level, project) == null) return level;
    }
    return chosen ?? SimulationFidelity.Kinematic;
  }

  public function geometryPlaying():Bool {
    final preview = kinematicPreview;
    return preview != null && preview.isPlaying();
  }

  public function isTransitioning():Bool return simulationBuild != null || simulationStop != null;

  public function isStopping():Bool return simulationStop != null;

  /**
   * Whether a simulation is being built, or stopped and still in the scene. Once a stopped one is detached the document
   * is free to edit, although its native resources may still be in release; a build or a close waiting for them is busy.
   */
  public function simulationBusy():Bool {
    if (simulationBuild != null || prepareAfterSimulationStop != null || closeAfterSimulationStop != null) return true;
    final stop = simulationStop;
    return stop != null && !stop.isDetached();
  }

  public function currentFramePresentation(simulationActive:Bool):Null<PlaybackFrame>
    return simulationActive || kinematicPreview != null ? activeFramePresentation : idleFramePresentation;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(log:(String) -> Void, ?reason:String):Void {
    final old = kinematicPreview;
    kinematicPreview = null;
    previewTransport = null;
    if (old != null) {
      old.dispose();
      if (reason != null) log("Geometry preview closed: " + reason);
      if (sceneCollision != null) {
        sceneCollision.dispose();
        sceneCollision = null;
      }
    }
  }

  public function openGeometryPreview(runtime:PlaybackRuntime, project:SimulationProjectHost,
      scene:SimulationSceneHost, escaping log:(String) -> Void):Void {
    final candidate = runtime.openGeometryPreview(project, scene);
    closeGeometryPreview(log);
    kinematicPreview = candidate;
    previewTransport = GeometryPreviewTransport(candidate.cursor(), log);
  }

  /** Tears down active geometry preview, pending simulation jobs, and the collision world. */
  public function dispose(log:(String) -> Void):Void {
    closeGeometryPreview(log);
    if (simulationStop != null) {
      try simulationStop.close() catch (error:Exception) log("Simulation stop failed while closing: " + '$error');
      simulationStop = null;
    }
    if (simulationBuild != null) {
      simulationBuild.close();
      simulationBuild = null;
    }
    sceneCollision?.dispose();
    sceneCollision = null;
  }
}
