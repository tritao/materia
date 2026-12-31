package app.project;

import app.headless.ProjectSourceLoader;
import haxeon.platform.event.EventPump;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.machine.artifacts.SceneArtifactValidators;
import materia.project.FileAccess;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.ProjectLoadControl;
import std.thread.Guarded;
#if !wasm
import std.thread.Thread;
#end

private class ProjectLoadJobState {
  public var finished:Bool = false;
  public var result:Null<MachineScene> = null;
  public var failure:Null<String> = null;

  public function new() {}
}

/** A load control that wakes an idle host when its worker reports a new phase or finishes; silent without a host. */
class WakingLoadControl extends ProjectLoadControl {
  final wakeEvents:Guarded<Null<EventPump>>;

  public function new(?events:EventPump) {
    super();
    wakeEvents = Guarded(events);
  }

  /**
   * Wakes `next` from now on, and once at once for anything already reported; null stops waking. After this returns the
   * worker no longer uses the previous event queue, so its host may shut down.
   */
  public function wakeOn(next:Null<EventPump>):Void {
    _ = wakeEvents.replace(next);
    wake();
  }

  /** Wakes the host, if there is one. The page runs the browser's host every animation frame, so it needs none. */
  public function wake():Void {
    #if !wasm
    wakeEvents.withVoid(events -> if (events != null) events.post(() -> {}));
    #end
  }

  override public function phase(text:String):Void {
    super.phase(text);
    wake();
  }
}

/** Builds and decodes a Materia project on a worker thread so the editor stays responsive meanwhile. */
class ProjectLoadJob {
  public final control:WakingLoadControl;
  public final startedAt:Float;
  final validation:SceneArtifactValidation;
  final state = Guarded(ProjectLoadJobState());

  #if wasm
  var programReader:Null<(String) -> std.bytes.Bytes>;
  var workerId:Int = 0;
  var artifactBytes:Null<std.bytes.Bytes>;
  var workerPhase:String = "";
  #end

  public function new(projectPath:String, ?variantId:String, ?loadControl:WakingLoadControl,
      ?sessionValidation:SceneArtifactValidation) {
    final checks = sessionValidation ?? SceneArtifactValidators.validation();
    validation = checks;
    control = loadControl ?? WakingLoadControl();
    startedAt = std.time.Clock.unixTime();
    var self = this;
    #if wasm
    try {
      if (variantId != null) throw "Browser loading cannot select a source project variant";
      if (!ProjectSourceLoader.isPrebuilt(projectPath)) throw "Browser loading requires a prebuilt .mtrg artifact";
      var metadata = switch std.fs.Files.metadata(projectPath) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (metadata == null || metadata.isDirectory()
        || metadata.size.toFloat() > 150000000) {
        throw "Project artifact is missing or too large";
      }
      control.phase("Starting preparation worker");
      var bytes = FileAccess.read(projectPath);
      artifactBytes = bytes;
      programReader = MachineArtifacts().programReader(projectPath);
      var cachedScene = MachineArtifacts.artifactLoader(checks,
        PreparedSceneCaches.current(), programReader).tryLoadCached(bytes,
        control);
      if (cachedScene != null) {
        state.withVoid(s -> {
          s.result = cachedScene;
          s.finished = true;
        });
        artifactBytes = null;
        return;
      }
      control.phase("Starting preparation worker");
      workerId = MateriaWebFiles.materia_worker_start(bytes);
      if (workerId <= 0) throw "Could not start preparation worker";
      control.attachCancellation(function() {
        MateriaWebFiles.materia_worker_cancel(self.workerId);
        self.artifactBytes = null;
        self.control.detach();
        self.state.withVoid(s -> {
          s.failure = ProjectLoadControl.CANCELLED;
          s.finished = true;
        });
      });
    } catch (error:Exception) {
      state.withVoid(s -> {
        s.failure = '$error';
        s.finished = true;
      });
    }
    #else
    Thread.spawn("ProjectLoadJob", () -> {
      var loaded:Null<MachineScene> = null;
      var problem:Null<String> = null;
      try loaded = MachineArtifacts.sourceLoader().load(projectPath,
        checks, null, self.control,
        variantId) catch (error:Exception) problem = '$error';
      self.control.phase("Waiting for the editor");
      self.state.withVoid(s -> {
        s.result = loaded;
        s.failure = problem;
        s.finished = true;
        // Woken before the lock is released: once the owner sees `finished` it may shut the host's event queue down.
        self.control.wake();
      });
    });
    #end
  }

  public function isFinished():Bool {
    #if wasm
    pollWorker();
    #end
    return state.with(s -> s.finished);
  }

  #if wasm
  function pollWorker():Void {
    if (state.with(s -> s.finished) || workerId <= 0) return;
    if (control.isCancelled()) {
      MateriaWebFiles.materia_worker_cancel(workerId);
      artifactBytes = null;
      state.withVoid(s -> {
        s.failure = ProjectLoadControl.CANCELLED;
        s.finished = true;
      });
      return;
    }
    var phase = MateriaWebFiles.materia_worker_phase(workerId);
    if (phase.status == 0) {
      var text = phase.data.toString();
      if (text != workerPhase) {
        workerPhase = text;
        control.phase(text);
      }
    }
    var status = MateriaWebFiles.materia_worker_status(workerId);
    if (status == 0) return;
    var loaded:Null<MachineScene> = null;
    var problem:Null<String> = null;
    try {
      var response = MateriaWebFiles.materia_worker_result(workerId);
      if (status != 1 || response.status != 0) throw response.data.toString();
      control.throwIfCancelled();
      var bytes = artifactBytes;
      if (bytes == null) throw "Missing artifact input";
      loaded = MachineArtifacts.artifactLoader(validation,
        PreparedSceneCaches.current(), programReader).load(bytes,
        control,
        response.data,
        true);
    } catch (error:Exception) problem = '$error';
    MateriaWebFiles.materia_worker_cancel(workerId);
    artifactBytes = null;
    control.detach();
    state.withVoid(s -> {
      s.result = loaded;
      s.failure = problem;
      s.finished = true;
    });
  }
  #end

  public function wasCancelled():Bool
    return control.isCancelled() || state.with(s -> s.failure == ProjectLoadControl.CANCELLED);

  public function elapsedSeconds():Float return std.time.Clock.unixTime() - startedAt;

  /** The loaded scene, or throws the worker's failure. Call only after isFinished(). */
  public function take():MachineScene {
    final outcome = state.with(s -> {loaded: s.result, problem: s.failure});
    final problem = outcome.problem;
    if (problem != null) throw problem;
    final loaded = outcome.loaded;
    if (loaded == null) throw "Project load finished without a result";
    return loaded;
  }
}
