package app.simulation;

import machinekit.ui.MachineControlModel;

import machinekit.process.perception.LaserProfileSessionProvider;

import app.Main.ReferenceEditorApp;
import app.ui.EditorSessionManager;
import app.workbench.CncWorkbench;
import app.workbench.SimulationWorkbench;
import machinekit.ui.LiveControls;
import machinekit.ui.PrinterMirror;
import processkit.moonraker.MoonrakerStatus;

/**
 * Simulation lifecycle, background build/stop jobs, kinematic preview/runtime polling, and live printer mirror
 * coordination for `ReferenceEditorApp`.
 */
class SimulationSessionController {
  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public static function prepare(app:ReferenceEditorApp, ?after:() -> Void):Void {
    SimulationWorkbench.existingMachineControlPanel(app)?.commitGesture();
    app.closeGeometryPreview("the simulation is being built");
    if (app.simulationBuild != null) return;
    final stop = app.simulationStop;
    if (stop != null) {
      // Releasing the last simulation shuts down planning for the whole process, so a new one must not overlap it.
      if (stop.isDetached()) app.prepareAfterSimulationStop = () -> prepare(app, after);
      return;
    }
    #if !wasm
    if (app.simulation.supportsBackgroundBuild(app.scene, app.session)) {
      app.resumeAfterSimulationBuild = app.simulation.isRunning();
      app.afterSimulationBuild = after;
      final job = SimulationBuildJob(app.simulation, app.sensors, app.scene, app.session, app.hostContext?.events);
      app.setSimulationBuild(job);
      app.simulationBuildPhase = job.control.currentPhase();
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
    app.simulationBuild?.control?.cancel();
    app.invalidateView();
  }

  public static function stop(app:ReferenceEditorApp):Void {
    if (app.kinematicPreview != null) {
      app.closeGeometryPreview();
      EditorSessionManager.leaveSimulationMode(app);
      app.invalidateView();
      return;
    }
    if (app.simulationStop != null || app.simulationBuild != null || !app.simulation.isActive()) return;
    app.setSimulationStop(SimulationStopJob(app.simulation, app.hostContext?.events));
    app.invalidateView();
  }

  /** Returns to Design as soon as the simulation is detached, and keeps the job until its native resources are released. */
  public static function pollStop(app:ReferenceEditorApp):Void {
    final job = app.simulationStop;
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
      app.setSimulationStop(null);
    } catch (error:Exception) {
      app.setSimulationStop(null);
      app.prepareAfterSimulationStop = null;
      try app.simulation.recoverFailedStop() catch (recovery:Exception) app.log("Simulation stop recovery failed: "
        + '$recovery');
      app.reportFailure("Simulation stop failed: " + '$error');
    }

    app.invalidateView();
    final close = app.closeAfterSimulationStop;
    final prepareNext = app.prepareAfterSimulationStop;
    app.closeAfterSimulationStop = null;
    app.prepareAfterSimulationStop = null;
    if (close != null) close();
    else if (prepareNext != null) prepareNext();
  }

  /** Waits for a stopped simulation's native release, which may still use the document it ran. */
  public static function finishStop(app:ReferenceEditorApp):Void {
    while (app.simulationStop != null) {
      pollStop(app);
      if (app.simulationStop != null) std.time.Clock.sleep(0.001);
    }
  }

  public static function clear(app:ReferenceEditorApp):Void {
    finishStop(app);
    app.simulation.clear();
  }

  public static function pollBuild(app:ReferenceEditorApp):Void {
    final job = app.simulationBuild;
    if (job == null) return;
    if (!job.isFinished()) {
      // The job wakes the host when its phase changes or it finishes, so waiting asks for no frames.
      final phase = job.control.currentPhase();
      if (phase != app.simulationBuildPhase) {
        app.simulationBuildPhase = phase;
        app.invalidateView();
      }
      return;
    }
    final after = app.afterSimulationBuild;
    final resume = app.resumeAfterSimulationBuild;
    app.setSimulationBuild(null);
    app.afterSimulationBuild = null;
    var prepared:Null<ApplicationSimulation> = null;
    try {
      prepared = job.take();
      app.simulation.installPrepared(prepared, app.scene);
      prepared = null;
      app.lastFailure = null;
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
    final preview = app.kinematicPreview;
    if (preview != null) {
      final transport = app.previewTransport;
      transport?.advance();
      preview.present();
      app.invalidateView();
      if (preview.needsFrame() && app.hostContext != null) app.hostContext.requestFrame();
    }
    if (app.simulationStop == null && app.simulation.isActive() && app.simulation.isRunning()) {
      app.simulation.pump();
      app.hostContext?.requestFrame();
    }
    app.printerLink.poll(std.time.Clock.unixTime());
    final printerSummary = app.printerLink.summary();
    final printerConfirm = app.printerLink.confirmation;
    final printerPhase = app.printerLink.phase();
    final printerChanged = printerSummary != app.reportedPrinterSummary
      || printerConfirm != app.reportedPrinterConfirmation
      || printerPhase != app.reportedPrinterPhase;
    if (printerSummary != app.reportedPrinterSummary) app.reportedPrinterSummary = printerSummary;
    if (printerPhase != app.reportedPrinterPhase) {
      app.reportedPrinterPhase = printerPhase;
      if (app.printerLink.active() || app.printerLink.error != null) app.log(printerSummary);
    }
    if (printerConfirm != app.reportedPrinterConfirmation) app.reportedPrinterConfirmation = printerConfirm;
    if (printerChanged) {
      app.printerRevision++;
      app.invalidateView();
    }
    final missionStatus = app.missionController.status();
    final missionFailure = missionStatus?.progress?.failure;
    if (missionFailure != app.reportedMissionFailure) {
      app.reportedMissionFailure = missionFailure;
      if (missionFailure != null) app.log("Mission failed: " + missionFailure);
    }
    final laserHost = LaserProfileSessionProvider.host(app.simulation);
    final laserFailure = laserHost?.failure;
    if (laserFailure != app.reportedLaserFailure) {
      app.reportedLaserFailure = laserFailure;
      if (laserFailure != null) app.reportFailure("Laser profiler: " + laserFailure);
    }
    if (app.characterPreview != null) {
      app.characterPreview.advance(app.scene);
      app.hostContext?.requestFrame();
    }
    for (text in app.scene.takeLiveDisplayNotices()) app.log(text);
    if (app.scene.hasLiveDisplays()
      && app.scene.advanceLiveDisplays(LiveControls(MachineControlModel.axes(app.session),
      app.simulationStop == null ? LiveControls.simulated(app.simulation) : null))
      && app.hostContext != null) {
      app.hostContext.requestFrame();
    }
    final jogs = app.scene.takeLiveJogs();
    if (jogs.length > 0) app.session.applyLiveJogs(jogs);
  }

  public static function startPrinterMirror(app:ReferenceEditorApp):Void {
    final why = app.printerMirrorBlocked();
    if (why != null) throw 'Cannot mirror the machine: $why';
    app.mirrored = PrinterMirror(app.session);
    CncWorkbench.panelFor(app).mirrorNote = ReferenceEditorApp.PRINTER_MIRRORING;
  }

  public static function stopPrinterMirror(app:ReferenceEditorApp, ?why:String):String {
    final mirror = app.mirrored;
    app.mirrored = null;
    var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
    // A closed tab has no model left to put back.
    if (mirror != null) {
      for (tab in app.openTabs) {
        if (tab.session == mirror.project) {
          try {
            mirror.restore();
            note += " The model is back in its design pose.";
          } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
        }
      }
    }
    CncWorkbench.panelFor(app).mirrorNote = why == null ? null : note;
    return note;
  }

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  public static function followPrinter(app:ReferenceEditorApp, status:MoonrakerStatus):Void {
    final mirror = app.mirrored;
    if (mirror == null) return;
    var why = app.session != mirror.project ? "another document is in front" : app.printerMirrorBlocked();
    if (why == null) {
      try {
        final limit = mirror.follow(status);
        if (limit != null) {
          CncWorkbench.panelFor(app).mirrorNote = '${ReferenceEditorApp.PRINTER_MIRRORING} $limit';
          app.log(limit);
        }
      } catch (error:Exception) why = error.message;
    }
    if (why != null) app.reportFailure(stopPrinterMirror(app, why));
    app.invalidateView();
  }

  public static function printerReported(app:ReferenceEditorApp, text:String, failed:Bool):Void {
    if (failed) app.reportFailure("Printer: " + text);
    else app.log("Printer: " + text);
    app.invalidateView();
  }
}
