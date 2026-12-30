package materia.image;

import std.bytes.Bytes;

/** One triangulated body or occurrence fed into `ShadedMeshRenderer`. */
typedef ShadedMeshItem = {
  final label:String;
  final vertices:Bytes;
  final normals:Null<Bytes>;
  final indices:Bytes;
  final edgeSegments:Null<Bytes>;
  final vertexCount:Int;
  final indexCount:Int;
  final r:Float;
  final g:Float;
  final b:Float;
  final metallic:Float;
  final roughness:Float;
}

/** Configuration for `ShadedMeshRenderer.renderPng`. */
typedef ShadedRenderOptions = {
  final ?width:Int;
  final ?height:Int;
  final ?views:Array<String>;
  final ?azimuthDeg:Float;
  final ?elevationDeg:Float;
  final ?sectionAxis:String;
  final ?sectionOffsetMm:Float;
  final ?showEdges:Bool;
  final ?showAxes:Bool;
  final ?showLabels:Bool;
  final ?background:String;
  final ?backend:String;
  final ?perspective:Bool;
  final ?showGrid:Bool;
}

/** One labeled animation or sweep frame fed into `ShadedMeshRenderer.renderFramesWithBackend`. */
typedef ShadedPanelFrame = {
  final label:String;
  final items:Array<ShadedMeshItem>;
}

/** Optional accelerated render backend (e.g. headless GPU `SceneRenderer.captureRgba8`). */
interface ShadedMeshRenderBackend {
  function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String>;

  function renderPanelFrames(frames:Array<ShadedPanelFrame>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    return Err("GPU render backend does not implement multi-frame panel rendering");
  }
}

/** One resolved camera panel inside a multi-view shaded render layout. */
typedef ShadedPanelPlan = {
  final x:Int;
  final y:Int;
  final w:Int;
  final h:Int;
  final label:String;
  final ux:Float;
  final uy:Float;
  final uz:Float;
  final vx:Float;
  final vy:Float;
  final vz:Float;
  final wx:Float;
  final wy:Float;
  final wz:Float;
  final halfU:Float;
  final halfV:Float;
  final halfW:Float;
}

/** Resolved scene bounds, cameras, section plane, and layout shared by CPU and GPU backends. */
typedef ShadedRenderPlan = {
  final width:Int;
  final height:Int;
  final dark:Bool;
  final showEdges:Bool;
  final showAxes:Bool;
  final showLabels:Bool;
  final perspective:Bool;
  final showGrid:Bool;
  final cols:Int;
  final rows:Int;
  final cellW:Int;
  final cellH:Int;
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
  final cx:Float;
  final cy:Float;
  final cz:Float;
  final section:Null<{
    axis:Int,
    offset:Float,
    keepGreater:Bool,
    tag:String
  }>;
  final panels:Array<ShadedPanelPlan>;
  final views:Array<String>;
  final triangleCount:Int;
  final bodyCount:Int;
}

/** Rendered PNG image and summary metadata returned by `ShadedMeshRenderer.renderPng`. */
typedef ShadedRenderResult = {
  final png:Bytes;
  final width:Int;
  final height:Int;
  final views:Array<String>;
  final triangleCount:Int;
  final bodyCount:Int;
}

/**
 * Pure-Haxe, zero-GPU CPU z-buffered shaded renderer facade for headless CAD visual inspection.
 *
 * Delegates planning to `ShadedRenderPlanner`, panel compositing/overlays to
 * `ShadedRenderCompositor`, and CPU rasterization to `SoftwareMeshRasterizer`.
 */
class ShadedMeshRenderer {
  /** Distinct muted CAD palette color `[r, g, b]` in `[0..1]` for body/occurrence index `index`. */
  public static function paletteColor(index:Int):Array<Float> {
    return ShadedRenderPlanner.paletteColor(index);
  }

  /** Validate and parse a comma-separated list of view names (e.g. `"front,top,right,iso"` or `"quad"`). */
  public static function parseViewList(raw:String):Result<Array<String>, String> {
    return ShadedRenderPlanner.parseViewList(raw);
  }

  /**
   * Dispatch a shaded PNG render according to `options.backend` (`"auto"` tries `gpuBackend` and
   * falls back to pure-Haxe CPU rasterization; `"gpu"` requires `gpuBackend`; `"cpu"` forces CPU).
   */
  public static function renderWithBackend(items:Array<ShadedMeshItem>, ?options:ShadedRenderOptions,
      ?gpuBackend:ShadedMeshRenderBackend):Result<ShadedRenderResult, String> {
    final mode = (options?.backend ?? "auto").trim().toLowerCase();
    return switch mode {
      case "cpu":
        renderPng(items, options);
      case "gpu":
        if (gpuBackend == null) Err("GPU render backend is not registered in this host");
        else gpuBackend.renderPng(items, options);
      case "" | "auto":
        if (gpuBackend != null) {
          switch gpuBackend.renderPng(items, options) {
            case Ok(res): Ok(res);
            case Err(_): renderPng(items, options);
          }
        } else {
          renderPng(items, options);
        }
      default:
        Err('Invalid render backend "$mode" (expected auto, gpu, or cpu)');
    };
  }

  /**
   * Dispatch a multi-frame panel-tiled PNG render according to `options.backend` (`"auto"` tries
   * `gpuBackend` and falls back to pure-Haxe CPU rasterization; `"gpu"` requires `gpuBackend`;
   * `"cpu"` forces CPU).
   */
  public static function renderFramesWithBackend(frames:Array<ShadedPanelFrame>, ?options:ShadedRenderOptions,
      ?gpuBackend:ShadedMeshRenderBackend):Result<ShadedRenderResult, String> {
    final mode = (options?.backend ?? "auto").trim().toLowerCase();
    return switch mode {
      case "cpu":
        renderFramesPng(frames, options);
      case "gpu":
        if (gpuBackend == null) Err("GPU render backend is not registered in this host");
        else gpuBackend.renderPanelFrames(frames, options);
      case "" | "auto":
        if (gpuBackend != null) {
          switch gpuBackend.renderPanelFrames(frames, options) {
            case Ok(res): Ok(res);
            case Err(_): renderFramesPng(frames, options);
          }
        } else {
          renderFramesPng(frames, options);
        }
      default:
        Err('Invalid render backend "$mode" (expected auto, gpu, or cpu)');
    };
  }

  /** Resolve cameras, bounds, section plane, and multi-view panel layout for CPU or GPU backends. */
  public static function resolvePlan(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderPlan, String> {
    return ShadedRenderPlanner.resolvePlan(items, options);
  }

  /**
   * Resolve a locked-scale multi-frame panel grid plan where every panel shares one camera
   * orientation and one world bounding box computed across all frames.
   */
  public static function resolveFrameGridPlan(frames:Array<ShadedPanelFrame>,
      ?options:ShadedRenderOptions):Result<ShadedRenderPlan, String> {
    return ShadedRenderPlanner.resolveFrameGridPlan(frames, options);
  }

  /** Resolve cameras, section plane, and multi-view panel layout directly from explicit world bounds. */
  public static function resolvePlanForBounds(bounds:{final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
  }, ?options:ShadedRenderOptions, triangleCount:Int = 0, bodyCount:Int = 0):Result<ShadedRenderPlan, String> {
    return ShadedRenderPlanner.resolvePlanForBounds(bounds, options, triangleCount, bodyCount);
  }

  /**
   * Composite GPU-rendered transparent RGBA8 panel tiles over the studio gradient backdrop,
   * add grid dividers, 5x7 panel labels, and RGB orientation triads, and encode as zlib PNG.
   */
  public static function compositePanelTiles(plan:ShadedRenderPlan, tiles:Array<Bytes>):Bytes {
    return ShadedRenderCompositor.compositePanelTiles(plan, tiles);
  }

  /** Render one or more triangulated meshes into a multi-view shaded RGBA PNG image. */
  public static function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedRenderPlanner.resolvePlan(items, options);
    final png = SoftwareMeshRasterizer.renderSoftware(items, plan);
    return Ok({
      png: png,
      width: plan.width,
      height: plan.height,
      views: plan.views,
      triangleCount: plan.triangleCount,
      bodyCount: plan.bodyCount
    });
  }

  /** Render labeled animation or sweep frames into a locked-scale panel-tiled RGBA PNG image. */
  public static function renderFramesPng(frames:Array<ShadedPanelFrame>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    final plan = try ShadedRenderPlanner.resolveFrameGridPlan(frames, options);
    final png = SoftwareMeshRasterizer.renderFramesSoftware(frames, plan);
    return Ok({
      png: png,
      width: plan.width,
      height: plan.height,
      views: plan.views,
      triangleCount: plan.triangleCount,
      bodyCount: plan.bodyCount
    });
  }
}
