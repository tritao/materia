package tests;

import cadkit.parametric.DocumentCodec;
import haxeon.platform.app.Runtime;
import haxeon.platform.window.Surface;
import haxeon.platform.window.SurfaceOptions;
import haxeon.platform.window.WindowOptions;
import haxeon.ui.FrameInfo;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Renderer;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.UiFrameMetrics;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes.GraphicsApi;
import nativekit.ffi.NativeKitTypes.Result;
import nativekit.ffi.NativeKitTypes.SurfaceFlags;
import nativekit.ffi.NativeKitTypes.SurfaceFrameMode;
import nativekit.ffi.NativeKitTypes.WindowFlags;
import std.json.Json;

/** Optional real GPU submission for the otherwise headless editor scenarios. */
class UiRenderProfileHost implements std.Disposable {
  final runtime:Runtime;
  final surface:Surface;
  final renderer:Renderer;
  final frameInfo:FrameInfo;
  final frames:Array<String> = [];
  var rendered = false;
  var started = 0.0;
  var ended = 0.0;
  var waitSeconds = 0.0;
  var pending:Null<UiContext> = null;
  var completed = false;
  var failure:Null<Exception> = null;

  function new(runtime:Runtime, surface:Surface, renderer:Renderer, width:Int, height:Int,
      framebufferWidth:Int, framebufferHeight:Int, pixelScale:Float) {
    this.runtime = runtime;
    this.surface = surface;
    this.renderer = renderer;
    frameInfo = new FrameInfo(width, height, framebufferWidth, framebufferHeight, pixelScale);
    NativeKit.nk_surface_set_frame_mode_checked(surface.nativeHandle(), SurfaceFrameMode.OnDemand);
    surface.onFrame(onFrame);
  }

  public static function create(width:Int, height:Int):UiRenderProfileHost {
    var runtime = Runtime.start();
    var renderer:Null<Renderer> = null;
    try {
      var options = new WindowOptions(width, height);
      options.title = "UI render profile (temporary)";
      options.flags = WindowFlags.Borderless;
      var window = runtime.createWindow(options);
      var surfaceOptions = new SurfaceOptions(width, height);
      surfaceOptions.api = GraphicsApi.Opengl;
      surfaceOptions.flags = SurfaceFlags.ForwardCompatible | SurfaceFlags.Stencil;
      surfaceOptions.majorVersion = 3;
      surfaceOptions.minorVersion = 3;
      var surface = window.createSurface(surfaceOptions);
      if (NativeKit.nk_window_activate(window.nativeHandle()) != Result.Ok)
        throw "GPU profiling requires an activated window";
      var scale = NativeKit.nk_window_get_scale(window.nativeHandle());
      if (scale.status != Result.Ok || scale.out_scale <= 0.0) throw "GPU profiling requires a window scale";
      var size = NativeKit.nk_surface_get_framebuffer_size(surface.nativeHandle());
      var deadline = std.time.Clock.unixTime() + 5.0;
      while (size.status == Result.Ok && (size.out_width != (width * scale.out_scale).toInt()
        || size.out_height != (height * scale.out_scale).toInt()) && std.time.Clock.unixTime() < deadline) {
        while (runtime.events.poll()) {}
        runtime.events.wait(0.001);
        size = NativeKit.nk_surface_get_framebuffer_size(surface.nativeHandle());
      }
      if (size.status != Result.Ok || size.out_width != (width * scale.out_scale).toInt() || size.out_height
        != (height * scale.out_scale).toInt()) throw "GPU profiling requires the full-sized framebuffer";
      renderer = Renderer.create();
      return new UiRenderProfileHost(runtime, surface, renderer, width, height,
        size.out_width, size.out_height, scale.out_scale);
    } catch (error:Exception) {
      if (renderer != null) renderer.dispose();
      runtime.dispose();
      throw error;
    }
  }

  public function eventPump():haxeon.platform.event.EventPump return runtime.events;

  public function render(ui:UiContext, frame:LayoutFrame):Void {
    var metrics = ui.frameMetrics;
    rendered = metrics != null && (!metrics.reusedSubmission || metrics.hoverPaintUpdatedNodes > 0);
    waitSeconds = 0.0;
    if (!rendered) return;
    frameInfo.set(frame.width, frame.height, frameInfo.framebufferWidth, frameInfo.framebufferHeight,
      frameInfo.pixelScale);
    pending = ui;
    completed = false;
    failure = null;
    var requested = std.time.Clock.unixTime();
    NativeKit.nk_surface_request_frame_checked(surface.nativeHandle());
    while (!completed && std.time.Clock.unixTime() - requested < 30.0) {
      while (runtime.events.poll()) {}
      if (!completed) runtime.events.wait(0.001);
    }
    if (!completed) {
      pending = null;
      throw "GPU profiling did not receive a surface frame";
    }
    waitSeconds = std.time.Clock.unixTime() - requested - (ended - started);
    if (failure != null) throw failure;
  }

  function onFrame(width:Int, height:Int):Void {
    var ui = pending;
    if (ui == null) return;
    pending = null;
    frameInfo.set(frameInfo.logicalWidth, frameInfo.logicalHeight, width, height, frameInfo.pixelScale);
    started = std.time.Clock.unixTime();
    try ui.render(renderer, surface, frameInfo)
    catch (error:Exception) failure = error;
    ended = std.time.Clock.unixTime();
    completed = true;
  }

  /** Serialize after the action's allocation and time counters have been sampled. */
  public function record(action:String, cycle:Null<Int>, frameStarted:Float, frameSeconds:Float,
      metrics:UiFrameMetrics):Void {
    frames.push(Json.print(DocumentCodec.toJsonValue({
      action: action, cycle: cycle, frameStartedAtSeconds: frameStarted, frameSeconds: frameSeconds,
      rendered: rendered, renderStartedAtSeconds: rendered ? started : null,
      renderSeconds: rendered ? ended - started : 0.0,
      surfaceWaitSeconds: waitSeconds, activeFrameSeconds: frameSeconds - waitSeconds,
      customPaintSeconds: rendered ? metrics.customPaintSeconds : 0.0,
      nativeRenderSeconds: rendered ? metrics.nativeRenderSeconds : 0.0,
      paintedNodes: rendered ? metrics.paintedNodes : 0,
      paintSkippedNodes: rendered ? metrics.paintSkippedNodes : 0
    })));
  }

  public function save(path:String):Void {
    std.fs.Files.writeText(path, frames.join("\n") + "\n").unwrap();
    std.fs.Files.writeText(path + ".config.json", Json.print(DocumentCodec.toJsonValue({
      logicalWidth: frameInfo.logicalWidth, logicalHeight: frameInfo.logicalHeight,
      framebufferWidth: frameInfo.framebufferWidth, framebufferHeight: frameInfo.framebufferHeight,
      pixelScale: frameInfo.pixelScale,
      api: "OpenGL", hidden: false,
      boundary: "GPU submission in the surface frame callback, without 3D viewport rendering"
    }))).unwrap();
  }

  public function dispose():Void {
    pending = null;
    renderer.dispose();
    runtime.dispose();
  }
}
