package app;

import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.fs.WatchEvent;
import std.fs.Watcher;
import std.thread.Mutex;
import std.thread.Thread;
#end

typedef PendingHxonChanges = {
  final paths:Array<String>;
  final rescan:Bool;
}

/**
 * Zero-polling native OS file watcher for open HXON document trees, backed by `std.fs.Watcher`
 * (`inotify` / `ReadDirectoryChangesW` / `FSEvents`).
 *
 * A single background thread blocks inside `Watcher.wait(-1)` and wakes the UI event loop via
 * `onWake` only when a `.hxon` file changes or an OS rescan is requested. Calling `stop()` /
 * `dispose()` wakes the worker, waits for it to exit, and closes the native handle cleanly.
 */
class HxonFileWatcher implements std.Disposable {
  static final EXCLUDED_DIRS = ["build", ".git", "out", "node_modules", "vendor"];

  final onWake:Null<() -> Void>;
  var watchedDirs:Array<String> = [];
  var closed:Bool = false;

  #if !wasm
  final mutex = new Mutex();
  var watcher:Null<Watcher> = null;
  var worker:Null<Thread<Void>> = null;
  var stopping:Bool = false;
  var pendingPaths:Array<String> = [];
  var pendingRescan:Bool = false;
  #end

  public function new(?onWake:() -> Void) {
    this.onWake = onWake;
  }

  /** Whether a live OS watch is currently active. */
  public function isWatching():Bool {
    #if wasm
    return false;
    #else
    return watcher != null && !closed;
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
    {
      mutex.acquire();
      defer mutex.release();
      stopping = false;
      pendingPaths = [];
      pendingRescan = false;
      watcher = opened;
      watchedDirs = next;
    }
    worker = Thread.spawn("hxon-watcher", () -> runLoop(opened));
    return true;
    #end
  }

  /** Drain queued `.hxon` path changes accumulated by the watcher thread since the last call. */
  public function takePending():PendingHxonChanges {
    #if wasm
    return {paths: [], rescan: false};
    #else
    mutex.acquire();
    defer mutex.release();
    final paths = pendingPaths;
    final rescan = pendingRescan;
    pendingPaths = [];
    pendingRescan = false;
    return {paths: paths, rescan: rescan};
    #end
  }

  /** Stop the current background watch thread and close its native handle synchronously. */
  public function stop():Void {
    watchedDirs = [];
    #if !wasm
    var active:Null<Watcher> = null;
    var thread:Null<Thread<Void>> = null;
    {
      mutex.acquire();
      defer mutex.release();
      active = watcher;
      thread = worker;
      stopping = true;
      watcher = null;
      worker = null;
      pendingPaths = [];
      pendingRescan = false;
    }
    if (active != null) {
      active.wake();
      thread?.join();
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
        var shouldStop = false;
        {
          mutex.acquire();
          defer mutex.release();
          shouldStop = stopping;
        }
        if (shouldStop) break;
        if (events.length == 0) continue;
        var relevant = false;
        {
          mutex.acquire();
          defer mutex.release();
          if (!stopping) {
            for (event in events) {
              switch event {
                case Changed(path, _):
                  final text = path.toString();
                  if (text.endsWith(".hxon")) {
                    if (!pendingPaths.contains(text)) pendingPaths.push(text);
                    relevant = true;
                  }
                case Rescan:
                  pendingRescan = true;
                  relevant = true;
              }
            }
          }
        }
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
