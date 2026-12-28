package app.simulation;

import app.Main.ReferenceEditorApp;
import app.ui.EditorSessionManager;
import humankit.ui.HumanLaunchContributor;
import machinekit.process.perception.LaserProfileSessionProvider;
import machinekit.ui.CncWorkbench;
import simkit.runtime.SimulationRuntime;
import simkit.ui.LiveControls;
import simkit.ui.MachineControlModel;
import simkit.ui.SimulationWorkbench;

/** Simulation lifecycle, background build/stop jobs, kinematic preview, and runtime polling for `ReferenceEditorApp`. */
class SimulationSessionController {
  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public static function prepare(app:ReferenceEditorApp, ?after:() -> Void):Void {
    final state = app.simState;
    SimulationWorkbench.existingMachineControlPanel(app)?.commitGesture();
    app.closeGeometryPreview("the simulation is being built");
    if (state.simulationBuild != null) return;
    final stop = state.simulationStop;
    if (stop != null) {
      // Releasing the last simulation shuts down planning for the whole process, so a new one must not overlap it.
      if (stop.isDetached()) state.prepareAfterSimulationStop = () -> prepare(app, after);
      return;
    }
    #if !wasm
    if (app.simulation.supportsBackgroundBuild(app.scene, app.session)) {
      state.resumeAfterSimulationBuild = app.simulation.isRunning();
      state.afterSimulationBuild = after;
      final job = SimulationBuildJob(app.simulation, app.sensors, app.scene, app.session, app.hostContext?.events);
      state.simulationBuild = job;
      state.simulationBuildPhase = job.control.currentPhase();
      app.invalidateView();
      return;
    }
    #end
    if (app.simulation.rebuild(app.sensors, app.scene, app.session)) {
      app.log("Shared simulation configuration applied");
      if (after != null) after();
    } else {
      app.log("Simulation rebuild rejected: " + app.simulation.error);
    }
  }

  public static function cancelBuild(app:ReferenceEditorApp):Void {
    app.simState.simulationBuild?.control?.cancel();
    app.invalidateView();
  }

  public static function stop(app:ReferenceEditorApp):Void {
    final state = app.simState;
    if (state.kinematicPreview != null) {
      app.closeGeometryPreview();
      EditorSessionManager.leaveSimulationMode(app);
      app.invalidateView();
      return;
    }
    if (state.simulationStop != null || state.simulationBuild != null || !app.simulation.isActive()) return;
    state.simulationStop = SimulationStopJob(app.simulation, app.hostContext?.events);
    app.invalidateView();
  }

  /** Returns to Design as soon as the simulation is detached, and keeps the job until its native resources are released. */
  public static function pollStop(app:ReferenceEditorApp):Void {
    final state = app.simState;
    final job = state.simulationStop;
    if (job == null) return;
    final wasDetached = job.isDetached();
    try {
      final released = job.poll();
      if (!wasDetached && job.isDetached()) {
        app.log("Returned to design mode");
        EditorSessionManager.leaveSimulationMode(app);
        app.invalidateView();
      }
      // The job wakes the host when a worker phase ends, so waiting asks for no frames.
      if (!released) return;
      state.simulationStop = null;
    } catch (error:Exception) {
      state.simulationStop = null;
      state.prepareAfterSimulationStop = null;
      try app.simulation.recoverFailedStop() catch (recovery:Exception) app.log("Simulation stop recovery failed: "
        + '$recovery');
      app.reportFailure("Simulation stop failed: " + '$error');
    }

    app.invalidateView();
    final close = state.closeAfterSimulationStop;
    final prepareNext = state.prepareAfterSimulationStop;
    state.closeAfterSimulationStop = null;
    state.prepareAfterSimulationStop = null;
    if (close != null) close();
    else if (prepareNext != null) prepareNext();
  }

  /** Waits for a stopped simulation's native release, which may still use the document it ran. */
  public static function finishStop(app:ReferenceEditorApp):Void {
    while (app.simState.simulationStop != null) {
      pollStop(app);
      if (app.simState.simulationStop != null) std.time.Clock.sleep(0.001);
    }
  }

  public static function clear(app:ReferenceEditorApp):Void {
    finishStop(app);
    app.simulation.clear();
  }

  public static function pollBuild(app:ReferenceEditorApp):Void {
    final state = app.simState;
    final job = state.simulationBuild;
    if (job == null) return;
    if (!job.isFinished()) {
      // The job wakes the host when its phase changes or it finishes, so waiting asks for no frames.
      final phase = job.control.currentPhase();
      if (phase != state.simulationBuildPhase) {
        state.simulationBuildPhase = phase;
        app.invalidateView();
      }
      return;
    }
    final after = state.afterSimulationBuild;
    final resume = state.resumeAfterSimulationBuild;
    state.simulationBuild = null;
    state.afterSimulationBuild = null;
    var prepared:Null<SimulationRuntime> = null;
    try {
      prepared = job.take();
      app.simulation.installPrepared(prepared, app.scene);
      prepared = null;
      app.console.clearFailure();
      app.log("Shared simulation configuration applied");
      if (after != null) after();
      else if (resume) app.simulation.start();
    } catch (error:Exception) {
      prepared?.dispose();
      if (job.control.isCancelled()) app.log("Cancelled simulation preparation");
      else app.reportFailure("Simulation rebuild rejected: " + '$error');
    }

    app.invalidateView();
  }

  /** Polls active simulation playback, kinematic preview, printer link, mission/laser diagnostics, and live controls. */
  public static function pollRuntime(app:ReferenceEditorApp):Void {
    final state = app.simState;
    final preview = state.kinematicPreview;
    if (preview != null) {
      final transport = state.previewTransport;
      transport?.advance();
      preview.present();
      app.invalidateView();
      if (preview.needsFrame() && app.hostContext != null) app.hostContext.requestFrame();
    }
    if (state.simulationStop == null && app.simulation.isActive() && app.simulation.isRunning()) {
      app.simulation.pump();
      app.hostContext?.requestFrame();
    }
    CncWorkbench.existingPrinter(app)?.poll();
    final missionStatus = app.missionController.status();
    final missionFailure = missionStatus?.progress?.failure;
    if (missionFailure != state.reportedMissionFailure) {
      state.reportedMissionFailure = missionFailure;
      if (missionFailure != null) app.log("Mission failed: " + missionFailure);
    }
    final laserHost = LaserProfileSessionProvider.host(app.simulation);
    final laserFailure = laserHost?.failure;
    if (laserFailure != state.reportedLaserFailure) {
      state.reportedLaserFailure = laserFailure;
      if (laserFailure != null) app.reportFailure("Laser profiler: " + laserFailure);
    }
    if (HumanLaunchContributor.advancePreview(app, app.scene)) app.hostContext?.requestFrame();
    for (text in app.scene.takeLiveDisplayNotices()) app.log(text);
    if (app.scene.hasLiveDisplays()
      && app.scene.advanceLiveDisplays(LiveControls(MachineControlModel.axes(app.session),
      state.simulationStop == null ? LiveControls.simulated(app.simulation) : null))
      && app.hostContext != null) {
      app.hostContext.requestFrame();
    }
    final jogs = app.scene.takeLiveJogs();
    if (jogs.length > 0) app.session.applyLiveJogs(jogs);
  }
}
