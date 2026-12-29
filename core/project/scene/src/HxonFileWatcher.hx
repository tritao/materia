package materia.project.scene;

import std.collections.ReadonlyArray;
import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.fs.WatchEvent;
import std.fs.Watcher;
import std.thread.Guarded;
import std.thread.Thread;
#end

typedef PendingHxonChanges = {
  final paths:Array<String>;
  final rescan:Bool;
}

#if !wasm
private class HxonWatcherState {
  public var watcher:Null<Watcher> = null;
  public var worker:Null<Thread<Void>> = null;
  public var stopping:Bool = false;
  public var pendingPaths:Array<String> = [];
  public var pendingRescan:Bool = false;

  public function new() {}
}
#end

/**
 * Zero-polling native OS file watcher for open HXON document trees, backed by `std.fs.Watcher`
 * (`inotify` / `ReadDirectoryChangesW` / `FSEvents`).
 *
 * A single background thread blocks inside `Watcher.wait(-1)` and wakes the UI event loop via
 * `onWake` only when a `.hxon` file changes or an OS rescan is requested. Calling `stop()` /
 * `dispose()` wakes the worker, waits for it to exit, and closes the native handle cleanly.
 */
class HxonFileWatcher implements std.Disposable {
  static final EXCLUDED_DIRS:ReadonlyArray<String> = ["build", ".git", "out", "node_modules", "vendor"];

  final onWake:Null<() -> Void>;
  var watchedDirs:Array<String> = [];
  var closed:Bool = false;

  #if !wasm
  final state = Guarded(HxonWatcherState());
  #end

  public function new(?onWake:() -> Void) {
    this.onWake = onWake;
  }

  /** Whether a live OS watch is currently active. */
  public function isWatching():Bool {
    #if wasm
    return false;
    #else
    return !closed && state.with(s -> s.watcher != null);
    #end
  }

  /** Canonical directories currently being watched. */
  public function directories():Array<String> return watchedDirs.copy();

  /**
   * Watch `directories` recursively for `.hxon` changes. Passing the same canonical set is a
   * no-op; passing an empty array stops watching. Returns true when at least one watch is active.
   */
  public function watch(directories:Array<String>):Bool {
    if (closed) return false;
    final next = normalizeDirectories(directories);
    if (sameList(watchedDirs, next)) return isWatching();
    stop();
    if (next.length == 0) return false;
    #if wasm
    return false;
    #else
    final opened = switch Watcher.open() {
      case Ok(w): w;
      case Err(_): return false;
    };
    var added = 0;
    for (dir in next) {
      if (opened.add(Path.of(dir), true).isOk()) {
        added++;
        for (excluded in EXCLUDED_DIRS) {
          final sub = Path.of(dir).join(excluded);
          if (Files.metadata(sub.toString()).isOk()) _ = opened.exclude(sub);
        }
      }
    }
    if (added == 0) {
      opened.close();
      return false;
    }
    watchedDirs = next;
    state.withVoid(s -> {
      s.stopping = false;
      s.pendingPaths = [];
      s.pendingRescan = false;
      s.watcher = opened;
      s.worker = Thread.spawn("hxon-watcher", () -> runLoop(opened));
    });
    return true;
    #end
  }

  /** Drain queued `.hxon` path changes accumulated by the watcher thread since the last call. */
  public function takePending():PendingHxonChanges {
    #if wasm
    return {paths: [], rescan: false};
    #else
    return state.with(s -> {
      final out:PendingHxonChanges = {paths: s.pendingPaths, rescan: s.pendingRescan};
      s.pendingPaths = [];
      s.pendingRescan = false;
      out;
    });
    #end
  }

  /** Stop the current background watch thread and close its native handle synchronously. */
  public function stop():Void {
    watchedDirs = [];
    #if !wasm
    final detached = state.with(s -> {
      final out = {active: s.watcher, thread: s.worker};
      s.stopping = true;
      s.watcher = null;
      s.worker = null;
      s.pendingPaths = [];
      s.pendingRescan = false;
      out;
    });
    final active = detached.active;
    if (active != null) {
      active.wake();
      detached.thread?.join();
      active.close();
    }
    #end
  }

  public function dispose():Void {
    closed = true;
    stop();
  }

  #if !wasm
  function runLoop(active:Watcher):Void {
    try {
      while (true) {
        final events = active.wait(-1.0);
        if (state.with(s -> s.stopping)) break;
        if (events.length == 0) continue;
        final relevant = state.with(s -> {
          if (s.stopping) return false;
          var changed = false;
          for (event in events) {
            switch event {
              case Changed(path, _):
                final text = path.toString();
                if (text.endsWith(".hxon")) {
                  if (!s.pendingPaths.contains(text)) s.pendingPaths.push(text);
                  changed = true;
                }
              case Rescan:
                s.pendingRescan = true;
                changed = true;
            }
          }
          changed;
        });
        if (relevant && onWake != null) onWake();
      }
    } catch (_:Exception) {
      // Watcher closed or OS watch failed; exit thread cleanly.
    }
  }
  #end

  static function normalizeDirectories(directories:Array<String>):Array<String> {
    final result:Array<String> = [];
    for (raw in directories) {
      if (raw == null || raw.trim() == "") continue;
      final isDir = switch Files.metadata(raw) {
        case Ok(meta): meta.isDirectory();
        case Err(_): false;
      };
      if (!isDir) continue;
      final canonical = switch Files.canonical(raw) {
        case Ok(p): p.toString();
        case Err(_): raw;
      };
      if (!result.contains(canonical)) result.push(canonical);
    }
    result.sort((a, b) -> std.Comparison.compare(a, b));
    return result;
  }

  static function sameList(a:Array<String>, b:Array<String>):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
