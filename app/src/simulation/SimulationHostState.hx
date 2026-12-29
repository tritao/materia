package app.simulation;

import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import app.viewport.EditorPerspectiveViewport;
import materia.sim.runtime.ProjectKinematicPreview;
import materia.sim.runtime.SceneCollision;
import materia.sim.ui.FidelityPanel;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import nativekit.sim.SimulationFidelity;
import std.Observable;

/** Simulation lifecycle jobs, kinematic preview transport, presentation frames, and collision state for the editor. */
class SimulationHostState implements Observable {
  public var simulationBuild:Null<SimulationBuildJob> = null;
  public var simulationStop:Null<SimulationStopJob> = null;
  /** The phase of `simulationBuild` the transport bar shows. */
  public var simulationBuildPhase:String = "";
  public var closeAfterSimulationStop:Null<() -> Void> = null;
  /** A build asked for while the last simulation's native resources were still in release. */
  public var prepareAfterSimulationStop:Null<() -> Void> = null;
  public var afterSimulationBuild:Null<() -> Void> = null;
  public var resumeAfterSimulationBuild:Bool = false;
  public var chosenPreviewFidelity:Null<SimulationFidelity> = null;
  public var kinematicPreview:Null<ProjectKinematicPreview> = null;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public var previewTransport:Null<GeometryPreviewTransport> = null;
  public var activeFramePresentation:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable public var idleFramePresentation:Null<ApplicationPresentationSnapshot> = null;
  public var sceneCollision:Null<SceneCollision> = null;
  public var collisionSummary:Null<String> = null;
  @:unobservable public var syncedPerspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:unobservable public var syncedPerspectiveFrame:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable public var syncedPerspectiveActive:Bool = false;
  @:unobservable public var annotationPreviewKey:String = "";
  @:unobservable public var annotationPreview:Array<ViewportRobotAnnotation> = [];
  public var reportedMissionFailure:Null<String> = null;
  @:unobservable public var reportedLaserFailure:Null<String> = null;

  public function new() {}

  /** The level Preview runs: the user's choice while the open project supports it, else the first level it supports. */
  public function resolvePreviewFidelity(simulation:ApplicationSimulation,
      session:ProjectDocumentSession):SimulationFidelity {
    final chosen = chosenPreviewFidelity;
    if (chosen != null && simulation.previewBlock(chosen, session.surfaces.simulation) == null) return chosen;
    for (level in FidelityPanel.LEVELS) {
      if (simulation.previewBlock(level, session.surfaces.simulation) == null) return level;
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

  public function currentFramePresentation(simulationActive:Bool):Null<ApplicationPresentationSnapshot>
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

  public function openGeometryPreview(session:ProjectDocumentSession, scene:EditorScene, timestep:Float,
      escaping log:(String) -> Void):Void {
    final candidate = ProjectKinematicPreview(session.surfaces.simulation, scene.simulated, timestep);
    closeGeometryPreview(log);
    kinematicPreview = candidate;
    previewTransport = GeometryPreviewTransport(candidate.cursor, log);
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
