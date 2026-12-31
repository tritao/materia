package materia.sim.ui;

import haxeon.platform.event.EventPump;
import materia.sim.ui.PlaybackRuntime.StoppableSimulation;
import std.Observable;
import std.thread.Guarded;
#if !wasm
import std.thread.Thread;
#end

private class SimulationStopState {
  public var ready = false;
  public var failure:Null<String> = null;

  public function new() {}
}

/**
 * Joins playback, detaches on the UI owner, then releases native resources on a worker. The scene is free to edit once
 * `isDetached`; closing the app or its documents, and building another simulation, must wait until `poll` returns true.
 */
class SimulationStopJob implements Observable {
  final simulation:StoppableSimulation;
  /** Woken when a worker phase ends, so an idle host polls at once; null without a host. */
  final events:Null<EventPump>;
  // Shared with the worker under `state`, so views track only `detached`.
  @:unobservable final state = Guarded(SimulationStopState());
  // Only the scene/RobotWorld owner uses these two.
  @:unobservable var releasing = false;
  var detached = false;

  public function new(simulation:StoppableSimulation, ?events:EventPump) {
    this.simulation = simulation;
    this.events = events;
    simulation.beginStop();
    launch(() -> simulation.quiesceForStop());
  }

  function launch(action:() -> Void):Void {
    state.withVoid(s -> s.ready = false);
    function work():Void {
      var problem:Null<String> = null;
      try action() catch (error:Exception) problem = '$error';
      finish(problem);
    }
    #if wasm
    work();
    #else
    Thread.spawn("SimulationStopJob", work);
    #end
  }

  /** Wakes the host before the lock is released: once the owner sees `ready` it may shut the host's event queue down. */
  function finish(problem:Null<String>):Void {
    state.withVoid(s -> {
      if (problem != null) s.failure = problem;
      s.ready = true;
      #if !wasm
      if (events != null) events.post(() -> {});
      #end
    });
  }

  /** Whether the scene and RobotWorld no longer hold the simulation, though its native resources may still be in release. */
  public function isDetached():Bool return detached;

  /**
   * Called only on the scene/RobotWorld owner. Never waits for a worker. True once every native resource is released;
   * throws what failed.
   */
  public function poll():Bool {
    final snapshot = state.with(s -> {complete: s.ready, problem: s.failure});
    if (!snapshot.complete) return false;
    final problem = snapshot.problem;
    if (problem != null) throw problem;
    if (releasing) return true;
    final releases:Array<() -> Void> = [];
    var detachFailure:Null<String> = null;
    try simulation.clearWithReleases(releases) catch (error:Exception) detachFailure = '$error';
    releasing = true;
    // A detach that failed part way may leave the simulation in the scene; the owner recovers it when this poll throws.
    detached = detachFailure == null;
    launch(() -> {
      var first = detachFailure;
      for (release in releases) {
        try release() catch (error:Exception) if (first == null) first = '$error';
      }
      if (first != null) throw first;
    });
    return false;
  }

  /** App close waits before freeing the document or process-wide runtime. */
  public function close():Void {
    while (!poll()) std.time.Clock.sleep(0.001);
  }
}
