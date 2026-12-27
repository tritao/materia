package app;

import std.thread.Mutex;

/**
 * Shared between a project load running on a worker thread and the UI thread that watches it: the worker
 * reports the current phase and registers the child process, the UI reads the phase and can cancel.
 */
class ProjectLoadControl {
  /** Thrown by a load that was cancelled; callers treat it as a normal outcome, not a failure. */
  public static inline final CANCELLED:String = "project load cancelled";

  final mutex:Mutex = new Mutex();
  var phaseText:String = "Starting";
  final startedAt:Float = std.time.Clock.unixTime();
  var phaseStartedAt:Float = std.time.Clock.unixTime();
  var measurements:Array<{name:String, milliseconds:Float}> = [];
  var timings:Array<{phase:String, milliseconds:Float}> = [];
  var cancelRequested:Bool = false;
  var running:Null<() -> Void> = null;

  public function new() {}

  public function phase(text:String):Void {
    mutex.acquire();
    defer mutex.release();
    var now = std.time.Clock.unixTime();
    timings.push({phase: phaseText, milliseconds: (now - phaseStartedAt) * 1000.0});
    phaseStartedAt = now;
    phaseText = text;
  }

  public function measure(name:String, seconds:Float):Void {
    mutex.acquire();
    defer mutex.release();
    measurements.push({name: name, milliseconds: seconds * 1000.0});
  }

  public function profile():{
    measurements:Array<{name:String, milliseconds:Float}>,
    totalMilliseconds:Float,
    phases:Array<{phase:String, milliseconds:Float}>
  } {
    mutex.acquire();
    defer mutex.release();
    var values = timings.copy();
    values.push({phase: phaseText, milliseconds: (std.time.Clock.unixTime() - phaseStartedAt) * 1000.0});
    var work = measurements.copy();
    return {measurements: work, totalMilliseconds: (std.time.Clock.unixTime() - startedAt) * 1000.0, phases: values};
  }

  public function currentPhase():String {
    mutex.acquire();
    defer mutex.release();
    return phaseText;
  }

  public function isCancelled():Bool {
    mutex.acquire();
    defer mutex.release();
    return cancelRequested;
  }

  /** Stops the load: the running child process is killed and the worker throws CANCELLED. */
  public function cancel():Void {
    var process:Null<() -> Void> = null;
    {
      mutex.acquire();
      defer mutex.release();
      cancelRequested = true;
      process = running;
    }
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
    var stop = false;
    {
      mutex.acquire();
      defer mutex.release();
      running = action;
      stop = cancelRequested;
    }
    if (stop) {
      try action() catch (_:Exception) {
        // The run has already ended; the worker still sees the cancellation.
      }
    }
  }

  public function detach():Void {
    mutex.acquire();
    defer mutex.release();
    running = null;
  }

  #if !wasm
  public function attachChild(process:std.process.Child):Void {
    var stop = false;
    {
      mutex.acquire();
      defer mutex.release();
      running = () -> process.terminate();
      stop = cancelRequested;
    }
    if (stop) {
      try process.terminate() catch (_:Exception) {
        // The child has already exited; the worker still sees the cancellation.
      }
    }
  }

  #end
}
