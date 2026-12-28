package app.project;

import app.Main.ReferenceEditorApp;
import app.editor.chrome.ExampleCatalog;
import app.editor.chrome.ExampleCatalog.ExampleEntry;
import app.headless.ProjectManifestSnapshot;
import app.project.ProjectLoadJob.ExampleLoadJob;
import materia.project.CanonicalJson;
import projectkit.scene.ProjectLoadingStatus;
import std.json.Json;

/** Queued example/project loading, progress polling, cancellation, and Start page coordination. */
class ExampleLoadController {
  public static function queueDocument(app:ReferenceEditorApp, entry:ExampleEntry, inOwnTab:Bool,
      ?manifest:ProjectManifestSnapshot):Void {
    app.startFailure = null;
    app.projectOpenStartedAt = std.time.Clock.unixTime();
    app.projectFrameControl = null;
    clearProgress(app);
    app.startLoading = entry;
    app.startInOwnTab = inOwnTab;
    app.startManifest = manifest;
    app.startLoadDelay = 3;
    app.invalidateView();
  }

  /** CPU render completion; this measures frame submission, not monitor scan-out. */
  public static function projectFrameRendered(app:ReferenceEditorApp):Void {
    final control = app.projectFrameControl;
    if (control == null) return;
    app.projectFrameControl = null;
    println("project-open-profile " + Json.print(CanonicalJson.toJsonValue({
      openToFirstFrameMilliseconds: (std.time.Clock.unixTime() - app.projectOpenStartedAt) * 1000.0,
      loading: control.profile()
    })));
  }

  /** Opens the Start page beside the 3D view. */
  public static function showStartPage(app:ReferenceEditorApp):Void {
    if (app.workspace.get("start") == null) return;
    app.workspace.open("start", "perspective");
    app.invalidateView();
  }

  /** Queues the bundled example `id`, as its Start page card does; false when there is no such example. */
  public static function openExampleById(app:ReferenceEditorApp, id:String):Bool {
    final entry = ExampleCatalog.find(id);
    if (entry == null) {
      app.log('Unknown example "$id"');
      return false;
    }
    requestExample(app, entry);
    return true;
  }

  /** Queues a bundled example. It gets its tab once it is ready, so cancelling or failing leaves the tabs as they are. */
  public static function requestExample(app:ReferenceEditorApp, entry:ExampleEntry):Void {
    if (app.documents.blocked()) return;
    app.cancelActiveDrag();
    queueDocument(app, entry, true);
  }

  /** Stops a project build that is running for the Start page. */
  public static function cancelExampleLoad(app:ReferenceEditorApp):Void {
    final job = app.startJob;
    if (job == null) {
      app.startLoading = null;
      clearProgress(app);
      app.invalidateView();
      return;
    }
    job.control.phase("Cancelling");
    job.control.cancel();
    updateProgress(app, job);
    app.invalidateView();
  }

  /** Cancels the running project build without waiting for its worker, which no longer wakes this host. */
  public static function abandonStartJob(app:ReferenceEditorApp):Void {
    final job = app.startJob;
    if (job == null) return;
    job.control.cancel();
    job.control.wakeOn(null);
    app.startJob = null;
  }

  public static function loadingStatus(app:ReferenceEditorApp):Null<ProjectLoadingStatus> {
    final entry = app.startLoading;
    if (entry == null) return app.projectVariants.loadingStatus();
    return {
      title: "Opening " + entry.title,
      phase: app.startLoadingPhase,
      elapsedSeconds: app.startLoadingElapsedSeconds,
      cancelling: app.startLoadingCancelling
    };
  }

  public static function updateProgress(app:ReferenceEditorApp, job:Null<ExampleLoadJob>):Bool {
    final phase = job == null ? "Starting" : job.control.currentPhase();
    final elapsed = (std.time.Clock.unixTime() - app.projectOpenStartedAt).toInt();
    final cancelling = job != null && job.control.isCancelled();
    if (app.startLoadingPhase == phase && app.startLoadingElapsedSeconds == elapsed
      && app.startLoadingCancelling == cancelling) {
      return false;
    }
    app.startLoadingPhase = phase;
    app.startLoadingElapsedSeconds = elapsed;
    app.startLoadingCancelling = cancelling;
    return true;
  }

  public static function clearProgress(app:ReferenceEditorApp):Void {
    app.startLoadingPhase = "Starting";
    app.startLoadingElapsedSeconds = 0;
    app.startLoadingCancelling = false;
  }

  public static function cancelLoading(app:ReferenceEditorApp):Void {
    if (app.startLoading != null) cancelExampleLoad(app);
    else app.projectVariants.requestCancel();
  }

  public static function dismissFailure(app:ReferenceEditorApp):Void {
    app.startFailure = null;
    app.projectVariants.dismissFailure();
    app.invalidateView();
  }

  /** Advances queued example/project loading on each host tick. */
  public static function poll(app:ReferenceEditorApp):Void {
    final queued = app.startLoading;
    if (queued == null) return;
    final entry = queued;
    final job = app.startJob;
    final progressChanged = updateProgress(app, job);
    if (job != null) {
      // A project is building on its worker thread, which wakes the host when its phase changes or it finishes. Draw
      // only when the shown phase or elapsed second changes (the spinner wakes the host for its own steps).
      if (!job.isFinished()) {
        if (progressChanged && app.hostContext != null) app.hostContext.requestFrame();
      } else {
        app.startJob = null;
        app.startLoading = null;
        clearProgress(app);
        if (job.wasCancelled()) app.log("Cancelled opening " + queued.title);
        else try {
          job.control.phase("Installing the scene");
          final generated = job.take();
          TabSessionController.installQueued(app, () -> ExampleCatalog.finish(app, entry, generated));
          job.control.phase("Rendering the first project frame");
          app.projectFrameControl = job.control;
        } catch (failure:Exception) {
          app.startFailure = "Could not open " + queued.title + ": " + '$failure';
          app.log(app.startFailure);
        }
        app.invalidateView();
      }
    } else if (app.startLoadDelay > 0) {
      app.startLoadDelay--;
      app.hostContext?.requestFrame();
    } else {
      try {
        final reviewed = app.startManifest;
        if (reviewed != null) reviewed.verify(reviewed.path);
        if (TabSessionController.opensAtOnce(entry)) {
          TabSessionController.installQueued(app, () -> {
            app.startJob = ExampleCatalog.begin(app, entry);
          });
        } else {
          app.startJob = ExampleCatalog.begin(app, entry);
        }
      } catch (failure:Exception) {
        app.startFailure = "Could not open " + queued.title + ": " + '$failure';
        app.log(app.startFailure);
      }
      // Quick examples opened inside begin(); only a project leaves a job to wait for.
      if (app.startJob == null) app.startLoading = null;
      else app.startJob.control.wakeOn(app.hostContext?.events);
      app.invalidateView();
    }
  }
}
