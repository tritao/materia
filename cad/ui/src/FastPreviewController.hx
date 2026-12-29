package materia.cad.ui;

import app.core.ui.SceneSurface.SceneItemView;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.scene.CadSceneGeometry;
import materia.project.scene.SceneObjectData;
import nativekit.scene.GeometryData;
import std.async.Future;
import std.async.Scheduler;

/**
 * Single-flight, latest-wins coalescing async worker.
 *
 * Guarantees at most one job executes off-thread at a time: if newer drag ticks arrive while
 * a job is in flight, intermediate pending ticks are coalesced so only the latest state ever
 * executes, and stale completions are discarded on the UI `scheduler`.
 *
 * When `scheduler == null` (headless/synchronous tests), runs synchronously so callers share
 * a single code path.
 */
class LatestWinsAsyncWorker<T> {
  public private(set) var inFlight:Bool = false;
  public private(set) var generation:Int = 0;
  public private(set) var submittedCount:Int = 0;
  public private(set) var executedCount:Int = 0;
  public private(set) var coalescedCount:Int = 0;
  public private(set) var deliveredCount:Int = 0;
  public private(set) var droppedStaleCount:Int = 0;

  var pendingScheduler:Null<Scheduler> = null;
  var pendingGen:Int = 0;
  var pendingName:String = "fast-preview";
  var pendingWork:Null<() -> T> = null;
  var pendingOnResult:Null<(T) -> Void> = null;
  var pendingOnError:Null<(String) -> Void> = null;

  public function new() {}

  /** Submit work; if a job is already running, supersedes any queued job (latest-wins). */
  public function submit(scheduler:Null<Scheduler>, escaping work:() -> T, escaping onResult:(T) -> Void,
      ?onError:(String) -> Void, name:String = "fast-preview"):Void {
    generation++;
    submittedCount++;
    final jobGen = generation;
    if (scheduler == null) {
      executedCount++;
      try {
        final value = work();
        if (jobGen == generation) {
          deliveredCount++;
          onResult(value);
        } else {
          droppedStaleCount++;
        }
      } catch (error:Exception) {
        if (jobGen == generation && onError != null) onError(error.message);
      }
      return;
    }

    if (inFlight) {
      if (pendingWork != null) coalescedCount++;
      pendingScheduler = scheduler;
      pendingGen = jobGen;
      pendingName = name;
      pendingWork = work;
      pendingOnResult = onResult;
      pendingOnError = onError;
      return;
    }
    dispatch(scheduler, jobGen, work, onResult, onError, name);
  }

  /** Cancel any queued work and invalidate any in-flight completion so stale results are ignored. */
  public function cancel():Void {
    generation++;
    pendingScheduler = null;
    pendingWork = null;
    pendingOnResult = null;
    pendingOnError = null;
  }

  function dispatch(scheduler:Scheduler, jobGen:Int, escaping work:() -> T, escaping onResult:(T) -> Void,
      onError:Null<(String) -> Void>, name:String):Void {
    inFlight = true;
    executedCount++;
    _ = Future.offThread(_ -> work(), scheduler, null, name).onComplete(outcome -> {
      inFlight = false;
      final isLatest = jobGen == generation;
      switch outcome {
        case Success(Ok(value)):
          if (isLatest) {
            deliveredCount++;
            onResult(value);
          } else {
            droppedStaleCount++;
          }
        case Success(Err(error)):
          if (isLatest && onError != null) onError(error.message);
        case Failed(error):
          if (isLatest && onError != null) onError(error.message);
        case Cancelled | Stopped:
          droppedStaleCount++;
      }

      final nextWork = pendingWork;
      final nextOnResult = pendingOnResult;
      final nextScheduler = pendingScheduler;
      final nextGen = pendingGen;
      final nextName = pendingName;
      final nextOnError = pendingOnError;
      pendingWork = null;
      pendingOnResult = null;
      pendingScheduler = null;
      pendingOnError = null;
      if (nextWork != null && nextOnResult != null && nextScheduler != null) {
        dispatch(nextScheduler, nextGen, nextWork, nextOnResult, nextOnError, nextName);
      }
    });
  }
}

/**
 * Shared Manifold fast-preview scene adapter, adaptive tessellation policy, and visual continuity
 * helpers used by both `.part.hxon` (`HxonPartProject`) and parametric assembly previews.
 */
class FastPreviewController {
  /** Fast interactive drag circular segment count (32 = smooth shading, minimal triangle count). */
  public static inline final MOVING_CIRCULAR_SEGMENTS:Int = 32;
  /** Settled / high-detail preview circular segment count. */
  public static inline final SETTLED_CIRCULAR_SEGMENTS:Int = 64;

  static inline final DEFAULT_RED:Float = 0.54;
  static inline final DEFAULT_GREEN:Float = 0.62;
  static inline final DEFAULT_BLUE:Float = 0.71;

  /**
   * Convert a Manifold `FastPreviewMesh` into a centered `SceneObjectData` + `GeometryData`,
   * preserving the existing scene object's real material RGB tint so Manifold->OCCT handoff
   * has zero color pop.
   */
  public static function buildScenePreview(objectId:String, label:String, snapshotKey:String,
      fastMesh:FastPreviewMesh, existing:Null<SceneItemView>,
      scale:Float = CadSceneGeometry.METRES_PER_MILLIMETRE):{
        item:SceneObjectData,
        geometry:GeometryData
      } {
    final centered = CadSceneGeometry.centeredFastPreviewMesh(fastMesh.mesh, fastMesh.bounds, fastMesh.watertight,
      snapshotKey, scale);
    final red = existing != null ? existing.red : DEFAULT_RED;
    final green = existing != null ? existing.green : DEFAULT_GREEN;
    final blue = existing != null ? existing.blue : DEFAULT_BLUE;
    final item = CadSceneGeometry.meshRecord(objectId, label, centered, {
      red: red,
      green: green,
      blue: blue
    }, {
      visible: true,
      scale: scale
    });
    return {item: item, geometry: centered.mesh};
  }
}
