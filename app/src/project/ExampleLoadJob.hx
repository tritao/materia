package app.project;

import app.persistence.ExampleCatalogData.ExampleEntry;
import app.project.ProjectLoadJob.WakingLoadControl;
import materia.machine.artifacts.MachineArtifacts.MachineScene;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.RepositoryFiles;

/** Opening an example may acquire resources first, then use the ordinary project loader. */
class ExampleLoadJob {
  /** Wakes the host its `wakeOn` names when the load moves on. */
  public final control:WakingLoadControl = WakingLoadControl();
  public final startedAt:Float = std.time.Clock.unixTime();
  final entry:ExampleEntry;
  final validation:Null<SceneArtifactValidation>;
  var project:Null<ProjectLoadJob>;
  var failure:Null<String>;
  var ready:Bool = false;
  #if wasm
  var download:Null<BrowserExampleDownload>;
  #end
  public function new(entry:ExampleEntry, ?validation:SceneArtifactValidation) {
    this.entry = entry;
    this.validation = validation;
    try {
      #if wasm
      if (BrowserExamples.has(entry.id)) download = BrowserExampleDownload(entry.id, control);
      else startProject();
      #else
      startProject();
      #end
    } catch (error:Exception) {
      failure = '$error';
      ready = true;
    }
  }
  function startProject():Void {
    switch entry.kind {
      case Project(path):
        #if wasm
        var source = BrowserExamples.has(entry.id) ? BrowserExamples.source(entry.id) : path;
        project = ProjectLoadJob(source, null, control, validation);
        #else
        project = ProjectLoadJob(RepositoryFiles.resolve(path), entry.variantId, control, validation);
        #end
      default:
        ready = true;
    }
  }
  public function isFinished():Bool {
    if (ready) return true;
    #if wasm
    var pending = download;
    if (pending != null) {
      if (!pending.isFinished()) return false;
      download = null;
      try {
        pending.take();
        control.throwIfCancelled();
        startProject();
      } catch (error:Exception) {
        failure = '$error';
        ready = true;
      }
    }
    #end
    final running = project;
    return ready || (running != null && running.isFinished());
  }
  public function wasCancelled():Bool return control.isCancelled()
    || failure == ProjectLoadControl.CANCELLED || (project != null && project.wasCancelled());
  public function elapsedSeconds():Float return std.time.Clock.unixTime() - startedAt;
  public function take():Null<MachineScene> {
    if (failure != null) throw failure;
    control.throwIfCancelled();
    return project?.take();
  }
}
