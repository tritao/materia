package materia.machine.sim.ui;

import haxeon.platform.event.EventPump;
import materia.machine.sim.runtime.RobotSources.PreparedRobotModel;
import materia.machine.sim.runtime.SimulationRuntime;
import materia.machine.sim.ui.ApplicationSimulation.SensorRobotSource;
import materia.project.scene.ProjectLoadControl;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;
import materia.sim.ui.PlaybackRuntime.SimulationBuildHandle;
import std.thread.Guarded;
#if !wasm
import std.thread.Thread;
#end

/** A load control that wakes an idle host when its worker reports a new phase or finishes; silent without a host. */
class WakingSimulationLoadControl extends ProjectLoadControl {
  final wakeEvents:Guarded<Null<EventPump>>;

  public function new(?events:EventPump) {
    super();
    wakeEvents = Guarded(events);
  }

  /** Wakes the host, if there is one. The browser runs every animation frame, so it needs none. */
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

private class SimulationBuildState {
  public var finished = false;
  public var result:Null<SimulationRuntime> = null;
  public var failure:Null<String> = null;

  public function new() {}
}

/** Prepares an isolated simulation while the editor continues rendering and handling input. */
class SimulationBuildJob implements SimulationBuildHandle {
  /** Wakes the host when preparation reports a phase or finishes, so an idle host polls at once. */
  public final control:WakingSimulationLoadControl;
  public final startedAt:Float = std.time.Clock.unixTime();
  final state = Guarded(SimulationBuildState());

  public function new(final source:SimulationRuntime,
      configuration:SensorConfiguration,
      scene:SimulationSceneHost,
      session:SimulationProjectHost,
      ?events:EventPump) {
    control = WakingSimulationLoadControl(events);
    final self = this;
    // Collect editable models on the owner thread: robotModels updates the configuration's
    // current selection and caches while resolving the complete set of robots.
    final robots = SensorRobotSource(configuration);
    var models:Null<Array<PreparedRobotModel>> = null;
    var captureFailure:Null<String> = null;
    try models = robots.robotModels() catch (error:Exception) captureFailure = '$error';
    final initialFailure = captureFailure;
    function prepare():Void {
      final target = source.preparationTarget();
      var problem:Null<String> = null;
      try {
        final failure = initialFailure;
        if (failure != null) throw failure;
        if (!target.build(robots, scene, session, false, self.control, models)) {
          throw target.error ?? "Simulation rebuild failed";
        }
        self.control.throwIfCancelled();
        target.detachPreparedRobots();
      } catch (error:Exception) {
        problem = '$error';
        target.dispose();
      }
      self.state.withVoid(s -> {
        s.result = problem == null ? target : null;
        s.failure = problem;
        s.finished = true;
        // Woken before the lock is released: once the owner sees `finished` it may shut the host's event queue down.
        self.control.wake();
      });
    }
    #if wasm
    prepare();
    #else
    Thread.spawn("SimulationBuildJob", materia.sim.SimulationAcceptance.bindCurrentScope(prepare));
    #end
  }

  public function loadControl():ProjectLoadControl return control;

  public function install(scene:SimulationSceneHost):Void {
    var prepared:Null<SimulationRuntime> = null;
    try {
      prepared = take();
      source.installPrepared(prepared, scene);
    } catch (error:Exception) {
      prepared?.dispose();
      throw error;
    }
  }

  public function isFinished():Bool return state.with(s -> s.finished);

  public function take():SimulationRuntime {
    final outcome = state.with(s -> {
      final out = {target: s.result, problem: s.failure};
      s.result = null;
      out;
    });
    final problem = outcome.problem;
    if (problem != null) throw problem;
    final target = outcome.target;
    if (target == null) throw "Simulation preparation produced no result";
    if (control.isCancelled()) {
      target.dispose();
      throw ProjectLoadControl.CANCELLED;
    }
    return target;
  }

  /** Closing waits for the builder before releasing the document it reads. */
  public function close():Void {
    control.cancel();
    while (!isFinished()) std.time.Clock.sleep(0.001);
    try take().dispose() catch (_:Exception) {}
  }
}
