package materia.scene;

import NativeKitScene;
import NativeKitSceneRender;
import NativeKitSceneRender.NativeKitSceneRenderConstants;
import haxeon.platform.interop.GraphicsImageRef;
import haxeon.platform.window.SurfaceFrameStep;
import nativekit.ffi.NativeKitGpu;
import nativekit.ffi.NativeKitWindow;
import nativekit.ffi.NativeKitWindowTypes.GraphicsImage;
import std.bytes.Bytes;

/** RGBA clear color for offscreen scene capture and image rendering. */
typedef ClearColor = {
  red:Float,
  green:Float,
  blue:Float,
  alpha:Float
}

/**
 * Keeps render-plan and NativeKit GPU synchronization behind one explicit
 * render boundary. Scene snapshots and change sets are owned by the caller.
 */
class SceneRenderer implements std.Disposable {
  var executor:Ownednkscene_render_executor;
  var planOwner:Null<Ownednkscene_render_plan> = null;
  var lastUpdateValue:Null<nkscene_render_update> = null;
  var disposed:Bool = false;
  /** CPU wall time of the latest plan compile/update/refresh, excluding GPU execution. */
  public private(set) var lastPlanPrepareSeconds:Float = 0;

  private function new(renderer:nkgpu_renderer, borrowedRendererId:Int = 0) {
    if (borrowedRendererId == 0) {
      final made = NativeKitSceneRender.nkscene_render_executor_create(renderer);
      checkScene(made.status, "sceneRenderer.create");
      executor = made.out_executor;
    } else {
      final made = NativeKitSceneRender.nkscene_render_executor_create_from_renderer_id(borrowedRendererId);
      checkScene(made.status, "sceneRenderer.create");
      executor = made.out_executor;
    }
  }

  /** Creates an executor for a live renderer handle. Keep its owner alive. */
  public static function create(renderer:nkgpu_renderer):SceneRenderer return SceneRenderer(renderer);

  /** Depth-buffer bits of every scene pass; cameras size their near plane from it. */
  public static function depthBits():Int return NativeKitSceneRenderConstants.NKS_RENDER_DEPTH_BITS;

  /** Creates the headless resource/command executor used by tests and tools. */
  public static function createHeadless():SceneRenderer return SceneRenderer(new nkgpu_renderer());

  /** Creates an executor around a caller-owned opaque renderer ID. */
  public static function createBorrowedId(rendererId:Int):SceneRenderer return SceneRenderer(new nkgpu_renderer(),
    rendererId);

  /** Compiles, refreshes, or incrementally updates the plan, then executes it. */
  public function render(snapshot:SceneSnapshot,
      view:SceneView, ?changes:ChangeSet):nkscene_render_execution_stats {
    ensureLive();
    final plan = prepare(snapshot, view, changes);
    final snapshotValue = snapshot.nativeHandle();

    final executed = NativeKitSceneRender.nkscene_render_executor_execute(executor.borrow(),
      plan.borrow(),
      snapshotValue);
    checkScene(executed.status, "sceneRenderer.execute");
    checkGpu(executed.out_stats.get_result(), "sceneRenderer.execute");
    return executed.out_stats;
  }

  /** Renders through the GPU into tightly packed RGBA8 pixels. */
  public function captureRgba8(snapshot:SceneSnapshot,
      view:SceneView,
      width:Int,
      height:Int,
      ?clear:ClearColor):Bytes {
    final clearRed = clear?.red ?? 0.025;
    final clearGreen = clear?.green ?? 0.035;
    final clearBlue = clear?.blue ?? 0.055;
    final clearAlpha = clear?.alpha ?? 1.0;
    ensureLive();
    if (width <= 0 || height <= 0 || width > (536870911 / height).toInt())
      throw Exception("Scene capture dimensions are invalid");
    final plan = prepare(snapshot, view, null);
    final pixels = Bytes.alloc(width * height * 4);
    final captured = NativeKitSceneRender.nkscene_render_executor_capture_rgba8(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      clearRed,
      clearGreen,
      clearBlue,
      clearAlpha,
      pixels,
      pixels.length);
    if (captured != 0) {
      final last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.captureRgba8");
      checkGpu(last.out_result, "sceneRenderer.captureRgba8");
    }
    checkScene(captured, "sceneRenderer.captureRgba8");
    return pixels;
  }

  /**
   * Window depth (0 near .. 1 far; 1 is also background) of the depth-tested pick
   * pass, one float32 per pixel, rows from the top down.
   */
  public function captureDepth(snapshot:SceneSnapshot, view:SceneView, width:Int, height:Int):Bytes {
    ensureLive();
    if (width <= 0 || height <= 0 || width > (536870911 / height).toInt())
      throw Exception("Depth capture dimensions are invalid");
    final plan = prepare(snapshot, view, null);
    final depth = Bytes.alloc(width * height * 4);
    final captured = NativeKitSceneRender.nkscene_render_executor_capture_depth(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      depth,
      depth.length);
    if (captured != 0) {
      final last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.captureDepth");
      checkGpu(last.out_result, "sceneRenderer.captureDepth");
    }
    checkScene(captured, "sceneRenderer.captureDepth");
    return depth;
  }

  /**
   * Which drawn object and face won each pixel of the depth-tested pick pass, as
   * uint32 per pixel, rows from the top down: `objects` (0 is background) and
   * `faces` (section caps carry NKS_RENDER_CAP_SUBELEMENT_TAG | plane). Both must
   * hold width * height * 4 bytes.
   */
  public function captureSurfaceIds(snapshot:SceneSnapshot, view:SceneView, width:Int, height:Int, objects:Bytes,
      faces:Bytes):Void {
    ensureLive();
    if (width <= 0 || height <= 0
      || width > (536870911 / height).toInt()) {
      throw Exception("Surface capture dimensions are invalid");
    }
    if (objects.length != width * height * 4
      || faces.length != width * height * 4) {
      throw Exception("Surface capture buffers have the wrong size");
    }
    final plan = prepare(snapshot, view, null);
    final captured = NativeKitSceneRender.nkscene_render_executor_capture_surface_ids(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      objects,
      objects.length,
      faces,
      faces.length);
    if (captured != 0) {
      final last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.captureSurfaceIds");
      checkGpu(last.out_result, "sceneRenderer.captureSurfaceIds");
    }
    checkScene(captured, "sceneRenderer.captureSurfaceIds");
  }

  /**
   * Queues a render of the scene into this renderer's retained GPU image, at `sampleCount` samples clamped to what the
   * GPU supports, and returns it as a frame step. Submit the step with the next frame of the surface whose GPU renderer
   * this one borrows, ahead of the work that draws the image (`UiHostContext.submitFrameStep`): it runs on the render
   * executor, which owns that renderer, and renders the scene as it is now. `renderedImage()` gives what it rendered.
   */
  public function renderImageStep(snapshot:SceneSnapshot,
      view:SceneView,
      width:Int,
      height:Int,
      sampleCount:Int,
      ?clear:ClearColor,
      ?changes:ChangeSet):SurfaceFrameStep {
    final clearRed = clear?.red ?? 0.025;
    final clearGreen = clear?.green ?? 0.035;
    final clearBlue = clear?.blue ?? 0.055;
    final clearAlpha = clear?.alpha ?? 1.0;
    ensureLive();
    if (width <= 0 || height <= 0) throw Exception("Scene image dimensions are invalid");
    if (sampleCount < 1) throw Exception("Sample count must be at least one");
    final plan = prepare(snapshot, view, changes);
    final made = NativeKitSceneRender.nkscene_render_executor_render_image_step(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      sampleCount,
      clearRed,
      clearGreen,
      clearBlue,
      clearAlpha);
    checkScene(made.status, "sceneRenderer.renderImageStep");
    return SurfaceFrameStep(made.out_step);
  }

  /**
   * What the image steps last rendered: the image, an owned reference to dispose of, or null before the first; the
   * sample count it rendered with and the most the GPU supports; and whether steps are still queued, whose image will replace it. A resource shortage is recoverable. Other GPU failures throw.
   */
  public function renderedImage():RenderedSceneImage {
    ensureLive();
    final queried = NativeKitSceneRender.nkscene_render_executor_get_image_status(executor.borrow());
    checkScene(queried.status, "sceneRenderer.renderedImage");
    final value = queried.out_status;
    final id = value.get_image_id();
    var image:Null<GraphicsImageRef> = null;
    if (id != 0) {
      // The status holds a reference for its caller: this one takes it over.
      image = GraphicsImageRef.fromBorrowedId(id, value.get_width(), value.get_height());
      NativeKitWindow.nk_graphics_image_release_checked(GraphicsImage(id));
    }
    final exhausted = value.get_result() == GpuStatus.ErrorOutOfMemory;
    if (!exhausted) checkGpu(value.get_result(), "sceneRenderer.renderedImage");
    return RenderedSceneImage(image, value.get_sample_count(), value.get_max_sample_count(),
      value.get_pending() > 0, exhausted);
  }

  function prepare(snapshot:SceneSnapshot, view:SceneView, changes:Null<ChangeSet>):Ownednkscene_render_plan {
    final started = std.time.Clock.unixTime();
    final snapshotValue = snapshot.nativeHandle();
    final viewValue = view.nativeValue();
    var plan = planOwner;
    if (plan == null) {
      final compiled = NativeKitSceneRender.nkscene_render_plan_compile(snapshotValue, viewValue);
      checkScene(compiled.status, "sceneRenderer.compile");
      plan = compiled.out_plan;
      planOwner = plan;
      lastUpdateValue = null;
    } else if (changes != null) {
      final updated = new nkscene_render_update();
      updated.set_struct_size(nkscene_render_update.byteSize());
      final changeSet = changes.nativeHandle();
      final updateResult = NativeKitSceneRender.nkscene_render_plan_update(plan.borrow(),
        snapshotValue,
        changeSet,
        viewValue,
        updated);
      checkScene(updateResult.status, "sceneRenderer.update");
      lastUpdateValue = updateResult.out_update;
    } else {
      final refreshed = new nkscene_render_update();
      refreshed.set_struct_size(nkscene_render_update.byteSize());
      final refreshResult = NativeKitSceneRender.nkscene_render_plan_refresh(plan.borrow(),
        snapshotValue,
        viewValue,
        refreshed);
      checkScene(refreshResult.status, "sceneRenderer.refresh");
      lastUpdateValue = refreshResult.out_update;
    }
    lastPlanPrepareSeconds = std.time.Clock.unixTime() - started;
    return plan;
  }

  /** Renders one owned frame, including its optional incremental change set. */
  public function renderFrame(frame:SceneFrame,
      view:SceneView):nkscene_render_execution_stats return render(frame.sceneSnapshot(),
    view,
    frame.changeSet());

  /** Returns the last plan update metrics, or null before the first update. */
  public function lastUpdate():Null<nkscene_render_update> return lastUpdateValue;

  /** Reports whether this renderer has compiled a render plan yet. */
  public function hasPlan():Bool return planOwner != null;

  /** Performs a GPU ID pass and resolves one pixel to scene ownership. */
  public function pickPixel(snapshot:SceneSnapshot, width:Int, height:Int, x:Int, y:Int):PickResult {
    ensureLive();
    final plan = planOwner;
    if (plan == null) throw Exception("sceneRenderer.pickPixel requires a compiled render plan");
    final picked = NativeKitSceneRender.nkscene_render_executor_pick_pixel(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      x,
      y);
    if (picked.status != 0) {
      final last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.pickPixel");
      checkGpu(last.out_result, "sceneRenderer.pickPixel");
      throw Exception("sceneRenderer.pickPixel failed");
    }
    return PickResult(picked.out_result);
  }

  /** Starts a non-blocking GPU ID pass and pixel readback. */
  public function pickPixelAsync(snapshot:SceneSnapshot, width:Int, height:Int, x:Int, y:Int):PickRequest {
    ensureLive();
    final plan = planOwner;
    if (plan == null) throw Exception("sceneRenderer.pickPixelAsync requires a compiled render plan");
    final started = NativeKitSceneRender.nkscene_render_executor_pick_pixel_begin(executor.borrow(),
      plan.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      x,
      y);
    checkScene(started.status, "sceneRenderer.pickPixelAsync");
    return PickRequest(this, started.out_request);
  }

  internal function pollPick(request:PickRequest, snapshot:SceneSnapshot):PickPollResult {
    ensureLive();
    final plan = planOwner;
    if (plan == null) throw Exception("sceneRenderer.pollPick requires a compiled render plan");
    final polled = NativeKitSceneRender.nkscene_render_executor_pick_pixel_poll(executor.borrow(),
      request.nativeHandle(),
      plan.borrow(),
      snapshot.nativeHandle());
    checkScene(polled.status, "sceneRenderer.pollPick");
    return switch (polled.out_state) {
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_PENDING:
        Pending;
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_READY:
        Ready(PickResult(polled.out_result));
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_STALE:
        Stale;
      default:
        Failed(polled.out_error);
    };
  }

  public function nativeExecutor():nkscene_render_executor {
    ensureLive();
    return executor.borrow();
  }

  public function nativePlan():nkscene_render_plan {
    ensureLive();
    final plan = planOwner;
    if (plan == null) throw Exception("sceneInteraction requires a compiled render plan");
    return plan.borrow();
  }

  public function dispose():Void {
    if (disposed) return;
    final plan = planOwner;
    if (plan != null) {
      plan.close();
      planOwner = null;
    }
    executor.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function ensureLive():Void {
    if (disposed) throw Exception("sceneRenderer has been disposed");
  }

  static function checkScene(status:Int, operation:String):Void {
    if (status != 0) throw Exception('$operation failed with NativeKit scene status $status');
  }

  static function checkGpu(status:GpuStatus, operation:String):Void {
    if (status != GpuStatus.Ok)
      throw Exception('$operation failed with NativeKit GPU status $status: ${NativeKitGpu.nkgpu_last_error()}');
  }
}

/** What a `SceneRenderer`'s image steps last rendered. */
class RenderedSceneImage {
  /** The image, an owned reference the caller disposes of; null before the first render. */
  public final image:Null<GraphicsImageRef>;

  /** The sample count it rendered with, after clamping to what the GPU supports. */
  public final sampleCount:Int;

  /** The largest sample count the GPU can render the image with; 1 until a step has run. */
  public final maxSampleCount:Int;

  /** Whether steps are still queued: their image will replace this one. */
  public final pending:Bool;

  /** The latest frame exceeded the GPU budget. Any retained image is stale. */
  public final exhausted:Bool;

  public function new(image:Null<GraphicsImageRef>, sampleCount:Int, maxSampleCount:Int, pending:Bool,
      exhausted:Bool = false) {
    this.exhausted = exhausted;
    this.image = image;
    this.sampleCount = sampleCount;
    this.maxSampleCount = maxSampleCount;
    this.pending = pending;
  }
}
