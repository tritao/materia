package materia.image;

import std.bytes.Bytes;
import std.collections.ReadonlyArray;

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

/** Optional accelerated render backend (e.g. headless GPU `SceneRenderer.captureRgba8`). */
interface ShadedMeshRenderBackend {
  function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String>;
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

private struct CameraBasis {
  public final label:String;
  public final ux:Float;
  public final uy:Float;
  public final uz:Float;
  public final vx:Float;
  public final vy:Float;
  public final vz:Float;
  public final wx:Float;
  public final wy:Float;
  public final wz:Float;
}

private struct SectionPlane {
  public final axis:Int;
  public final offset:Float;
  public final keepGreater:Bool;
  public final tag:String;
}

private struct PanelRect {
  public final x:Int;
  public final y:Int;
  public final w:Int;
  public final h:Int;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final scale:Float;
}

private struct ClipVertex {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
}

private struct ScreenTri {
  public final x0:Float;
  public final y0:Float;
  public final z0:Float;
  public final x1:Float;
  public final y1:Float;
  public final z1:Float;
  public final x2:Float;
  public final y2:Float;
  public final z2:Float;
  public final n0x:Float;
  public final n0y:Float;
  public final n0z:Float;
  public final n1x:Float;
  public final n1y:Float;
  public final n1z:Float;
  public final n2x:Float;
  public final n2y:Float;
  public final n2z:Float;
  public final backface:Bool;
}

private struct RenderCanvas {
  public final width:Int;
  public final height:Int;
  public final pixels:Bytes;
  public final depth:Array<Float>;
  public final dark:Bool;
}

private struct RgbColor {
  public final r:Int;
  public final g:Int;
  public final b:Int;
}

private struct SceneBounds {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

private struct ScreenSegment {
  public final x0:Float;
  public final y0:Float;
  public final z0:Float;
  public final x1:Float;
  public final y1:Float;
  public final z1:Float;
}

/**
 * Pure-Haxe, zero-GPU CPU z-buffered shaded renderer for headless CAD visual inspection.
 *
 * Renders multi-angle orthographic/isometric inspection sheets (or single custom orbit angles)
 * with three-point studio CAD lighting, per-body material colors, optional analytical section-plane
 * clipping with distinct cut-interior shading, depth-tested B-Rep feature edges, panel labels,
 * and orientation triads into compressed RGBA PNG images.
 */
class ShadedMeshRenderer {
  static final DEFAULT_VIEWS:ReadonlyArray<String> = ["front", "top", "right", "iso"];

  /** Distinct muted CAD palette color `[r, g, b]` in `[0..1]` for body/occurrence index `index`. */
  public static function paletteColor(index:Int):Array<Float> {
    final wrapped = ((index % 10) + 10) % 10;
    return switch wrapped {
      case 0: [0.54, 0.65, 0.78];
      case 1: [0.74, 0.60, 0.44];
      case 2: [0.49, 0.68, 0.56];
      case 3: [0.76, 0.50, 0.46];
      case 4: [0.60, 0.56, 0.76];
      case 5: [0.45, 0.67, 0.70];
      case 6: [0.74, 0.69, 0.46];
      case 7: [0.67, 0.54, 0.66];
      case 8: [0.57, 0.64, 0.52];
      default: [0.68, 0.70, 0.73];
    };
  }

  /** Validate and parse a comma-separated list of view names (e.g. `"front,top,right,iso"` or `"quad"`). */
  public static function parseViewList(raw:String):Result<Array<String>, String> {
    final trimmed = raw.trim().toLowerCase();
    if (trimmed == "" || trimmed == "quad" || trimmed == "4view") {
      return Ok([for (v in DEFAULT_VIEWS) v]);
    }
    final out:Array<String> = [];
    for (part in trimmed.split(",")) {
      final token = part.trim();
      if (token == "") continue;
      if (presetCamera(token) == null) {
        return Err('Unknown view "$token" (expected front, back, left, right, top, bottom, iso, iso_back, or quad)');
      }
      out.push(token);
    }
    return out.length == 0 ? Err("View list must not be empty") : Ok(out);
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

  /** Resolve cameras, bounds, section plane, and multi-view panel layout for CPU or GPU backends. */
  public static function resolvePlan(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderPlan, String> {
    if (items.length == 0) return Err("No mesh geometry to render");
    final bounds = computeBounds(items);
    if (bounds == null) return Err("Mesh geometry contains no finite vertices");
    var totalTriangles = 0;
    for (item in items) totalTriangles += Math.trunc(item.indexCount / 3);
    return resolvePlanForBounds({
      minX: bounds.minX,
      minY: bounds.minY,
      minZ: bounds.minZ,
      maxX: bounds.maxX,
      maxY: bounds.maxY,
      maxZ: bounds.maxZ
    }, options, totalTriangles, items.length);
  }

  /** Resolve cameras, section plane, and multi-view panel layout directly from explicit world bounds. */
  public static function resolvePlanForBounds(bounds:{final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
  }, ?options:ShadedRenderOptions, triangleCount:Int = 0, bodyCount:Int = 0):Result<ShadedRenderPlan, String> {
    final width = clampInt(options?.width ?? 960, 160, 4096);
    final height = clampInt(options?.height ?? 720, 120, 4096);
    final showEdges = options?.showEdges ?? true;
    final showAxes = options?.showAxes ?? true;
    final showLabels = options?.showLabels ?? true;
    final dark = (options?.background ?? "light").trim().toLowerCase() == "dark";
    final perspective = options?.perspective ?? false;
    final showGrid = options?.showGrid ?? false;

    final cameras = try resolveCameras(options);
    final sceneBounds = SceneBounds(bounds.minX, bounds.minY, bounds.minZ, bounds.maxX, bounds.maxY, bounds.maxZ);
    final section = try resolveSection(options, sceneBounds);
    final grid = computeGrid(cameras.length);
    final cellW = Math.trunc(width / grid.cols);
    final cellH = Math.trunc(height / grid.rows);

    final cx = (bounds.minX + bounds.maxX) * 0.5;
    final cy = (bounds.minY + bounds.maxY) * 0.5;
    final cz = (bounds.minZ + bounds.maxZ) * 0.5;
    final hx = (bounds.maxX - bounds.minX) * 0.5;
    final hy = (bounds.maxY - bounds.minY) * 0.5;
    final hz = (bounds.maxZ - bounds.minZ) * 0.5;

    final panels:Array<ShadedPanelPlan> = [];
    final viewNames:Array<String> = [];
    for (idx in 0...cameras.length) {
      final cam = cameras[idx];
      viewNames.push(cam.label);
      final col = idx % grid.cols;
      final row = Math.trunc(idx / grid.cols);
      final px = col * cellW;
      final py = row * cellH;
      final pw = col == grid.cols - 1 ? width - px : cellW;
      final ph = row == grid.rows - 1 ? height - py : cellH;
      final halfU = Math.abs(cam.ux) * hx + Math.abs(cam.uy) * hy + Math.abs(cam.uz) * hz;
      final halfV = Math.abs(cam.vx) * hx + Math.abs(cam.vy) * hy + Math.abs(cam.vz) * hz;
      final halfW = Math.abs(cam.wx) * hx + Math.abs(cam.wy) * hy + Math.abs(cam.wz) * hz;
      panels.push({
        x: px,
        y: py,
        w: pw,
        h: ph,
        label: cam.label,
        ux: cam.ux,
        uy: cam.uy,
        uz: cam.uz,
        vx: cam.vx,
        vy: cam.vy,
        vz: cam.vz,
        wx: cam.wx,
        wy: cam.wy,
        wz: cam.wz,
        halfU: halfU,
        halfV: halfV,
        halfW: halfW
      });
    }

    return Ok({
      width: width,
      height: height,
      dark: dark,
      showEdges: showEdges,
      showAxes: showAxes,
      showLabels: showLabels,
      perspective: perspective,
      showGrid: showGrid,
      cols: grid.cols,
      rows: grid.rows,
      cellW: cellW,
      cellH: cellH,
      minX: bounds.minX,
      minY: bounds.minY,
      minZ: bounds.minZ,
      maxX: bounds.maxX,
      maxY: bounds.maxY,
      maxZ: bounds.maxZ,
      cx: cx,
      cy: cy,
      cz: cz,
      section: section == null ? null : {
        axis: section.axis,
        offset: section.offset,
        keepGreater: section.keepGreater,
        tag: section.tag
      },
      panels: panels,
      views: viewNames,
      triangleCount: triangleCount,
      bodyCount: bodyCount
    });
  }

  /**
   * Composite GPU-rendered transparent RGBA8 panel tiles over the studio gradient backdrop,
   * add grid dividers, 5x7 panel labels, and RGB orientation triads, and encode as zlib PNG.
   */
  public static function compositePanelTiles(plan:ShadedRenderPlan, tiles:Array<Bytes>):Bytes {
    final pixelCount = plan.width * plan.height;
    final pixels = Bytes.alloc(pixelCount * 4);
    final canvas = RenderCanvas(plan.width, plan.height, pixels, [], plan.dark);
    final bgTop = plan.dark ? RgbColor(26, 30, 38) : RgbColor(246, 248, 251);
    final bgBot = plan.dark ? RgbColor(36, 42, 52) : RgbColor(232, 237, 244);
    fillBackground(canvas, bgTop, bgBot);

    final sec = plan.section;
    final secPlane = sec == null ? null : SectionPlane(sec.axis, sec.offset, sec.keepGreater, sec.tag);

    for (idx in 0...plan.panels.length) {
      if (idx >= tiles.length) break;
      final panel = plan.panels[idx];
      final tile = tiles[idx];
      if (tile.length >= panel.w * panel.h * 4) {
        for (ty in 0...panel.h) {
          final dstRow = (panel.y + ty) * plan.width + panel.x;
          final srcRow = ty * panel.w;
          for (tx in 0...panel.w) {
            final sIdx = (srcRow + tx) * 4;
            final sa = tile.get(sIdx + 3) & 0xFF;
            if (sa == 0) continue;
            final dIdx = (dstRow + tx) * 4;
            final sr = tile.get(sIdx) & 0xFF;
            final sg = tile.get(sIdx + 1) & 0xFF;
            final sb = tile.get(sIdx + 2) & 0xFF;
            if (sa == 255) {
              pixels.set(dIdx, sr);
              pixels.set(dIdx + 1, sg);
              pixels.set(dIdx + 2, sb);
              pixels.set(dIdx + 3, 255);
            } else {
              final invA = 255 - sa;
              final dr = pixels.get(dIdx) & 0xFF;
              final dg = pixels.get(dIdx + 1) & 0xFF;
              final db = pixels.get(dIdx + 2) & 0xFF;
              pixels.set(dIdx, Math.trunc((sr * sa + dr * invA) / 255));
              pixels.set(dIdx + 1, Math.trunc((sg * sa + dg * invA) / 255));
              pixels.set(dIdx + 2, Math.trunc((sb * sa + db * invA) / 255));
              pixels.set(dIdx + 3, 255);
            }
          }
        }
      }
      final cam = CameraBasis(panel.label, panel.ux, panel.uy, panel.uz, panel.vx, panel.vy, panel.vz,
        panel.wx, panel.wy, panel.wz);
      final rect = PanelRect(panel.x, panel.y, panel.w, panel.h, plan.cx, plan.cy, plan.cz, 1.0);
      drawPanelDecorations(canvas, rect, cam, secPlane, plan.showAxes, plan.showLabels);
    }

    drawGridDividers(canvas, plan.cols, plan.rows, plan.cellW, plan.cellH);
    return Png.rgba(plan.width, plan.height, pixels);
  }

  /** Render one or more triangulated meshes into a multi-view shaded RGBA PNG image. */
  public static function renderPng(items:Array<ShadedMeshItem>,
      ?options:ShadedRenderOptions):Result<ShadedRenderResult, String> {
    if (items.length == 0) return Err("No mesh geometry to render");
    final width = clampInt(options?.width ?? 960, 160, 4096);
    final height = clampInt(options?.height ?? 720, 120, 4096);
    final showEdges = options?.showEdges ?? true;
    final showAxes = options?.showAxes ?? true;
    final showLabels = options?.showLabels ?? true;
    final dark = (options?.background ?? "light").trim().toLowerCase() == "dark";

    final cameras = try resolveCameras(options);
    final bounds = computeBounds(items);
    if (bounds == null) return Err("Mesh geometry contains no finite vertices");

    final section = try resolveSection(options, bounds);
    final pixelCount = width * height;
    final pixels = Bytes.alloc(pixelCount * 4);
    final depth = [for (_ in 0...pixelCount) Math.NEGATIVE_INFINITY];
    final canvas = RenderCanvas(width, height, pixels, depth, dark);

    final bgTop = dark ? RgbColor(26, 30, 38) : RgbColor(246, 248, 251);
    final bgBot = dark ? RgbColor(36, 42, 52) : RgbColor(232, 237, 244);
    fillBackground(canvas, bgTop, bgBot);

    final grid = computeGrid(cameras.length);
    final cellW = Math.trunc(width / grid.cols);
    final cellH = Math.trunc(height / grid.rows);

    var totalTriangles = 0;
    for (item in items) totalTriangles += Math.trunc(item.indexCount / 3);

    final viewNames:Array<String> = [];
    for (idx in 0...cameras.length) {
      final cam = cameras[idx];
      viewNames.push(cam.label);
      final col = idx % grid.cols;
      final row = Math.trunc(idx / grid.cols);
      final px = col * cellW;
      final py = row * cellH;
      final pw = col == grid.cols - 1 ? width - px : cellW;
      final ph = row == grid.rows - 1 ? height - py : cellH;
      final panel = fitPanel({x: px, y: py, w: pw, h: ph}, bounds, cam);

      for (item in items) {
        rasterizeItem(canvas, panel, cam, item, section);
      }
      if (showEdges) {
        final edgeColor = dark ? RgbColor(215, 224, 236) : RgbColor(30, 38, 48);
        for (item in items) {
          drawItemEdges(canvas, panel, cam, item, section, edgeColor);
        }
      }
      drawPanelDecorations(canvas, panel, cam, section, showAxes, showLabels);
    }

    drawGridDividers(canvas, grid.cols, grid.rows, cellW, cellH);

    final png = Png.rgba(width, height, pixels);
    return Ok({
      png: png,
      width: width,
      height: height,
      views: viewNames,
      triangleCount: totalTriangles,
      bodyCount: items.length
    });
  }

  static function resolveCameras(options:Null<ShadedRenderOptions>):Result<Array<CameraBasis>, String> {
    if (options != null && (options.azimuthDeg != null || options.elevationDeg != null)) {
      final az = options.azimuthDeg ?? -45.0;
      final el = options.elevationDeg ?? 35.264;
      if (!Math.isFinite(az) || !Math.isFinite(el)) {
        return Err("Camera azimuthDeg and elevationDeg must be finite numbers");
      }
      return Ok([orbitCamera(az, el)]);
    }
    final requested = options?.views;
    if (requested == null || requested.length == 0) {
      return Ok([for (v in DEFAULT_VIEWS) presetCamera(v) ?? orbitCamera(-45.0, 35.264)]);
    }
    final out:Array<CameraBasis> = [];
    for (raw in requested) {
      final key = raw.trim().toLowerCase();
      final cam = presetCamera(key);
      if (cam == null) {
        return Err('Unknown view "$raw" (expected front, back, left, right, top, bottom, iso, iso_back)');
      }
      out.push(cam);
    }
    return Ok(out);
  }

  static function presetCamera(key:String):Null<CameraBasis> {
    return switch key {
      case "front": CameraBasis("FRONT", 1, 0, 0, 0, 0, 1, 0, -1, 0);
      case "back": CameraBasis("BACK", -1, 0, 0, 0, 0, 1, 0, 1, 0);
      case "right": CameraBasis("RIGHT", 0, 1, 0, 0, 0, 1, 1, 0, 0);
      case "left": CameraBasis("LEFT", 0, -1, 0, 0, 0, 1, -1, 0, 0);
      case "top": CameraBasis("TOP", 1, 0, 0, 0, 1, 0, 0, 0, 1);
      case "bottom": CameraBasis("BOTTOM", 1, 0, 0, 0, -1, 0, 0, 0, -1);
      case "iso" | "isometric": orbitCamera(-45.0, 35.264, "ISO");
      case "iso_back" | "iso-back": orbitCamera(135.0, 35.264, "ISO BACK");
      default: null;
    };
  }

  static function orbitCamera(azimuthDeg:Float, elevationDeg:Float, ?customLabel:String):CameraBasis {
    final elClamped = Math.max(-89.5, Math.min(89.5, elevationDeg));
    final az = azimuthDeg * Math.PI / 180.0;
    final el = elClamped * Math.PI / 180.0;
    final cosEl = Math.cos(el);
    final wx = cosEl * Math.cos(az);
    final wy = cosEl * Math.sin(az);
    final wz = Math.sin(el);
    final ux = -Math.sin(az);
    final uy = Math.cos(az);
    final uz = 0.0;
    final vx = wy * uz - wz * uy;
    final vy = wz * ux - wx * uz;
    final vz = wx * uy - wy * ux;
    final vLen = Math.sqrt(vx * vx + vy * vy + vz * vz);
    final invV = vLen > 1e-12 ? 1.0 / vLen : 1.0;
    final label = customLabel ?? 'AZ ${Math.round(azimuthDeg)} EL ${Math.round(elevationDeg)}';
    return CameraBasis(label, ux, uy, uz, vx * invV, vy * invV, vz * invV, wx, wy, wz);
  }

  static function resolveSection(options:Null<ShadedRenderOptions>,
      bounds:SceneBounds):Result<Null<SectionPlane>, String> {
    final rawAxis = options?.sectionAxis;
    if (rawAxis == null || rawAxis.trim() == "") return Ok(null);
    final key = rawAxis.trim().toLowerCase();
    final centerX = (bounds.minX + bounds.maxX) * 0.5;
    final centerY = (bounds.minY + bounds.maxY) * 0.5;
    final centerZ = (bounds.minZ + bounds.maxZ) * 0.5;
    final explicitOffset = options?.sectionOffsetMm;
    if (explicitOffset != null && !Math.isFinite(explicitOffset)) {
      return Err("sectionOffsetMm must be a finite number");
    }
    return switch key {
      case "x" | "0":
        final off = explicitOffset ?? centerX;
        Ok(SectionPlane(0, off, false, 'SEC X=${Math.round(off)}'));
      case "y" | "1":
        final off = explicitOffset ?? centerY;
        Ok(SectionPlane(1, off, true, 'SEC Y=${Math.round(off)}'));
      case "z" | "2":
        final off = explicitOffset ?? centerZ;
        Ok(SectionPlane(2, off, false, 'SEC Z=${Math.round(off)}'));
      default:
        Err('Invalid sectionAxis "$rawAxis" (expected x, y, or z)');
    };
  }

  static function computeBounds(items:Array<ShadedMeshItem>):Null<SceneBounds> {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var any = false;
    for (item in items) {
      final verts = item.vertices;
      for (i in 0...item.vertexCount) {
        final base = i * 24;
        final x = verts.getDouble(base);
        final y = verts.getDouble(base + 8);
        final z = verts.getDouble(base + 16);
        if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) continue;
        any = true;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (z < minZ) minZ = z;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
        if (z > maxZ) maxZ = z;
      }
    }
    return any ? SceneBounds(minX, minY, minZ, maxX, maxY, maxZ) : null;
  }

  static function computeGrid(count:Int):{cols:Int, rows:Int} {
    if (count <= 1) return {cols: 1, rows: 1};
    if (count == 2) return {cols: 2, rows: 1};
    if (count <= 4) return {cols: 2, rows: 2};
    if (count <= 6) return {cols: 3, rows: 2};
    return {cols: 3, rows: 3};
  }

  static function fitPanel(box:{x:Int, y:Int, w:Int, h:Int}, bounds:SceneBounds, cam:CameraBasis):PanelRect {
    final cx = (bounds.minX + bounds.maxX) * 0.5;
    final cy = (bounds.minY + bounds.maxY) * 0.5;
    final cz = (bounds.minZ + bounds.maxZ) * 0.5;
    final hx = (bounds.maxX - bounds.minX) * 0.5;
    final hy = (bounds.maxY - bounds.minY) * 0.5;
    final hz = (bounds.maxZ - bounds.minZ) * 0.5;
    final halfU = Math.abs(cam.ux) * hx + Math.abs(cam.uy) * hy + Math.abs(cam.uz) * hz;
    final halfV = Math.abs(cam.vx) * hx + Math.abs(cam.vy) * hy + Math.abs(cam.vz) * hz;
    final spanU = Math.max(1e-3, halfU * 2.0);
    final spanV = Math.max(1e-3, halfV * 2.0);
    final usableW = Math.max(16.0, box.w * 0.80);
    final usableH = Math.max(16.0, (box.h - 26) * 0.80);
    final scale = Math.min(usableW / spanU, usableH / spanV);
    return PanelRect(box.x, box.y, box.w, box.h, cx, cy, cz, scale);
  }

  static function rasterizeItem(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis, item:ShadedMeshItem,
      section:Null<SectionPlane>):Void {
    final verts = item.vertices;
    final norms = item.normals;
    final hasNormals = norms != null && norms.length >= item.vertexCount * 24;
    final indices = item.indices;
    final triCount = Math.trunc(item.indexCount / 3);
    final vertCount = item.vertexCount;
    for (t in 0...triCount) {
      final i0 = indices.getInt32(t * 12);
      final i1 = indices.getInt32(t * 12 + 4);
      final i2 = indices.getInt32(t * 12 + 8);
      if (i0 < 0 || i1 < 0 || i2 < 0 || i0 >= vertCount || i1 >= vertCount || i2 >= vertCount) continue;

      final v0 = readVertex(verts, norms, hasNormals, i0);
      final v1 = readVertex(verts, norms, hasNormals, i1);
      final v2 = readVertex(verts, norms, hasNormals, i2);

      if (section == null) {
        final tri = projectTriangle(panel, cam, v0, v1, v2);
        if (tri != null) rasterizeTriangle(canvas, panel, tri, item, false);
      } else {
        final clipped = clipTriangle(v0, v1, v2, section);
        if (clipped.length >= 3) {
          final triA = projectTriangle(panel, cam, clipped[0], clipped[1], clipped[2]);
          if (triA != null) rasterizeTriangle(canvas, panel, triA, item, true);
        }
        if (clipped.length == 4) {
          final triB = projectTriangle(panel, cam, clipped[0], clipped[2], clipped[3]);
          if (triB != null) rasterizeTriangle(canvas, panel, triB, item, true);
        }
      }
    }
  }

  static function readVertex(verts:Bytes, norms:Null<Bytes>, hasNormals:Bool, index:Int):ClipVertex {
    final base = index * 24;
    final x = verts.getDouble(base);
    final y = verts.getDouble(base + 8);
    final z = verts.getDouble(base + 16);
    if (hasNormals && norms != null) {
      return ClipVertex(x, y, z, norms.getDouble(base), norms.getDouble(base + 8), norms.getDouble(base + 16));
    }
    return ClipVertex(x, y, z, 0.0, 0.0, 0.0);
  }

  static function signedSectionDist(v:ClipVertex, section:SectionPlane):Float {
    final coord = switch section.axis {
      case 0: v.x;
      case 1: v.y;
      default: v.z;
    };
    return section.keepGreater ? coord - section.offset : section.offset - coord;
  }

  static function clipTriangle(v0:ClipVertex, v1:ClipVertex, v2:ClipVertex,
      section:SectionPlane):Array<ClipVertex> {
    final input = [v0, v1, v2];
    final out:Array<ClipVertex> = [];
    for (i in 0...3) {
      final a = input[i];
      final b = input[(i + 1) % 3];
      final da = signedSectionDist(a, section);
      final db = signedSectionDist(b, section);
      final inA = da >= 0.0;
      final inB = db >= 0.0;
      if (inA) out.push(a);
      if (inA != inB) {
        final denom = da - db;
        final t = Math.abs(denom) > 1e-12 ? da / denom : 0.5;
        out.push(ClipVertex(a.x + (b.x - a.x) * t,
          a.y + (b.y - a.y) * t,
          a.z + (b.z - a.z) * t,
          a.nx + (b.nx - a.nx) * t,
          a.ny + (b.ny - a.ny) * t,
          a.nz + (b.nz - a.nz) * t));
      }
    }
    return out;
  }

  static function projectTriangle(panel:PanelRect, cam:CameraBasis, v0:ClipVertex, v1:ClipVertex,
      v2:ClipVertex):Null<ScreenTri> {
    final ex1 = v1.x - v0.x;
    final ey1 = v1.y - v0.y;
    final ez1 = v1.z - v0.z;
    final ex2 = v2.x - v0.x;
    final ey2 = v2.y - v0.y;
    final ez2 = v2.z - v0.z;
    final fnx = ey1 * ez2 - ez1 * ey2;
    final fny = ez1 * ex2 - ex1 * ez2;
    final fnz = ex1 * ey2 - ey1 * ex2;
    final fLen = Math.sqrt(fnx * fnx + fny * fny + fnz * fnz);
    if (!Math.isFinite(fLen) || fLen <= 1e-12) return null;
    final ufnx = fnx / fLen;
    final ufny = fny / fLen;
    final ufnz = fnz / fLen;
    final faceCamZ = ufnx * cam.wx + ufny * cam.wy + ufnz * cam.wz;
    final backface = faceCamZ < 0.0;

    final midX = panel.x + panel.w * 0.5;
    final midY = panel.y + 18.0 + (panel.h - 22.0) * 0.5;

    final d0x = v0.x - panel.cx;
    final d0y = v0.y - panel.cy;
    final d0z = v0.z - panel.cz;
    final x0 = midX + (d0x * cam.ux + d0y * cam.uy + d0z * cam.uz) * panel.scale;
    final y0 = midY - (d0x * cam.vx + d0y * cam.vy + d0z * cam.vz) * panel.scale;
    final z0 = d0x * cam.wx + d0y * cam.wy + d0z * cam.wz;

    final d1x = v1.x - panel.cx;
    final d1y = v1.y - panel.cy;
    final d1z = v1.z - panel.cz;
    final x1 = midX + (d1x * cam.ux + d1y * cam.uy + d1z * cam.uz) * panel.scale;
    final y1 = midY - (d1x * cam.vx + d1y * cam.vy + d1z * cam.vz) * panel.scale;
    final z1 = d1x * cam.wx + d1y * cam.wy + d1z * cam.wz;

    final d2x = v2.x - panel.cx;
    final d2y = v2.y - panel.cy;
    final d2z = v2.z - panel.cz;
    final x2 = midX + (d2x * cam.ux + d2y * cam.uy + d2z * cam.uz) * panel.scale;
    final y2 = midY - (d2x * cam.vx + d2y * cam.vy + d2z * cam.vz) * panel.scale;
    final z2 = d2x * cam.wx + d2y * cam.wy + d2z * cam.wz;

    final n0 = camSpaceNormal(v0, ufnx, ufny, ufnz, cam);
    final n1 = camSpaceNormal(v1, ufnx, ufny, ufnz, cam);
    final n2 = camSpaceNormal(v2, ufnx, ufny, ufnz, cam);
    return ScreenTri(x0, y0, z0, x1, y1, z1, x2, y2, z2, n0.x, n0.y, n0.z, n1.x, n1.y, n1.z, n2.x, n2.y, n2.z,
      backface);
  }

  static function camSpaceNormal(v:ClipVertex, fnx:Float, fny:Float, fnz:Float,
      cam:CameraBasis):{
        x:Float,
        y:Float,
        z:Float
      } {
    final lenSq = v.nx * v.nx + v.ny * v.ny + v.nz * v.nz;
    var wx = fnx;
    var wy = fny;
    var wz = fnz;
    if (Math.isFinite(lenSq) && lenSq > 1e-10) {
      final inv = 1.0 / Math.sqrt(lenSq);
      wx = v.nx * inv;
      wy = v.ny * inv;
      wz = v.nz * inv;
    }
    var cx = wx * cam.ux + wy * cam.uy + wz * cam.uz;
    var cy = wx * cam.vx + wy * cam.vy + wz * cam.vz;
    var cz = wx * cam.wx + wy * cam.wy + wz * cam.wz;
    if (cz < 0.0) {
      cx = -cx;
      cy = -cy;
      cz = -cz;
    }
    return {x: cx, y: cy, z: cz};
  }

  static function rasterizeTriangle(canvas:RenderCanvas, panel:PanelRect, tri:ScreenTri, item:ShadedMeshItem,
      sectioned:Bool):Void {
    final area = (tri.x1 - tri.x0) * (tri.y2 - tri.y0) - (tri.y1 - tri.y0) * (tri.x2 - tri.x0);
    if (Math.abs(area) < 1e-5) return;
    final invArea = 1.0 / area;

    final minX = Math.max(panel.x, Math.floor(Math.min(tri.x0, Math.min(tri.x1, tri.x2)))).toInt();
    final maxX = Math.min(panel.x + panel.w - 1, Math.ceil(Math.max(tri.x0, Math.max(tri.x1, tri.x2)))).toInt();
    final minY = Math.max(panel.y, Math.floor(Math.min(tri.y0, Math.min(tri.y1, tri.y2)))).toInt();
    final maxY = Math.min(panel.y + panel.h - 1, Math.ceil(Math.max(tri.y0, Math.max(tri.y1, tri.y2)))).toInt();
    if (minX > maxX || minY > maxY) return;

    final cutInterior = sectioned && tri.backface;
    final baseR = cutInterior ? 0.84 : item.r;
    final baseG = cutInterior ? 0.42 : item.g;
    final baseB = cutInterior ? 0.30 : item.b;
    final metallic = cutInterior ? 0.05 : item.metallic;
    final roughness = cutInterior ? 0.72 : item.roughness;
    final shininess = 10.0 + (1.0 - Math.max(0.0, Math.min(1.0, roughness))) * 54.0;
    final specWeight = 0.14 + 0.40 * Math.max(0.0, Math.min(1.0, metallic));

    final width = canvas.width;
    final depth = canvas.depth;
    final pixels = canvas.pixels;

    for (py in minY...(maxY + 1)) {
      final fy = py + 0.5;
      final rowOffset = py * width;
      for (px in minX...(maxX + 1)) {
        final fx = px + 0.5;
        final w0 = ((tri.x1 - fx) * (tri.y2 - fy) - (tri.y1 - fy) * (tri.x2 - fx)) * invArea;
        if (w0 < -1e-6) continue;
        final w1 = ((tri.x2 - fx) * (tri.y0 - fy) - (tri.y2 - fy) * (tri.x0 - fx)) * invArea;
        if (w1 < -1e-6) continue;
        final w2 = 1.0 - w0 - w1;
        if (w2 < -1e-6) continue;

        final z = w0 * tri.z0 + w1 * tri.z1 + w2 * tri.z2;
        final pIdx = rowOffset + px;
        if (z <= depth[pIdx]) continue;
        depth[pIdx] = z;

        var nx = w0 * tri.n0x + w1 * tri.n1x + w2 * tri.n2x;
        var ny = w0 * tri.n0y + w1 * tri.n1y + w2 * tri.n2y;
        var nz = w0 * tri.n0z + w1 * tri.n1z + w2 * tri.n2z;
        final nLen = Math.sqrt(nx * nx + ny * ny + nz * nz);
        if (nLen > 1e-12) {
          final invN = 1.0 / nLen;
          nx *= invN;
          ny *= invN;
          nz *= invN;
        }

        // Three-point studio CAD lighting (camera space: +X right, +Y up, +Z toward viewer).
        final keyDot = Math.max(0.0, nx * -0.45 + ny * 0.62 + nz * 0.64);
        final fillDot = Math.max(0.0, nx * 0.68 + ny * -0.22 + nz * 0.70);
        final rimDot = Math.max(0.0, nx * 0.12 + ny * -0.78 + nz * 0.30);
        final hemi = 0.25 + 0.11 * (ny * 0.5 + 0.5);

        // Halfway vector for key light + view (0, 0, 1).
        final hx = -0.45;
        final hy = 0.62;
        final hz = 1.64;
        final hLen = Math.sqrt(hx * hx + hy * hy + hz * hz);
        final ndh = Math.max(0.0, (nx * hx + ny * hy + nz * hz) / hLen);
        final spec = specWeight * Math.pow(ndh, shininess);

        final litR = baseR * (hemi + keyDot * 0.74 + fillDot * 0.22 + rimDot * 0.12) + spec * 0.96;
        final litG = baseG * (hemi + keyDot * 0.73 + fillDot * 0.25 + rimDot * 0.14) + spec * 0.97;
        final litB = baseB * (hemi + keyDot * 0.71 + fillDot * 0.29 + rimDot * 0.18) + spec;

        final byteIdx = pIdx * 4;
        pixels.set(byteIdx, toByte(litR));
        pixels.set(byteIdx + 1, toByte(litG));
        pixels.set(byteIdx + 2, toByte(litB));
        pixels.set(byteIdx + 3, 255);
      }
    }
  }

  static function drawItemEdges(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis, item:ShadedMeshItem,
      section:Null<SectionPlane>, color:RgbColor):Void {
    final segs = item.edgeSegments;
    if (segs == null || segs.length < 48) return;
    final segCount = Math.trunc(segs.length / 48);
    final midX = panel.x + panel.w * 0.5;
    final midY = panel.y + 18.0 + (panel.h - 22.0) * 0.5;
    final depthBias = 1.25 / Math.max(1e-4, panel.scale);

    for (s in 0...segCount) {
      final base = s * 48;
      var ax = segs.getDouble(base);
      var ay = segs.getDouble(base + 8);
      var az = segs.getDouble(base + 16);
      var bx = segs.getDouble(base + 24);
      var by = segs.getDouble(base + 32);
      var bz = segs.getDouble(base + 40);

      if (section != null) {
        final da = signedSectionDist(ClipVertex(ax, ay, az, 0, 0, 0), section);
        final db = signedSectionDist(ClipVertex(bx, by, bz, 0, 0, 0), section);
        if (da < 0.0 && db < 0.0) continue;
        if (da < 0.0 || db < 0.0) {
          final denom = da - db;
          final t = Math.abs(denom) > 1e-12 ? da / denom : 0.5;
          final ix = ax + (bx - ax) * t;
          final iy = ay + (by - ay) * t;
          final iz = az + (bz - az) * t;
          if (da < 0.0) {
            ax = ix;
            ay = iy;
            az = iz;
          } else {
            bx = ix;
            by = iy;
            bz = iz;
          }
        }
      }

      final dax = ax - panel.cx;
      final day = ay - panel.cy;
      final daz = az - panel.cz;
      final sx0 = midX + (dax * cam.ux + day * cam.uy + daz * cam.uz) * panel.scale;
      final sy0 = midY - (dax * cam.vx + day * cam.vy + daz * cam.vz) * panel.scale;
      final sz0 = dax * cam.wx + day * cam.wy + daz * cam.wz + depthBias;

      final dbx = bx - panel.cx;
      final dby = by - panel.cy;
      final dbz = bz - panel.cz;
      final sx1 = midX + (dbx * cam.ux + dby * cam.uy + dbz * cam.uz) * panel.scale;
      final sy1 = midY - (dbx * cam.vx + dby * cam.vy + dbz * cam.vz) * panel.scale;
      final sz1 = dbx * cam.wx + dby * cam.wy + dbz * cam.wz + depthBias;

      drawDepthLine(canvas, panel, ScreenSegment(sx0, sy0, sz0, sx1, sy1, sz1), color);
    }
  }

  static function drawDepthLine(canvas:RenderCanvas, panel:PanelRect, seg:ScreenSegment, color:RgbColor):Void {
    final dx = seg.x1 - seg.x0;
    final dy = seg.y1 - seg.y0;
    final steps = Math.ceil(Math.max(Math.abs(dx), Math.abs(dy)));
    if (steps <= 0) return;
    final minX = panel.x;
    final maxX = panel.x + panel.w - 1;
    final minY = panel.y;
    final maxY = panel.y + panel.h - 1;
    final invSteps = 1.0 / steps;
    final width = canvas.width;
    final depth = canvas.depth;
    final pixels = canvas.pixels;

    for (i in 0...(steps + 1)) {
      final t = i * invSteps;
      final px = Math.floor(seg.x0 + dx * t);
      final py = Math.floor(seg.y0 + dy * t);
      if (px < minX || px > maxX || py < minY || py > maxY) continue;
      final z = seg.z0 + (seg.z1 - seg.z0) * t;
      final pIdx = py * width + px;
      if (z < depth[pIdx]) continue;
      final byteIdx = pIdx * 4;
      final oldR = pixels.get(byteIdx);
      final oldG = pixels.get(byteIdx + 1);
      final oldB = pixels.get(byteIdx + 2);
      pixels.set(byteIdx, Math.trunc(oldR * 0.25 + color.r * 0.75));
      pixels.set(byteIdx + 1, Math.trunc(oldG * 0.25 + color.g * 0.75));
      pixels.set(byteIdx + 2, Math.trunc(oldB * 0.25 + color.b * 0.75));
      pixels.set(byteIdx + 3, 255);
    }
  }

  static function fillBackground(canvas:RenderCanvas, top:RgbColor, bottom:RgbColor):Void {
    final pixels = canvas.pixels;
    final width = canvas.width;
    final height = canvas.height;
    final denom = Math.max(1, height - 1);
    for (y in 0...height) {
      final t = y / denom;
      final r = Math.trunc(top.r + (bottom.r - top.r) * t);
      final g = Math.trunc(top.g + (bottom.g - top.g) * t);
      final b = Math.trunc(top.b + (bottom.b - top.b) * t);
      final row = y * width;
      for (x in 0...width) {
        final idx = (row + x) * 4;
        pixels.set(idx, r);
        pixels.set(idx + 1, g);
        pixels.set(idx + 2, b);
        pixels.set(idx + 3, 255);
      }
    }
  }

  static function drawGridDividers(canvas:RenderCanvas, cols:Int, rows:Int, cellW:Int, cellH:Int):Void {
    final border = canvas.dark ? RgbColor(58, 66, 80) : RgbColor(196, 204, 214);
    for (c in 1...cols) {
      final x = c * cellW;
      for (y in 0...canvas.height) setPixel(canvas, x, y, border);
    }
    for (r in 1...rows) {
      final y = r * cellH;
      for (x in 0...canvas.width) setPixel(canvas, x, y, border);
    }
  }

  static function drawPanelDecorations(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis,
      section:Null<SectionPlane>, showAxes:Bool, showLabels:Bool = true):Void {
    if (showLabels) {
      final label = section == null ? cam.label : '${cam.label} ${section.tag}';
      final textColor = canvas.dark ? RgbColor(220, 228, 238) : RgbColor(44, 54, 68);
      drawText(canvas, panel.x + 10, panel.y + 8, label, textColor);
    }

    if (!showAxes || panel.w < 80 || panel.h < 80) return;
    final ox = panel.x + 24.0;
    final oy = panel.y + panel.h - 24.0;
    final axisLen = 16.0;
    drawAxisRay(canvas, {ox: ox, oy: oy, dx: cam.ux * axisLen, dy: -cam.vx * axisLen}, RgbColor(214, 66, 66), "X");
    drawAxisRay(canvas, {ox: ox, oy: oy, dx: cam.uy * axisLen, dy: -cam.vy * axisLen}, RgbColor(54, 168, 82), "Y");
    drawAxisRay(canvas, {ox: ox, oy: oy, dx: cam.uz * axisLen, dy: -cam.vz * axisLen}, RgbColor(58, 122, 218), "Z");
  }

  static function drawAxisRay(canvas:RenderCanvas, ray:{ox:Float, oy:Float, dx:Float, dy:Float}, color:RgbColor,
      letter:String):Void {
    final steps = Math.ceil(Math.max(Math.abs(ray.dx), Math.abs(ray.dy)));
    if (steps >= 2) {
      for (i in 0...(steps + 1)) {
        final t = i / steps;
        setPixel(canvas, Math.round(ray.ox + ray.dx * t), Math.round(ray.oy + ray.dy * t), color);
      }
      drawText(canvas, Math.round(ray.ox + ray.dx * 1.25) - 2, Math.round(ray.oy + ray.dy * 1.25) - 3, letter,
        color);
    }
  }

  static function setPixel(canvas:RenderCanvas, x:Int, y:Int, color:RgbColor):Void {
    if (x < 0 || x >= canvas.width || y < 0 || y >= canvas.height) return;
    final idx = (y * canvas.width + x) * 4;
    canvas.pixels.set(idx, color.r);
    canvas.pixels.set(idx + 1, color.g);
    canvas.pixels.set(idx + 2, color.b);
    canvas.pixels.set(idx + 3, 255);
  }

  static function drawText(canvas:RenderCanvas, startX:Int, startY:Int, text:String, color:RgbColor):Void {
    var cursorX = startX;
    for (cp in text.toUpperCase().codePoints()) {
      final rows = glyph5x7(cp);
      if (rows != null) {
        for (ry in 0...7) {
          final bits = rows[ry];
          for (rx in 0...5) {
            if ((bits & (1 << (4 - rx))) != 0) setPixel(canvas, cursorX + rx, startY + ry, color);
          }
        }
      }
      cursorX += 6;
    }
  }

  static function glyph5x7(cp:Int):Null<Array<Int>> {
    return switch cp {
      case 65: [14, 17, 17, 31, 17, 17, 17]; // A
      case 66: [30, 17, 17, 30, 17, 17, 30]; // B
      case 67: [14, 17, 16, 16, 16, 17, 14]; // C
      case 68: [30, 17, 17, 17, 17, 17, 30]; // D
      case 69: [31, 16, 16, 30, 16, 16, 31]; // E
      case 70: [31, 16, 16, 30, 16, 16, 16]; // F
      case 71: [14, 17, 16, 23, 17, 17, 14]; // G
      case 72: [17, 17, 17, 31, 17, 17, 17]; // H
      case 73: [14, 4, 4, 4, 4, 4, 14]; // I
      case 75: [17, 18, 20, 24, 20, 18, 17]; // K
      case 76: [16, 16, 16, 16, 16, 16, 31]; // L
      case 77: [17, 27, 21, 21, 17, 17, 17]; // M
      case 78: [17, 25, 21, 19, 17, 17, 17]; // N
      case 79: [14, 17, 17, 17, 17, 17, 14]; // O
      case 80: [30, 17, 17, 30, 16, 16, 16]; // P
      case 82: [30, 17, 17, 30, 20, 18, 17]; // R
      case 83: [15, 16, 16, 14, 1, 1, 30]; // S
      case 84: [31, 4, 4, 4, 4, 4, 4]; // T
      case 88: [17, 17, 10, 4, 10, 17, 17]; // X
      case 89: [17, 17, 10, 4, 4, 4, 4]; // Y
      case 90: [31, 1, 2, 4, 8, 16, 31]; // Z
      case 48: [14, 17, 19, 21, 25, 17, 14]; // 0
      case 49: [4, 12, 4, 4, 4, 4, 14]; // 1
      case 50: [14, 17, 1, 2, 4, 8, 31]; // 2
      case 51: [30, 1, 1, 14, 1, 1, 30]; // 3
      case 52: [2, 6, 10, 18, 31, 2, 2]; // 4
      case 53: [31, 16, 30, 1, 1, 17, 14]; // 5
      case 54: [14, 16, 30, 17, 17, 17, 14]; // 6
      case 55: [31, 1, 2, 4, 8, 8, 8]; // 7
      case 56: [14, 17, 17, 14, 17, 17, 14]; // 8
      case 57: [14, 17, 17, 15, 1, 2, 12]; // 9
      case 45: [0, 0, 0, 31, 0, 0, 0]; // -
      case 61: [0, 0, 31, 0, 31, 0, 0]; // =
      default: null;
    };
  }

  static function toByte(v:Float):Int {
    final scaled = Math.round(Math.max(0.0, Math.min(1.0, v)) * 255.0);
    if (scaled < 0) return 0;
    return scaled > 255 ? 255 : scaled;
  }

  static function clampInt(v:Int, lo:Int, hi:Int):Int {
    if (v < lo) return lo;
    return v > hi ? hi : v;
  }
}
