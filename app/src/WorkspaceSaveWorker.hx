package app;

import haxeon.ui.docking.DockWorkspaceSnapshot;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspacePersistence;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspaceSnapshotCodec;
#if !wasm
import std.thread.Condition;
import std.thread.Thread;
#end

#if wasm
/** The browser build has no worker threads yet, so each workspace change is written on the UI thread. */
class WorkspaceSaveWorker {
  final storage:DockWorkspacePersistence;
  final key:String;
  var lastError:Null<String>;
  var unreportedError = false;
  var closed = false;

  public function new(storage:DockWorkspacePersistence, key:String) {
    this.storage = storage;
    this.key = key;
  }

  public function schedule(snapshot:DockWorkspaceSnapshot):Void {
    save(snapshot);
  }

  public function saveNow(snapshot:DockWorkspaceSnapshot):Null<String> {
    save(snapshot);
    unreportedError = false;
    return lastError;
  }

  public function takeError():Null<String> {
    var error = unreportedError ? lastError : null;
    unreportedError = false;
    return error;
  }

  /** Synchronous targets have no pending background work. */
  public function awaitIdle():Void {}

  public function isIdle():Bool return true;

  public function close():Null<String> {
    closed = true;
    return lastError;
  }

  function save(snapshot:DockWorkspaceSnapshot):Void {
    if (snapshot == null) throw "Cannot save a null workspace snapshot";
    if (closed) throw "Workspace save worker is closed";
    try {
      storage.save(key, DockWorkspaceSnapshotCodec.encode(snapshot));
      lastError = null;
    } catch (failure:Exception) {
      lastError = '$failure';
      unreportedError = true;
    }
  }
}
#else
/** Coalesces workspace changes and serializes/writes them away from the UI thread. */
class WorkspaceSaveWorker {
  static inline final QUIET_SECONDS = 0.15;

  final storage:DockWorkspacePersistence;
  final key:String;
  final state = new Condition();
  var pending:Null<DockWorkspaceSnapshot>;
  var requestedGeneration = 0;
  var completedGeneration = 0;
  var errorGeneration = 0;
  var reportedErrorGeneration = 0;
  var lastError:Null<String>;
  var urgent = false;
  var closing = false;
  var exited = false;

  public function new(storage:DockWorkspacePersistence, key:String) {
    this.storage = storage;
    this.key = key;
    Thread.spawn("WorkspaceSaveWorker", run);
  }

  /** The snapshot is already detached from the live workspace model. */
  public function schedule(snapshot:DockWorkspaceSnapshot):Void {
    enqueue(snapshot, false);
  }

  /** Explicit Save waits for this snapshot to reach storage. */
  public function saveNow(snapshot:DockWorkspaceSnapshot):Null<String> {
    var generation = enqueue(snapshot, true);
    state.acquire();
    defer state.release();
    while (completedGeneration < generation && !exited) state.wait();
    var error = errorGeneration >= generation ? lastError : null;
    if (error != null) reportedErrorGeneration = errorGeneration;
    return error;
  }

  /** Returns each background failure once, for reporting on the UI thread. */
  public function takeError():Null<String> {
    state.acquire();
    defer state.release();
    var error = errorGeneration > reportedErrorGeneration ? lastError : null;
    reportedErrorGeneration = errorGeneration;
    return error;
  }

  /** Wait for the normal quiet period and every queued encode/write; do not request an extra save. */
  public function awaitIdle():Void {
    state.acquire();
    defer state.release();
    while (completedGeneration < requestedGeneration && !exited) state.wait();
  }

  /** Includes work already removed from pending but still being encoded or written. */
  public function isIdle():Bool {
    state.acquire();
    defer state.release();
    return pending == null && completedGeneration == requestedGeneration;
  }

  /** Flushes pending work and joins the worker before the editor is destroyed. */
  public function close():Null<String> {
    state.acquire();
    defer state.release();
    closing = true;
    urgent = true;
    state.broadcast();
    while (!exited) state.wait();
    return lastError;
  }

  function enqueue(snapshot:DockWorkspaceSnapshot, immediate:Bool):Int {
    if (snapshot == null) throw "Cannot save a null workspace snapshot";
    state.acquire();
    defer state.release();
    if (closing) throw "Workspace save worker is closed";
    pending = snapshot;
    requestedGeneration++;
    if (immediate) urgent = true;
    var generation = requestedGeneration;
    state.broadcast();
    return generation;
  }

  function run():Void {
    while (true) {
      var snapshot:Null<DockWorkspaceSnapshot> = null;
      var generation = 0;
      {
        state.acquire();
        defer state.release();
        while (pending == null && !closing) state.wait();
        if (pending == null && closing) {
          exited = true;
          state.broadcast();
          return;
        }
        if (!urgent && !closing) {
          var observed = requestedGeneration;
          var deadline = std.time.Clock.unixTime() + QUIET_SECONDS;
          while (!urgent && !closing && requestedGeneration == observed) {
            var remaining = deadline - std.time.Clock.unixTime();
            if (remaining <= 0) break;
            state.wait(remaining);
          }
          if (requestedGeneration != observed && !urgent && !closing) {
            continue;
          }
        }
        snapshot = pending;
        generation = requestedGeneration;
        pending = null;
        urgent = false;
      }
      if (snapshot == null) continue;

      var error:Null<String> = null;
      try storage.save(key, DockWorkspaceSnapshotCodec.encode(snapshot));
      catch (failure:Exception) error = '$failure';

      {
        state.acquire();
        defer state.release();
        completedGeneration = generation;
        if (error != null) {
          lastError = error;
          errorGeneration = generation;
        } else {
          lastError = null;
        }
        state.broadcast();
      }
    }
  }
}
#end
