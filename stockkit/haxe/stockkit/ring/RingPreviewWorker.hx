package stockkit.ring;

import std.thread.Condition;
#if !wasm
import std.thread.Thread;
#end
import stockkit.StockMesh;

/** Single-flight, bounded snapshot preview. Worker owns its contour stock and only transfers buffers. In the browser,
 * which has no worker thread, `refresh` contours before it returns. */
class RingPreviewWorker implements std.Disposable {
  final source:RingStock;
  final condition = new Condition();
  var pending:Null<RingSnapshot> = null;
  var result:Null<StockMesh> = null;
  var failure:Null<String> = null;
  var busy = false;
  var stopping = false;
  var stopped = false;
  /** The worker's own stock. */
  var display:Null<RingStock> = null;
  public function new(source:RingStock) {
    this.source = source;
    #if !wasm
    Thread.spawn("RingPreviewWorker", work);
    #end
  }
  public function refresh():Bool {
    condition.acquire();
    if (busy || stopping) {
      condition.release();
      return false;
    }
    busy = true;
    condition.release();
    var snapshot:RingSnapshot;
    try {
      snapshot = source.snapshot();
    } catch (e:Exception) {
      condition.acquire();
      busy = false;
      condition.release();
      throw e;
    }
    #if wasm
    try contour(snapshot) catch (e:Exception) fail(e);
    #else
    condition.acquire();
    pending = snapshot;
    condition.broadcast();
    condition.release();
    #end
    return true;
  }
  public function take():Null<StockMesh> {
    condition.acquire();
    var value = result, problem = failure;
    result = null;
    condition.release();
    if (problem != null) throw problem;
    return value;
  }
  public function wait():Void {
    condition.acquire();
    while (busy && !stopped) condition.wait();
    condition.release();
  }
  public function dispose():Void {
    condition.acquire();
    stopping = true;
    condition.broadcast();
    #if wasm
    if (!stopped) finish();
    #else
    while (!stopped) condition.wait();
    #end
    condition.release();
  }
  #if !wasm
  function work():Void {
    try {
      while (true) {
        condition.acquire();
        while (pending == null && !stopping) condition.wait();
        var snapshot = pending;
        pending = null;
        var stop = stopping;
        condition.release();
        if (snapshot != null) contour(snapshot);
        if (stop) break;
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
    var mesh = shown.contour();
    condition.acquire();
    result = mesh;
    busy = false;
    condition.broadcast();
    condition.release();
  }

  function fail(error:Exception):Void {
    condition.acquire();
    failure = '$error';
    busy = false;
    condition.broadcast();
    condition.release();
  }

  function finish():Void {
    var shown = display;
    if (shown != null) shown.dispose();
    condition.acquire();
    if (pending != null) pending.dispose();
    pending = null;
    busy = false;
    stopped = true;
    condition.broadcast();
    condition.release();
  }
}
