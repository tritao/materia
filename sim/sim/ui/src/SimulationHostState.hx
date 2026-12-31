package materia.sim.ui;

import app.core.ui.SceneSurface;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.machine.sim.runtime.ProjectKinematicPreview;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SceneCollision;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.FidelityPanel.GeometryPreviewTransport;
import materia.sim.ui.RobotViewportOverlayLayer.RobotAnnotationVisibility;
import materia.sim.ui.SimulationControlSurface.MachineDocumentSurface;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.sim.ui.ViewportRobotAnnotations.ViewportRobotAnnotation;
import std.Observable;

/** Inputs describing the robot link/sensor overlay state to synchronize onto a scene. */
typedef RobotOverlaySyncOptions = {
  final doc:MachineDocumentSurface;
  final sensors:SensorConfiguration;
  final visualRevision:Int;
  final active:Bool;
  final frame:Null<ApplicationPresentationSnapshot>;
  final requested:Bool;
  final annotations:RobotAnnotationVisibility;
  final annotationKey:String;
}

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
  @:unobservable public var syncedViewport:Null<Any> = null;
  @:unobservable public var syncedPerspectiveFrame:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable public var syncedPerspectiveActive:Bool = false;
  @:unobservable public var annotationPreviewKey:String = "";
  @:unobservable public var annotationPreview:Array<ViewportRobotAnnotation> = [];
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
  public function resolvePreviewFidelity(simulation:ApplicationSimulation,
      project:SimulationProjectHost):SimulationFidelity {
    final chosen = chosenPreviewFidelity;
    if (chosen != null && simulation.previewBlock(chosen, project) == null) return chosen;
    for (level in FidelityPanel.LEVELS) {
      if (simulation.previewBlock(level, project) == null) return level;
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

  public function openGeometryPreview(project:SimulationProjectHost, scene:SimulationSceneHost, timestep:Float,
      escaping log:(String) -> Void):Void {
    final candidate = ProjectKinematicPreview(project, scene, timestep);
    closeGeometryPreview(log);
    kinematicPreview = candidate;
    previewTransport = GeometryPreviewTransport(candidate.cursor, log);
  }

  /** Synchronizes robot link/sensor overlay state onto the scene's `RobotViewportOverlayLayer`. Returns true if its key changed. */
  public function syncRobotOverlay(scene:SceneSurface, options:RobotOverlaySyncOptions):Bool {
    if (!options.requested) {
      final existing = RobotViewportOverlayLayer.existing(scene);
      if (existing == null) return false;
      final previousKey = existing.key();
      existing.sync(false, [], null, "");
      return existing.key() != previousKey;
    }
    final doc = options.doc;
    final sensors = options.sensors;
    final active = options.active;
    final frame = options.frame;
    final previewKey = doc.generation + ":" + sensors.document.revision + ":" + options.visualRevision;
    if (annotationPreviewKey != previewKey) {
      annotationPreview = ViewportRobotAnnotations.authored(sensors,
        doc.liveAssemblyState,
        doc.assemblyUnitMetres());
      annotationPreviewKey = previewKey;
    }
    var annotationRevision = previewKey;
    if (active && frame != null) {
      annotationRevision += ":" + frame.revision;
      for (robot in frame.robots) {
        for (sensor in robot.sensors)
          annotationRevision += ":" + robot.id + ":" + sensor.sensorId + ":" + sensor.sequence;
      }
    }
    final layer = RobotViewportOverlayLayer.forScene(scene);
    final previousKey = layer.key();
    final robots = active && frame != null
      ? ViewportRobotAnnotations.measured(frame.robots, annotationPreview) : annotationPreview;
    layer.sync(true, robots, options.annotations, annotationRevision + ":" + options.annotationKey);
    return layer.key() != previousKey;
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
