package materia.project.scene;

import std.thread.Guarded;

private class ProjectLoadState {
  public var phaseText:String = "Starting";
  public var phaseStartedAt:Float;
  public var measurements:Array<{name:String, milliseconds:Float}> = [];
  public var timings:Array<{phase:String, milliseconds:Float}> = [];
  public var cancelRequested:Bool = false;
  public var running:Null<() -> Void> = null;

  public function new(startedAt:Float) {
    this.phaseStartedAt = startedAt;
  }
}

/**
 * Shared between a project load running on a worker thread and the UI thread that watches it: the worker
 * reports the current phase and registers the child process, the UI reads the phase and can cancel.
 */
class ProjectLoadControl {
  /** Thrown by a load that was cancelled; callers treat it as a normal outcome, not a failure. */
  public static inline final CANCELLED:String = "project load cancelled";

  final startedAt:Float = std.time.Clock.unixTime();
  final state:Guarded<ProjectLoadState>;

  public function new() {
    state = Guarded(ProjectLoadState(startedAt));
  }

  public function phase(text:String):Void {
    state.withVoid(s -> {
      final now = std.time.Clock.unixTime();
      s.timings.push({phase: s.phaseText, milliseconds: (now - s.phaseStartedAt) * 1000.0});
      s.phaseStartedAt = now;
      s.phaseText = text;
    });
  }

  public function measure(name:String, seconds:Float):Void {
    state.withVoid(s -> s.measurements.push({name: name, milliseconds: seconds * 1000.0}));
  }

  public function profile():{
    measurements:Array<{name:String, milliseconds:Float}>,
    totalMilliseconds:Float,
    phases:Array<{phase:String, milliseconds:Float}>
  } {
    return state.with(s -> {
      final now = std.time.Clock.unixTime();
      final values = s.timings.copy();
      values.push({phase: s.phaseText, milliseconds: (now - s.phaseStartedAt) * 1000.0});
      {measurements: s.measurements.copy(), totalMilliseconds: (now - startedAt) * 1000.0, phases: values};
    });
  }

  public function currentPhase():String return state.with(s -> s.phaseText);

  public function isCancelled():Bool return state.with(s -> s.cancelRequested);

  /** Stops the load: the running child process is killed and the worker throws CANCELLED. */
  public function cancel():Void {
    final process = state.with(s -> {
      s.cancelRequested = true;
      s.running;
    });
    if (process != null) {
      try process() catch (_:Exception) {
        // The run has already ended; the worker still sees the cancellation.
      }
    }
  }

  public function throwIfCancelled():Void {
    if (isCancelled()) throw CANCELLED;
  }

  /** Installs the execution adapter's cancellation action. Invoked outside the mutex. */
  public function attachCancellation(action:() -> Void):Void {
    final stop = state.with(s -> {
      s.running = action;
      s.cancelRequested;
    });
    if (stop) {
      try action() catch (_:Exception) {
        // The run has already ended; the worker still sees the cancellation.
      }
    }
  }

  public function detach():Void {
    state.withVoid(s -> s.running = null);
  }

  #if !wasm
  public function attachChild(process:std.process.Child):Void {
    final stop = state.with(s -> {
      s.running = () -> process.terminate();
      s.cancelRequested;
    });
    if (stop) {
      try process.terminate() catch (_:Exception) {
        // The child has already exited; the worker still sees the cancellation.
      }
    }
  }

  #end
}
