package nativekit.scene;

import nativekit.ffi.NativeKitGpu;
import NativeKitScene;
import NativeKitSceneRender;
import NativeKitSceneRenderConstants;
import haxe.io.Bytes;
import haxeon.platform.GraphicsImageRef;

/**
 * Keeps render-plan and NativeKit GPU synchronization behind one explicit
 * render boundary. Scene snapshots and change sets are owned by the caller.
 */
class SceneRenderer {
  var executor:Ownednkscene_render_executor;
  var planOwner:Null<Ownednkscene_render_plan> = null;
  var lastUpdateValue:Null<nkscene_render_update> = null;
  var disposed:Bool = false;
  /** CPU wall time of the latest plan compile/update/refresh, excluding GPU execution. */
  public var lastPlanPrepareSeconds(default, null):Float = 0;

  private function new(renderer:nkgpu_renderer, borrowedRendererId:Int = 0) {
    if (borrowedRendererId == 0) {
      var made = NativeKitSceneRender.nkscene_render_executor_create(renderer);
      checkScene(made.status, "sceneRenderer.create");
      executor = made.out_executor;
    } else {
      var made = NativeKitSceneRender.nkscene_render_executor_create_from_renderer_id(borrowedRendererId);
      checkScene(made.status, "sceneRenderer.create");
      executor = made.out_executor;
    }
  }

  /** Creates an executor for a live renderer handle. Keep its owner alive. */
  public static function create(renderer:nkgpu_renderer):SceneRenderer return new SceneRenderer(renderer);

  /** Depth-buffer bits of every scene pass; cameras size their near plane from it. */
  public static function depthBits():Int return NativeKitSceneRenderConstants.NKS_RENDER_DEPTH_BITS;

  /** Creates the headless resource/command executor used by tests and tools. */
  public static function createHeadless():SceneRenderer return new SceneRenderer(new nkgpu_renderer());

  /** Creates an executor around a caller-owned opaque renderer ID. */
  public static function createBorrowedId(rendererId:Int):SceneRenderer return new SceneRenderer(
    new nkgpu_renderer(),
    rendererId
  );

  /** Compiles, refreshes, or incrementally updates the plan, then executes it. */
  public function render(snapshot:SceneSnapshot,
    view:SceneView, ?changes:Null<ChangeSet>):nkscene_render_execution_stats {
    ensureLive();
    prepare(snapshot, view, changes);
    var snapshotValue = snapshot.nativeHandle();

    var executed = NativeKitSceneRender.nkscene_render_executor_execute(
      executor.borrow(),
      planOwner.borrow(),
      snapshotValue
    );
    checkScene(executed.status, "sceneRenderer.execute");
    checkGpu(executed.out_stats.get_result(), "sceneRenderer.execute");
    return executed.out_stats;
  }

  /** Renders through the GPU into tightly packed RGBA8 pixels. */
  public function captureRgba8(
    snapshot:SceneSnapshot,
    view:SceneView,
    width:Int,
    height:Int,
    clearRed:Float = 0.025,
    clearGreen:Float = 0.035,
    clearBlue:Float = 0.055,
    clearAlpha:Float = 1.0
  ):Bytes {
    ensureLive();
    if (width <= 0 || height <= 0 || width > Std.int(536870911 / height)) throw "Scene capture dimensions are invalid";
    prepare(snapshot, view, null);
    var pixels = Bytes.alloc(width * height * 4);
    var captured = NativeKitSceneRender.nkscene_render_executor_capture_rgba8(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      clearRed,
      clearGreen,
      clearBlue,
      clearAlpha,
      pixels,
      pixels.length
    );
    if (captured != 0) {
      var last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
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
    if (width <= 0 || height <= 0 || width > Std.int(536870911 / height)) throw "Depth capture dimensions are invalid";
    prepare(snapshot, view, null);
    var depth = Bytes.alloc(width * height * 4);
    var captured = NativeKitSceneRender.nkscene_render_executor_capture_depth(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      depth,
      depth.length
    );
    if (captured != 0) {
      var last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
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
    if (width <= 0 || height <= 0 || width > Std.int(536870911 / height)) throw "Surface capture dimensions are invalid";
    if (objects.length != width * height * 4 || faces.length != width * height * 4) throw "Surface capture buffers have the wrong size";
    prepare(snapshot, view, null);
    var captured = NativeKitSceneRender.nkscene_render_executor_capture_surface_ids(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      objects,
      objects.length,
      faces,
      faces.length
    );
    if (captured != 0) {
      var last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.captureSurfaceIds");
      checkGpu(last.out_result, "sceneRenderer.captureSurfaceIds");
    }
    checkScene(captured, "sceneRenderer.captureSurfaceIds");
  }

  /**
	 * Sets how many samples rendered images use and returns the count that will be used.
	 * One means no multisampling, which is the default. The request is clamped to what the
	 * GPU can render and resolve and rounded down to a power of two. Picking is never
	 * multisampled, and the image returned by renderImage() is always single-sample: the
	 * multisampled result is resolved into it.
	 */
  public function setSampleCount(requested:Int):Int {
    ensureLive();
    if (requested < 1) throw "Sample count must be at least one";
    var result = NativeKitSceneRender.nkscene_render_executor_set_sample_count(executor.borrow(), requested);
    checkScene(result.status, "sceneRenderer.setSampleCount");
    return result.out_count;
  }

  /** The largest sample count this GPU can render and resolve for rendered images. */
  public function maxSampleCount():Int {
    ensureLive();
    var result = NativeKitSceneRender.nkscene_render_executor_get_max_sample_count(executor.borrow());
    checkScene(result.status, "sceneRenderer.maxSampleCount");
    return result.out_count;
  }

  /** Renders directly into a retained, backend-neutral GPU image. */
  public function renderImage(
    snapshot:SceneSnapshot,
    view:SceneView,
    width:Int,
    height:Int,
    clearRed:Float = 0.025,
    clearGreen:Float = 0.035,
    clearBlue:Float = 0.055,
    clearAlpha:Float = 1.0,
    ?changes:Null<ChangeSet>
  ):GraphicsImageRef {
    ensureLive();
    if (width <= 0 || height <= 0) throw "Scene image dimensions are invalid";
    prepare(snapshot, view, changes);
    var rendered = NativeKitSceneRender.nkscene_render_executor_render_image_id(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      clearRed,
      clearGreen,
      clearBlue,
      clearAlpha
    );
    if (rendered.status != 0) {
      var last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.renderImage");
      checkGpu(last.out_result, "sceneRenderer.renderImage");
    }
    checkScene(rendered.status, "sceneRenderer.renderImage");
    return GraphicsImageRef.fromBorrowedId(rendered.out_image_id, width, height);
  }

  function prepare(snapshot:SceneSnapshot, view:SceneView, changes:Null<ChangeSet>):Void {
    var started = Sys.time();
    var snapshotValue = snapshot.nativeHandle(), viewValue = view.nativeValue();
    if (planOwner == null) {
      var compiled = NativeKitSceneRender.nkscene_render_plan_compile(snapshotValue, viewValue);
      checkScene(compiled.status, "sceneRenderer.compile");
      planOwner = compiled.out_plan;
      lastUpdateValue = null;
    } else if (changes != null) {
      var updated = new nkscene_render_update();
      updated.set_struct_size(nkscene_render_update.byteSize());
      var changeSet = changes.nativeHandle();
      var updateResult = NativeKitSceneRender.nkscene_render_plan_update(
        planOwner.borrow(),
        snapshotValue,
        changeSet,
        viewValue,
        updated
      );
      checkScene(updateResult.status, "sceneRenderer.update");
      lastUpdateValue = updateResult.out_update;
    } else {
      var refreshed = new nkscene_render_update();
      refreshed.set_struct_size(nkscene_render_update.byteSize());
      var refreshResult = NativeKitSceneRender.nkscene_render_plan_refresh(
        planOwner.borrow(),
        snapshotValue,
        viewValue,
        refreshed
      );
      checkScene(refreshResult.status, "sceneRenderer.refresh");
      lastUpdateValue = refreshResult.out_update;
    }
    lastPlanPrepareSeconds = Sys.time() - started;
  }

  /** Renders one owned frame, including its optional incremental change set. */
  public function renderFrame(frame:SceneFrame, view:SceneView):nkscene_render_execution_stats return render(
    frame.sceneSnapshot(),
    view,
    frame.changeSet()
  );

  /** Returns the last plan update metrics, or null before the first update. */
  public function lastUpdate():Null<nkscene_render_update> return lastUpdateValue;

  /** Reports whether this renderer has compiled a render plan yet. */
  public function hasPlan():Bool return planOwner != null;

  /** Performs a GPU ID pass and resolves one pixel to scene ownership. */
  public function pickPixel(snapshot:SceneSnapshot, width:Int, height:Int, x:Int, y:Int):PickResult {
    ensureLive();
    if (planOwner == null) throw "sceneRenderer.pickPixel requires a compiled render plan";
    var picked = NativeKitSceneRender.nkscene_render_executor_pick_pixel(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      x,
      y
    );
    if (picked.status != 0) {
      var last = NativeKitSceneRender.nkscene_render_executor_get_last_result(executor.borrow());
      checkScene(last.status, "sceneRenderer.pickPixel");
      checkGpu(last.out_result, "sceneRenderer.pickPixel");
      throw "sceneRenderer.pickPixel failed";
    }
    return new PickResult(picked.out_result);
  }

  /** Starts a non-blocking GPU ID pass and pixel readback. */
  public function pickPixelAsync(snapshot:SceneSnapshot, width:Int, height:Int, x:Int, y:Int):PickRequest {
    ensureLive();
    if (planOwner == null) throw "sceneRenderer.pickPixelAsync requires a compiled render plan";
    var started = NativeKitSceneRender.nkscene_render_executor_pick_pixel_begin(
      executor.borrow(),
      planOwner.borrow(),
      snapshot.nativeHandle(),
      width,
      height,
      x,
      y
    );
    checkScene(started.status, "sceneRenderer.pickPixelAsync");
    return new PickRequest(this, started.out_request);
  }

  @:allow(nativekit.scene.PickRequest) function pollPick(request:PickRequest, snapshot:SceneSnapshot):PickPollResult {
    ensureLive();
    if (planOwner == null) throw "sceneRenderer.pollPick requires a compiled render plan";
    var polled = NativeKitSceneRender.nkscene_render_executor_pick_pixel_poll(
      executor.borrow(),
      request.nativeHandle(),
      planOwner.borrow(),
      snapshot.nativeHandle()
    );
    checkScene(polled.status, "sceneRenderer.pollPick");
    return switch (polled.out_state) {
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_PENDING:
        Pending;
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_READY:
        Ready(new PickResult(polled.out_result));
      case NativeKitSceneRenderConstants.NKS_RENDER_PICK_STALE:
        Stale;
      default:
        Failed(polled.out_error);
    };
  }

  @:allow(nativekit.scene.SceneInteraction) function nativeExecutor():nkscene_render_executor {
    ensureLive();
    return executor.borrow();
  }

  @:allow(nativekit.scene.SceneInteraction) function nativePlan():nkscene_render_plan {
    ensureLive();
    if (planOwner == null) throw "sceneInteraction requires a compiled render plan";
    return planOwner.borrow();
  }

  public function dispose():Void {
    if (disposed) return;
    if (planOwner != null) {
      planOwner.close();
      planOwner = null;
    }
    executor.close();
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function ensureLive():Void {
    if (disposed) throw "sceneRenderer has been disposed";
  }

  static function checkScene(status:Int, operation:String):Void {
    if (status != 0) throw '$operation failed with NativeKit scene status $status';
  }

  static function checkGpu(status:GpuStatus, operation:String):Void {
    if (status != GpuStatus.Ok) throw '$operation failed with NativeKit GPU status $status: ${NativeKitGpu.nkgpu_last_error()}';
  }
}
