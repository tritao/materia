package materia.image;

import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedPanelFrame;
import materia.image.ShadedMeshRenderer.ShadedPanelPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.image.ShadedMeshRenderer.ShadedRenderPlan;
import std.collections.ReadonlyArray;

/** Orthonormal camera basis (right `u`, up `v`, toward-viewer `w`) for a render panel. */
struct CameraBasis {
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

/** Analytical axis-aligned clipping plane for cross-section renders. */
struct SectionPlane {
  public final axis:Int;
  public final offset:Float;
  public final keepGreater:Bool;
  public final tag:String;
}

/** Fitted screen rectangle, world center, and orthographic scale for one panel. */
struct PanelRect {
  public final x:Int;
  public final y:Int;
  public final w:Int;
  public final h:Int;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final scale:Float;
}

/** Axis-aligned world-space bounding box of the rendered scene. */
struct SceneBounds {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

/**
 * Pure-data, Wasm-safe render planner shared by CPU and GPU shaded mesh backends.
 *
 * Computes scene bounds, resolves preset or custom orbit cameras and section planes,
 * lays out multi-view panel grids, and provides the default CAD palette and view parser.
 */
class ShadedRenderPlanner {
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

  /**
   * Resolve a panel-grid plan across `frames` using ONE shared world bounding box (locked scale
   * and framing) and ONE shared camera orientation (`iso` by default, custom `azimuthDeg`/
   * `elevationDeg`, or the first view in `options.views`). Uses a horizontal strip (1xN) when
   * `frames.length <= 4`, or 2xceil(N/2) when `frames.length > 4`.
   */
  public static function resolveFrameGridPlan(frames:Array<ShadedPanelFrame>,
      ?options:ShadedRenderOptions):Result<ShadedRenderPlan, String> {
    if (frames.length == 0) return Err("No frames to render");
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    var anyBounds = false;
    var totalTriangles = 0;
    var totalBodies = 0;
    for (frame in frames) {
      final fb = computeBounds(frame.items);
      if (fb != null) {
        anyBounds = true;
        if (fb.minX < minX) minX = fb.minX;
        if (fb.minY < minY) minY = fb.minY;
        if (fb.minZ < minZ) minZ = fb.minZ;
        if (fb.maxX > maxX) maxX = fb.maxX;
        if (fb.maxY > maxY) maxY = fb.maxY;
        if (fb.maxZ > maxZ) maxZ = fb.maxZ;
      }
      for (item in frame.items) totalTriangles += Math.trunc(item.indexCount / 3);
      totalBodies += frame.items.length;
    }
    if (totalBodies == 0) return Err("No mesh geometry to render");
    if (!anyBounds) return Err("Mesh geometry contains no finite vertices");

    final cam = try resolveFrameCamera(options);
    final cameras = [for (frame in frames) CameraBasis(frame.label, cam.ux, cam.uy, cam.uz, cam.vx, cam.vy, cam.vz,
      cam.wx, cam.wy, cam.wz)];
    final rows = frames.length <= 4 ? 1 : 2;
    final cols = frames.length <= 4 ? frames.length : Math.ceil(frames.length / 2.0);
    return buildPlan(SceneBounds(minX, minY, minZ, maxX, maxY, maxZ), cameras, {cols: cols, rows: rows}, options,
      totalTriangles, totalBodies);
  }

  /** Resolve cameras, section plane, and multi-view panel layout directly from explicit world bounds. */
  public static function resolvePlanForBounds(bounds:{final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
  }, ?options:ShadedRenderOptions, triangleCount:Int = 0, bodyCount:Int = 0):Result<ShadedRenderPlan, String> {
    final cameras = try resolveCameras(options);
    final sceneBounds = SceneBounds(bounds.minX, bounds.minY, bounds.minZ, bounds.maxX, bounds.maxY, bounds.maxZ);
    return buildPlan(sceneBounds, cameras, computeGrid(cameras.length), options, triangleCount, bodyCount);
  }

  static function buildPlan(bounds:SceneBounds, cameras:Array<CameraBasis>, grid:{cols:Int, rows:Int},
      options:Null<ShadedRenderOptions>, triangleCount:Int,
      bodyCount:Int):Result<ShadedRenderPlan, String> {
    final width = clampInt(options?.width ?? 960, 160, 4096);
    final height = clampInt(options?.height ?? 720, 120, 4096);
    final showEdges = options?.showEdges ?? true;
    final showAxes = options?.showAxes ?? true;
    final showLabels = options?.showLabels ?? true;
    final dark = (options?.background ?? "light").trim().toLowerCase() == "dark";
    final perspective = options?.perspective ?? false;
    final showGrid = options?.showGrid ?? false;

    final section = try resolveSection(options, bounds);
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

  /** Compute the finite axis-aligned bounding box covering all mesh vertices. */
  public static function computeBounds(items:Array<ShadedMeshItem>):Null<SceneBounds> {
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

  /** Compute grid column and row counts for `count` panels. */
  public static function computeGrid(count:Int):{cols:Int, rows:Int} {
    if (count <= 1) return {cols: 1, rows: 1};
    if (count == 2) return {cols: 2, rows: 1};
    if (count <= 4) return {cols: 2, rows: 2};
    if (count <= 6) return {cols: 3, rows: 2};
    return {cols: 3, rows: 3};
  }

  /** Fit `bounds` inside a panel rectangle under camera basis `cam`. */
  public static function fitPanel(box:{x:Int, y:Int, w:Int, h:Int}, bounds:SceneBounds, cam:CameraBasis):PanelRect {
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

  static function resolveFrameCamera(options:Null<ShadedRenderOptions>):Result<CameraBasis, String> {
    if (options != null && (options.azimuthDeg != null || options.elevationDeg != null)) {
      final az = options.azimuthDeg ?? -45.0;
      final el = options.elevationDeg ?? 35.264;
      if (!Math.isFinite(az) || !Math.isFinite(el)) {
        return Err("Camera azimuthDeg and elevationDeg must be finite numbers");
      }
      return Ok(orbitCamera(az, el));
    }
    final requested = options?.views;
    if (requested != null && requested.length > 0) {
      final raw = requested[0];
      final cam = presetCamera(raw.trim().toLowerCase());
      if (cam == null) {
        return Err('Unknown view "$raw" (expected front, back, left, right, top, bottom, iso, iso_back)');
      }
      return Ok(cam);
    }
    return Ok(presetCamera("iso") ?? orbitCamera(-45.0, 35.264, "ISO"));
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

  static function clampInt(v:Int, lo:Int, hi:Int):Int {
    if (v < lo) return lo;
    return v > hi ? hi : v;
  }
}
