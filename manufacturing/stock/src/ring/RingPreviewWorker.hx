package materia.stock.ring;

import std.thread.Monitor;
#if !wasm
import std.thread.Thread;
#end
import materia.stock.StockMesh;

private class RingPreviewState {
  public var pending:Null<RingSnapshot> = null;
  public var result:Null<StockMesh> = null;
  public var failure:Null<String> = null;
  public var busy = false;
  public var stopping = false;
  public var stopped = false;

  public function new() {}
}

/** Single-flight, bounded snapshot preview. Worker owns its contour stock and only transfers buffers. In the browser,
 * which has no worker thread, `refresh` contours before it returns. */
class RingPreviewWorker implements std.Disposable {
  @:borrowed final source:RingStock;
  final monitor = Monitor(RingPreviewState());
  /** The worker's own stock; `dispose` releases it once the worker has stopped. */
  var display:Null<RingStock> = null;

  public function new(source:RingStock) {
    this.source = source;
    #if !wasm
    Thread.spawn("RingPreviewWorker", work);
    #end
  }

  public function refresh():Bool {
    final started = monitor.with((s, _) -> {
      if (s.busy || s.stopping) return false;
      s.busy = true;
      true;
    });
    if (!started) return false;
    var snapshot:RingSnapshot;
    try {
      snapshot = source.snapshot();
    } catch (e:Exception) {
      monitor.withVoid((s, _) -> s.busy = false);
      throw e;
    }
    #if wasm
    try contour(snapshot) catch (e:Exception) fail(e);
    #else
    monitor.withVoid((s, cond) -> {
      s.pending = snapshot;
      cond.broadcast();
    });
    #end
    return true;
  }

  public function take():Null<StockMesh> {
    final outcome = monitor.with((s, _) -> {
      final out = {value: s.result, problem: s.failure};
      s.result = null;
      out;
    });
    final problem = outcome.problem;
    if (problem != null) throw problem;
    return outcome.value;
  }

  public function wait():Void {
    monitor.withVoid((s, cond) -> {
      while (s.busy && !s.stopped) cond.wait();
    });
  }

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
    try {
      while (true) {
        final job = monitor.with((s, cond) -> {
          while (s.pending == null && !s.stopping) cond.wait();
          final out = {snapshot: s.pending, stop: s.stopping};
          s.pending = null;
          out;
        });
        final snapshot = job.snapshot;
        if (snapshot != null) contour(snapshot);
        if (job.stop) break;
      }
    } catch (e:Exception) {
      fail(e);
    }
    finish();
  }
  #end

  /** Brings the worker's stock to `snapshot`, which it releases, and posts its mesh. */
  function contour(snapshot:RingSnapshot):Void {
    defer snapshot.dispose();
    var shown = display;
    if (shown == null) {
      shown = RingStock.annulus(source.grid);
      display = shown;
    }
    shown.restore(snapshot);
    final mesh = shown.contour();
    monitor.withVoid((s, cond) -> {
      s.result = mesh;
      s.busy = false;
      cond.broadcast();
    });
  }

  function fail(error:Exception):Void {
    monitor.withVoid((s, cond) -> {
      s.failure = '$error';
      s.busy = false;
      cond.broadcast();
    });
  }

  function finish():Void {
    monitor.withVoid((s, cond) -> {
      s.pending?.dispose();
      s.pending = null;
      s.busy = false;
      s.stopped = true;
      cond.broadcast();
    });
  }
}
