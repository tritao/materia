package materia.sim.ui;

import app.core.ui.SceneSurface;
import haxeon.platform.event.EventPump;
import materia.project.scene.ProjectLoadControl;
import materia.scene.SceneRenderer;
import materia.sim.SimulationFidelity;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.runtime.SimulationPoseVisual;
import materia.sim.ui.FidelityPanel.FidelityPreviewCursorState;
import materia.sim.ui.FidelityPanel.GeometryPreviewCursor;
import materia.sim.ui.SimulationControlSurface.SimulationFrameSummary;

/** The poses of one presented frame of a simulation or geometry preview. */
interface PlaybackFrame extends SimulationFrameSummary {
  public final environment:Array<SimulationPoseVisual>;
}

/** A simulation whose native resources are released off the UI thread; see `SimulationStopJob`. */
interface StoppableSimulation {
  /** Keeps the last frame to show while the simulation is released. */
  public function beginStop():Void;
  /** Joins playback; runs on a worker. */
  public function quiesceForStop():Void;
  /** Detaches on the scene owner, leaving the native releases in `releases`. */
  public function clearWithReleases(releases:Null<Array<() -> Void>>):Void;
}

/** A simulation being built away from the UI thread. */
interface SimulationBuildHandle {
  /** Reports the build's phase and cancels it. */
  public function loadControl():ProjectLoadControl;
  public function isFinished():Bool;
  /** Puts the finished simulation into `scene`; throws what failed. */
  public function install(scene:SimulationSceneHost):Void;
  /** Cancels and waits for the builder. */
  public function close():Void;
}

/** An open geometry preview, which moves the scene without running a simulation. */
interface GeometryPreview extends std.Disposable {
  public function cursor():GeometryPreviewCursor;
  public function cursorSummary():FidelityPreviewCursorState;
  public function isPlaying():Bool;
  public function needsFrame():Bool;
  public function statusText():String;
  public function stockTime():Float;
  public function present():Void;
  /** The frame at the cursor. */
  public function capture():PlaybackFrame;
}

/**
 * The simulation of one editor host, as `SimulationSessionController` and `SimulationPlaybackAdapter` drive it.
 * It reads whatever else configures the simulation from its own document.
 */
interface PlaybackRuntime extends StoppableSimulation {
  public function surface():SimulationControlSurface;
  public function timestep():Float;
  public function setTimestep(value:Float):Void;
  public function worldStatusLabel():String;
  public function previewBlock(level:SimulationFidelity, project:SimulationProjectHost):Null<String>;
  /** Whether the document or its configuration changed since the simulation was built. */
  public function pending(scene:SceneSurface):Bool;
  public function rebuild(scene:SceneSurface, project:SimulationProjectHost):Bool;
  public function supportsBackgroundBuild(scene:SimulationSceneHost, project:SimulationProjectHost):Bool;
  public function startBuild(scene:SimulationSceneHost, project:SimulationProjectHost,
      events:Null<EventPump>):SimulationBuildHandle;
  public function recoverFailedStop():Void;
  public function clear():Void;
  public function pump():Void;
  public function captureFrame():PlaybackFrame;
  public function openGeometryPreview(project:SimulationProjectHost, scene:SimulationSceneHost):GeometryPreview;
  /** Writes what the simulation marks read-only back into the document's editing surfaces. */
  public function syncReadOnlyState():Void;
  public function setSensorRendererFactory(escaping factory:() -> SceneRenderer):Void;
  public function shutdownPlanners():Void;
  /** Releases the simulation and its world. */
  public function dispose():Void;
}
