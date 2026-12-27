package app.project;

import haxeon.ui.docking.DockWorkspaceSnapshot;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspacePersistence;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspaceSnapshotCodec;
#if !wasm
import std.thread.Monitor;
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
private class WorkspaceSaveState {
  public var pending:Null<DockWorkspaceSnapshot> = null;
  public var requestedGeneration = 0;
  public var completedGeneration = 0;
  public var errorGeneration = 0;
  public var reportedErrorGeneration = 0;
  public var lastError:Null<String> = null;
  public var urgent = false;
  public var closing = false;
  public var exited = false;

  public function new() {}
}

/** Coalesces workspace changes and serializes/writes them away from the UI thread. */
class WorkspaceSaveWorker {
  static inline final QUIET_SECONDS = 0.15;

  final storage:DockWorkspacePersistence;
  final key:String;
  final monitor = new Monitor(new WorkspaceSaveState());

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
    return monitor.with((s, cond) -> {
      while (s.completedGeneration < generation && !s.exited) cond.wait();
      var error = s.errorGeneration >= generation ? s.lastError : null;
      if (error != null) s.reportedErrorGeneration = s.errorGeneration;
      error;
    });
  }

  /** Returns each background failure once, for reporting on the UI thread. */
  public function takeError():Null<String> {
    return monitor.with((s, _) -> {
      var error = s.errorGeneration > s.reportedErrorGeneration ? s.lastError : null;
      s.reportedErrorGeneration = s.errorGeneration;
      error;
    });
  }

  /** Wait for the normal quiet period and every queued encode/write; do not request an extra save. */
  public function awaitIdle():Void {
    monitor.withVoid((s, cond) -> {
      while (s.completedGeneration < s.requestedGeneration && !s.exited) cond.wait();
    });
  }

  /** Includes work already removed from pending but still being encoded or written. */
  public function isIdle():Bool
    return monitor.with((s, _) -> s.pending == null && s.completedGeneration == s.requestedGeneration);

  /** Flushes pending work and joins the worker before the editor is destroyed. */
  public function close():Null<String> {
    return monitor.with((s, cond) -> {
      s.closing = true;
      s.urgent = true;
      cond.broadcast();
      while (!s.exited) cond.wait();
      s.lastError;
    });
  }

  function enqueue(snapshot:DockWorkspaceSnapshot, immediate:Bool):Int {
    if (snapshot == null) throw "Cannot save a null workspace snapshot";
    return monitor.with((s, cond) -> {
      if (s.closing) throw "Workspace save worker is closed";
      s.pending = snapshot;
      s.requestedGeneration++;
      if (immediate) s.urgent = true;
      var generation = s.requestedGeneration;
      cond.broadcast();
      generation;
    });
  }

  function run():Void {
    while (true) {
      final next = monitor.with((s, cond) -> {
        while (s.pending == null && !s.closing) cond.wait();
        if (s.pending == null && s.closing) {
          s.exited = true;
          cond.broadcast();
          return {stop: true, snapshot: (null: Null<DockWorkspaceSnapshot>), generation: 0};
        }
        if (!s.urgent && !s.closing) {
          var observed = s.requestedGeneration;
          var deadline = std.time.Clock.unixTime() + QUIET_SECONDS;
          while (!s.urgent && !s.closing && s.requestedGeneration == observed) {
            var remaining = deadline - std.time.Clock.unixTime();
            if (remaining <= 0) break;
            cond.wait(remaining);
          }
          if (s.requestedGeneration != observed && !s.urgent && !s.closing) {
            return {stop: false, snapshot: (null: Null<DockWorkspaceSnapshot>), generation: 0};
          }
        }
        var snapshot = s.pending;
        var generation = s.requestedGeneration;
        s.pending = null;
        s.urgent = false;
        {stop: false, snapshot: snapshot, generation: generation};
      });
      if (next.stop) return;
      final snapshot = next.snapshot;
      if (snapshot == null) continue;

      var error:Null<String> = null;
      try storage.save(key, DockWorkspaceSnapshotCodec.encode(snapshot));
      catch (failure:Exception) error = '$failure';

      monitor.withVoid((s, cond) -> {
        s.completedGeneration = next.generation;
        if (error != null) {
          s.lastError = error;
          s.errorGeneration = next.generation;
        } else {
          s.lastError = null;
        }
        cond.broadcast();
      });
    }
  }
}
#end
