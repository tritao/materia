package materia.sim.ui;

import app.core.ui.SceneSurface;
import app.core.ui.SimulationShellBridge;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Narrow host contract driving `SimulationSessionController` without depending on `app.EditorApp`. */
interface SimulationSessionHost {
  public function workbenchHost():WorkbenchHost;
  public function playbackRuntime():PlaybackRuntime;
  public function simulationState():SimulationHostState;
  public function simulationScene():SimulationSceneHost;
  public function simulationProject():SimulationProjectHost;
  public function sceneSurface():SceneSurface;
  public function documentGeneration():Int;
  public function eventPump():Null<EventPump>;
  public function leaveSimulationMode():Void;
  public function closeGeometryPreview(?reason:String):Void;
  public function log(message:String):Void;
  public function reportFailure(message:String):Void;
  public function clearFailure():Void;
  public function invalidateView():Void;
  public function requestFrame():Void;
  public function missionFailure():Null<String>;
  public function updateWorkbenchFrame():Void;
  /** Ends an edit a manual control of the host has open, before a simulation takes over. */
  public function commitManualControl():Void;
}

/** Simulation lifecycle, background build/stop jobs, kinematic preview, and runtime polling. */
class SimulationSessionController {
  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public static function prepare(host:SimulationSessionHost, ?after:() -> Void):Void {
    final state = host.simulationState();
    final runtime = host.playbackRuntime();
    final simulation = runtime.surface();
    host.commitManualControl();
    host.closeGeometryPreview("the simulation is being built");
    if (state.simulationBuild != null) return;
    final stop = state.simulationStop;
    if (stop != null) {
      // Releasing the last simulation shuts down planning for the whole process, so a new one must not overlap it.
      if (stop.isDetached()) state.prepareAfterSimulationStop = () -> prepare(host, after);
      return;
    }
    #if !wasm
    if (runtime.supportsBackgroundBuild(host.simulationScene(), host.simulationProject())) {
      state.resumeAfterSimulationBuild = simulation.isRunning();
      state.afterSimulationBuild = after;
      final job = runtime.startBuild(host.simulationScene(), host.simulationProject(), host.eventPump());
      state.simulationBuild = job;
      state.simulationBuildPhase = job.loadControl().currentPhase();
      host.invalidateView();
      return;
    }
    #end
    if (runtime.rebuild(host.sceneSurface(), host.simulationProject())) {
      host.log("Shared simulation configuration applied");
      if (after != null) after();
    } else {
      host.log("Simulation rebuild rejected: " + simulation.error);
    }
  }

  public static function cancelBuild(host:SimulationSessionHost):Void {
    host.simulationState().simulationBuild?.loadControl()?.cancel();
    host.invalidateView();
  }

  public static function stop(host:SimulationSessionHost):Void {
    final state = host.simulationState();
    final runtime = host.playbackRuntime();
    final simulation = runtime.surface();
    if (state.kinematicPreview != null) {
      host.closeGeometryPreview();
      host.leaveSimulationMode();
      host.invalidateView();
      return;
    }
    if (state.simulationStop != null || state.simulationBuild != null || !simulation.isActive()) return;
    state.simulationStop = SimulationStopJob(runtime, host.eventPump());
    host.invalidateView();
  }

  /** Returns to Design as soon as the simulation is detached, and keeps the job until its native resources are released. */
  public static function pollStop(host:SimulationSessionHost):Void {
    final state = host.simulationState();
    final runtime = host.playbackRuntime();
    final job = state.simulationStop;
    if (job == null) return;
    final wasDetached = job.isDetached();
    try {
      final released = job.poll();
      if (!wasDetached && job.isDetached()) {
        host.log("Returned to design mode");
        host.leaveSimulationMode();
        host.invalidateView();
      }
      // The job wakes the host when a worker phase ends, so waiting asks for no frames.
      if (!released) return;
      state.simulationStop = null;
    } catch (error:Exception) {
      state.simulationStop = null;
      state.prepareAfterSimulationStop = null;
      try runtime.recoverFailedStop() catch (recovery:Exception) host.log("Simulation stop recovery failed: "
        + '$recovery');
      host.reportFailure("Simulation stop failed: " + '$error');
    }

    host.invalidateView();
    final close = state.closeAfterSimulationStop;
    final prepareNext = state.prepareAfterSimulationStop;
    state.closeAfterSimulationStop = null;
    state.prepareAfterSimulationStop = null;
    if (close != null) close();
    else if (prepareNext != null) prepareNext();
  }

  /** Waits for a stopped simulation's native release, which may still use the document it ran. */
  public static function finishStop(host:SimulationSessionHost):Void {
    while (host.simulationState().simulationStop != null) {
      pollStop(host);
      if (host.simulationState().simulationStop != null) std.time.Clock.sleep(0.001);
    }
  }

  public static function clear(host:SimulationSessionHost):Void {
    finishStop(host);
    host.playbackRuntime().clear();
  }

  public static function pollBuild(host:SimulationSessionHost):Void {
    final state = host.simulationState();
    final simulation = host.playbackRuntime().surface();
    final job = state.simulationBuild;
    if (job == null) return;
    if (!job.isFinished()) {
      // The job wakes the host when its phase changes or it finishes, so waiting asks for no frames.
      final phase = job.loadControl().currentPhase();
      if (phase != state.simulationBuildPhase) {
        state.simulationBuildPhase = phase;
        host.invalidateView();
      }
      return;
    }
    final after = state.afterSimulationBuild;
    final resume = state.resumeAfterSimulationBuild;
    state.simulationBuild = null;
    state.afterSimulationBuild = null;
    try {
      job.install(host.simulationScene());
      host.clearFailure();
      host.log("Shared simulation configuration applied");
      if (after != null) after();
      else if (resume) simulation.start();
    } catch (error:Exception) {
      if (job.loadControl().isCancelled()) host.log("Cancelled simulation preparation");
      else host.reportFailure("Simulation rebuild rejected: " + '$error');
    }

    host.invalidateView();
  }

  /** Polls active simulation playback, kinematic preview, mission diagnostics, and workbench frame hooks. */
  public static function pollRuntime(host:SimulationSessionHost):Void {
    final state = host.simulationState();
    final runtime = host.playbackRuntime();
    final simulation = runtime.surface();
    final preview = state.kinematicPreview;
    if (preview != null) {
      final transport = state.previewTransport;
      transport?.advance();
      preview.present();
      host.invalidateView();
      if (preview.needsFrame()) host.requestFrame();
    }
    if (state.simulationStop == null && simulation.isActive() && simulation.isRunning()) {
      runtime.pump();
      host.requestFrame();
    }
    final missionFailure = host.missionFailure();
    if (missionFailure != state.reportedMissionFailure) {
      state.reportedMissionFailure = missionFailure;
      if (missionFailure != null) host.log("Mission failed: " + missionFailure);
    }
    host.updateWorkbenchFrame();
  }
}

/** Exposes a `WorkbenchHost`, its `SimulationShellBridge` and its runtime to `SimulationSessionController`. */
class BridgeSimulationSessionHost implements SimulationSessionHost {
  public function new(final host:WorkbenchHost,
      final bridge:SimulationShellBridge,
      final runtime:PlaybackRuntime,
      final state:SimulationHostState,
      final commitManual:() -> Void) {}

  public function workbenchHost():WorkbenchHost return host;
  public function playbackRuntime():PlaybackRuntime return runtime;
  public function simulationState():SimulationHostState return state;
  public function simulationScene():SimulationSceneHost
    return host.sceneSurface.extensions.get(SimulationHostServices.SCENE)
      ?? throw Exception("Scene is missing SimulationSceneHost");
  public function simulationProject():SimulationProjectHost
    return host.documentSession.extensions.get(SimulationHostServices.PROJECT)
      ?? throw Exception("Document session is missing SimulationProjectHost");
  public function sceneSurface():SceneSurface return host.sceneSurface;
  public function documentGeneration():Int return host.documentSession.generation;
  public function eventPump():Null<EventPump> return bridge.eventPump();
  public function leaveSimulationMode():Void bridge.leaveSimulationMode();
  public function closeGeometryPreview(?reason:String):Void bridge.closeGeometryPreview(reason);
  public function log(message:String):Void host.log(message);
  public function reportFailure(message:String):Void host.reportFailure(message);
  public function clearFailure():Void host.clearFailure();
  public function invalidateView():Void host.invalidateView();
  public function requestFrame():Void bridge.requestFrame();
  public function missionFailure():Null<String> return bridge.mission().report()?.failure;
  public function updateWorkbenchFrame():Void host.documentSession.workbenches().updateFrame(host);
  public function commitManualControl():Void commitManual();
}
