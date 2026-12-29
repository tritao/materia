package materia.stock;

import std.thread.Monitor;
#if !wasm
import std.thread.Thread;
#end

private class StockPreviewState {
  public var pending:Null<StockSnapshot> = null;
  public var pendingRevisions:Null<Array<Int64>> = null;
  public var finished:Array<StockPreviewUpdate> = [];
  public var busy = false;
  public var stopping = false;
  public var stopped = false;
  public var failure:Null<String> = null;

  public function new() {}
}

/**
  A `StockPreview` contoured on a worker thread, so cutting never waits for
  meshing. `refresh` hands the worker a snapshot of `source`, which costs a
  pointer per tile since tiles are shared until the next cut changes them;
  the worker restores it into a stock of its own, contours the chunks that
  changed and posts their meshes, which `take` returns on the caller's
  thread. Only the caller's thread touches `source`. In the browser, which has no
  worker thread, `refresh` contours before it returns.
 **/
class StockPreviewWorker implements std.Disposable {
  @:borrowed public final source:Stock;
  final coloring:StockColoring;
  final chunkTiles:Int;
  final monitor = Monitor(StockPreviewState());
  /** The worker's own stock and its contoured chunks; `dispose` releases them once the worker has stopped. */
  var display:Null<Stock> = null;
  var preview:Null<StockPreview> = null;

  public function new(source:Stock, coloring:StockColoring, chunkTiles:Int = 4) {
    this.source = source;
    this.coloring = coloring;
    this.chunkTiles = chunkTiles;
    #if !wasm
    Thread.spawn("StockPreviewWorker", work);
    #end
  }

  /** Starts a refresh of what `source` is now, unless one is under way; returns whether it started. */
  public function refresh():Bool {
    final started = monitor.with((s, _) -> {
      if (s.busy || s.stopping) return false;
      s.busy = true;
      true;
    });
    if (!started) return false;
    // Only colouring by source reads the moves; the rest would copy the whole history.
    final withHistory = switch coloring {
      case BySource(_, _):
        true;
      case _:
        false;
    };
    var snapshot:Null<StockSnapshot> = null;
    var revisions:Null<Array<Int64>> = null;
    try {
      snapshot = source.snapshot(withHistory);
      revisions = source.tileRevisions();
    } catch (error:Exception) {
      snapshot?.dispose();
      monitor.withVoid((s, _) -> s.busy = false);
      throw error;
    }
    #if wasm
    contour(snapshot, revisions);
    #else
    monitor.withVoid((s, cond) -> {
      s.pending = snapshot;
      s.pendingRevisions = revisions;
      cond.broadcast();
    });
    #end
    return true;
  }

  /** The refreshes finished since the last call, oldest first; throws the worker's failure. */
  public function take():Array<StockPreviewUpdate> {
    final result = monitor.with((s, _) -> {
      final out = {updates: s.finished, problem: s.failure};
      s.finished = [];
      out;
    });
    if (result.problem != null) throw 'stock preview failed: ${result.problem}';
    return result.updates;
  }

  /** Waits for the refresh under way, if any. */
  public function wait():Void {
    monitor.withVoid((s, cond) -> {
      while (s.busy && !s.stopped) cond.wait();
    });
  }

  /** Stops the worker and releases its stock. Returns once it has stopped. */
  public function dispose():Void {
    #if wasm
    final needsFinish = monitor.with((s, cond) -> {
      s.stopping = true;
      cond.broadcast();
      !s.stopped;
    });
    if (needsFinish) finish();
    #else
    monitor.withVoid((s, cond) -> {
      s.stopping = true;
      cond.broadcast();
      while (!s.stopped) cond.wait();
    });
    #end
    display?.dispose();
    display = null;
  }

  #if !wasm
  function work():Void {
    while (true) {
      final job = monitor.with((s, cond) -> {
        while (s.pending == null && !s.stopping) cond.wait();
        final out = {snapshot: s.pending, revisions: s.pendingRevisions, stop: s.stopping};
        s.pending = null;
        s.pendingRevisions = null;
        out;
      });
      final snapshot = job.snapshot;
      if (job.stop || snapshot == null) {
        snapshot?.dispose();
        break;
      }
      contour(snapshot, job.revisions);
    }
    finish();
  }
  #end

  /** Brings the worker's stock to `taken`, which it releases, and posts the meshes that changed. */
  function contour(taken:StockSnapshot, revisions:Null<Array<Int64>>):Void {
    var update:Null<StockPreviewUpdate> = null;
    var problem:Null<String> = null;
    try {
      var shown = display;
      if (shown == null) {
        // Any stock on the lattice will do: the snapshot replaces all of it.
        final lattice = taken.lattice;
        shown = Stock.box(lattice,
          lattice.x(0), lattice.y(0), lattice.z(0), lattice.x(1), lattice.y(1), lattice.z(1));
        display = shown;
      }
      shown.restore(taken);
      var contoured = preview;
      if (contoured == null) {
        contoured = StockPreview(shown, coloring, chunkTiles);
        preview = contoured;
      }
      final chunks = contoured.update(revisions);
      final meshes:Array<StockMesh> = [];
      for (chunk in chunks) {
        final mesh = contoured.meshes[chunk];
        if (mesh == null) throw 'Missing stock preview mesh for chunk $chunk';
        meshes.push(mesh);
      }
      update = StockPreviewUpdate(chunks, meshes, contoured.chunksX, contoured.chunksY);
    } catch (error:Exception) {
      problem = '$error';
    }
    taken.dispose();
    monitor.withVoid((s, cond) -> {
      if (update != null) s.finished.push(update);
      if (problem != null) s.failure = problem;
      s.busy = false;
      cond.broadcast();
    });
  }

  function finish():Void {
    monitor.withVoid((s, cond) -> {
      s.stopped = true;
      cond.broadcast();
    });
  }
}
