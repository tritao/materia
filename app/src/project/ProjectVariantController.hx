package app.project;

import app.project.ProjectLoadJob.WakingLoadControl;
import app.simulation.ApplicationSimulation;
import haxeon.platform.event.EventPump;
import projectkit.scene.ProjectLoadingStatus;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.ProjectVariants;
import projectkit.scene.ProjectVariants.ProjectVariant;
import std.Observable;

typedef ProjectVariantState = {
  var variants:Array<ProjectVariant>;
  var selected:Null<String>;
  var summary:String;
  /** The installed variant's label, or null when none of `variants` is installed. */
  var activeLabel:Null<String>;
  var switchAllowed:Bool;
  var simulationActive:Bool;
  var loading:Bool;
  var status:String;
  var error:Null<String>;
  /** Counts requested switches, so a list can go back to `selected` when one is refused, cancelled or fails. */
  var attempt:Int;
}

/** Prepares a replacement without disturbing the installed scene or its selection. */
class ProjectVariantController implements Observable {
  final session:ProjectDocumentSession;
  final simulation:ApplicationSimulation;
  final requestChange:(Void -> Void) -> Void;
  final changed:() -> Void;
  final installed:() -> Void;
  final blocked:() -> Bool;
  final events:Null<() -> Null<EventPump>>;
  var generation = -1;
  var variants:Array<ProjectVariant> = [];
  @:allow(tests.HeadlessEditorProfile) var failure:Null<String> = null;
  var loading:Null<ProjectLoadJob> = null;
  var loadingPhase:String = "";
  var loadingElapsedSeconds:Int = 0;
  var loadingCancelling:Bool = false;
  var reference:Null<String>;
  var loadGeneration = -1;
  var loadingLabel = "";
  var targetSelection:Null<String>;
  /** Whether the view lists what the other variants are, so they can be compared without loading them. */
  public var comparing = false;
  var attempt = 0;
  var requested = "";
  /** The load behind `failure`, or null when the list of variants itself could not be read. */
  var failedLoad:Null<{id:String, target:Null<String>}> = null;

  public function new(session:ProjectDocumentSession,
      simulation:ApplicationSimulation,
      requestChange:(Void -> Void) -> Void,
      changed:() -> Void,
      installed:() -> Void,
      blocked:() -> Bool,
      ?events:() -> Null<EventPump>) {
    this.session = session;
    this.simulation = simulation;
    this.requestChange = requestChange;
    this.changed = changed;
    this.installed = installed;
    this.blocked = blocked;
    this.events = events;
  }
  public function update():Void sync();

  public function isLoading():Bool return loading != null;
  public function loadingStatus():Null<ProjectLoadingStatus> {
    if (loading == null) return null;
    return {
      title: "Opening " + loadingLabel,
      phase: loadingPhase,
      elapsedSeconds: loadingElapsedSeconds,
      cancelling: loadingCancelling
    };
  }
  public function requestCancel():Void {
    var task = loading;
    if (task == null) return;
    task.control.phase("Cancelling");
    task.control.cancel();
    syncLoadingStatus();
    changed();
  }
  public function dismissFailure():Void {
    failure = null;
    failedLoad = null;
    changed();
  }

  /** Repeats what failed: the load, or reading the project's variants. */
  public function retry():Void {
    final again = failedLoad;
    if (again != null) {
      select(again.id, again.target);
      return;
    }
    generation = -1;
    sync();
    changed();
  }
  function sync():Void {
    if (generation == session.generation) return;
    generation = session.generation;
    variants = [];
    failure = null;
    failedLoad = null;
    var path = session.projectReference;
    if (path != null && !ProjectSourceLoader.isPrebuilt(path)) {
      try variants =
        ProjectVariants.read(path) catch (error:Exception) failure = '$error';
    }
  }
  public function snapshot():ProjectVariantState {
    var selected = session.projectVariant, summary = "", activeLabel:Null<String> = null;
    for (variant in variants) {
      if (variant.id == selected) {
        summary = variant.summary;
        activeLabel = variant.label;
      }
    }
    return {
      variants: variants.copy(),
      selected: selected,
      summary: summary,
      activeLabel: activeLabel,
      switchAllowed: !simulation.isActive() && loading == null && !blocked(),
      simulationActive: simulation.isActive(),
      loading: loading != null,
      status: loading == null ? "" : "Opening "
        + loadingLabel + " · " + loadingPhase + " · " + loadingElapsedSeconds + " s",
      error: failure,
      attempt: attempt
    };
  }
  public function navigation(occurrence:String):Null<materia.project.SceneSourceMap.SceneNavigation> {
    var id = app.editor.viewport.ViewportPresentation.occurrenceId(occurrence);
    var state = snapshot(), links = session.navigation;
    if (links != null) {
      for (link in links) {
        if (link.occurrence == id
          && state.variants.count(variant -> variant.id == link.variant) == 1) {
          return link;
        }
      }
    }
    return null;
  }
  public function navigate(link:materia.project.SceneSourceMap.SceneNavigation):Void {
    var declared = navigation(link.occurrence);
    if (declared == null
      || declared.variant != link.variant || declared.target != link.target) {
      throw "Unknown scene navigation";
    }
    select(link.variant, link.target);
  }
  public function select(id:String, ?target:String):Void {
    attempt++;
    var state = snapshot();
    if (!state.switchAllowed || id == state.selected) return;
    if (state.variants.count(v -> v.id == id) != 1) throw 'Unknown project variant "$id"';
    var path = session.projectReference, expectedGeneration = session.generation;
    if (path == null) return;
    final selectedPath = path;
    requestChange(() -> {
      if (simulation.isActive() || isLoading() || session.generation != expectedGeneration) return;
      reference = selectedPath;
      loadGeneration = session.generation;
      failure = null;
      failedLoad = null;
      requested = id;
      targetSelection = target;
      for (variant in variants) {
        if (variant.id == id) loadingLabel = variant.label;
      }
      final pump = events == null ? null : events();
      loading = new ProjectLoadJob(selectedPath, id, pump == null ? null : new WakingLoadControl(pump));
      syncLoadingStatus();
      changed();
    });
  }
  public function tick():Void {
    var task = loading;
    if (task == null) return;
    if (syncLoadingStatus()) changed();
    if (session.generation != loadGeneration) {
      cancel();
      return;
    }
    if (!task.isFinished()) {
      return;
    }
    loading = null;
    if (!task.wasCancelled()) {
      try {
        var candidate = task.take();
        if (simulation.isActive()) throw "Stop simulation before changing project variants";
        var path = reference;
        if (path == null) throw "Project source is missing";
        var target = targetSelection;
        if (target != null && candidate.objects.count(item -> item.id
          == ProjectSceneId.of(target)) != 1) {
          throw "Linked project occurrence is missing: " + target;
        }
        session.openGeneratedProject(candidate, path);
        if (target != null) session.scene.select(session.assemblySceneId(target));
        targetSelection = null;
        sync();
        installed();
      } catch (error:Exception) {
        failure = "Could not load project variant: " + '$error';
        failedLoad = {id: requested, target: targetSelection};
      }
    }
    changed();
  }
  public function cancel():Void {
    final task = loading;
    if (task != null) {
      task.control.cancel();
      final waking = task.control as? WakingLoadControl;
      waking?.wakeOn(null);
    }
    loading = null;
    loadingPhase = "";
    loadingElapsedSeconds = 0;
    loadingCancelling = false;
    targetSelection = null;
    changed();
  }

  function syncLoadingStatus():Bool {
    var task = loading;
    var phase = task?.control?.currentPhase() ?? "";
    var elapsed = task?.elapsedSeconds()?.toInt() ?? 0;
    var cancelling = task != null && task.control.isCancelled();
    if (phase == loadingPhase && elapsed == loadingElapsedSeconds && cancelling == loadingCancelling)
      return false;
    loadingPhase = phase;
    loadingElapsedSeconds = elapsed;
    loadingCancelling = cancelling;
    return true;
  }
}
