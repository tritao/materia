package materia.image;

import materia.image.ShadedMeshRenderer.ShadedPanelPlan;
import materia.image.ShadedMeshRenderer.ShadedRenderPlan;
import materia.image.ShadedRenderPlanner.CameraBasis;
import materia.image.ShadedRenderPlanner.PanelRect;
import materia.image.ShadedRenderPlanner.SectionPlane;
import std.bytes.Bytes;

/** RGBA8 framebuffer and optional depth buffer shared between software rasterizer and compositor. */
struct RenderCanvas {
  public final width:Int;
  public final height:Int;
  public final pixels:Bytes;
  public final depth:Array<Float>;
  public final dark:Bool;
}

/** Integer RGB color tuple in `[0..255]`. */
struct RgbColor {
  public final r:Int;
  public final g:Int;
  public final b:Int;
}

/**
 * Pure-Haxe, Wasm-safe panel compositor and overlay renderer for shaded inspection sheets.
 *
 * Draws studio backdrop gradients, alpha-over composites GPU-rendered RGBA8 panel tiles,
 * adds grid dividers, 5x7 bitmap panel labels, and RGB orientation triads, and encodes PNG output.
 */
class ShadedRenderCompositor {
  /**
   * Composite GPU-rendered transparent RGBA8 panel tiles over the studio gradient backdrop,
   * add grid dividers, 5x7 panel labels, and RGB orientation triads, returning raw RGBA8 pixels.
   */
  public static function compositePanelRgba(plan:ShadedRenderPlan, tiles:Array<Bytes>):Bytes {
    final pixelCount = plan.width * plan.height;
    final pixels = Bytes.alloc(pixelCount * 4);
    final canvas = RenderCanvas(plan.width, plan.height, pixels, [], plan.dark);
    fillStudioBackground(canvas);

    final sec = plan.section;
    final secPlane = sec == null ? null : SectionPlane(sec.axis, sec.offset, sec.keepGreater, sec.tag);

    for (idx in 0...plan.panels.length) {
      if (idx >= tiles.length) break;
      final panel = plan.panels[idx];
      blitTileAlphaOver(pixels, plan.width, panel, tiles[idx]);
      final cam = CameraBasis(panel.label, panel.ux, panel.uy, panel.uz, panel.vx, panel.vy, panel.vz,
        panel.wx, panel.wy, panel.wz);
      final rect = PanelRect(panel.x, panel.y, panel.w, panel.h, plan.cx, plan.cy, plan.cz, 1.0);
      drawPanelDecorations(canvas, rect, cam, secPlane, plan.showAxes, plan.showLabels);
    }

    drawGridDividers(canvas, plan.cols, plan.rows, plan.cellW, plan.cellH);
    return pixels;
  }

  /**
   * Composite GPU-rendered transparent RGBA8 panel tiles over the studio gradient backdrop,
   * add grid dividers, 5x7 panel labels, and RGB orientation triads, and encode as zlib PNG.
   */
  public static function compositePanelTiles(plan:ShadedRenderPlan, tiles:Array<Bytes>):Bytes
    return Png.rgba(plan.width, plan.height, compositePanelRgba(plan, tiles));

  /** Fill `canvas` with the default light or dark studio vertical backdrop gradient. */
  public static function fillStudioBackground(canvas:RenderCanvas):Void {
    final bgTop = canvas.dark ? RgbColor(26, 30, 38) : RgbColor(246, 248, 251);
    final bgBot = canvas.dark ? RgbColor(36, 42, 52) : RgbColor(232, 237, 244);
    fillBackground(canvas, bgTop, bgBot);
  }

  /** Fill `canvas` with a vertical linear gradient from `top` to `bottom`. */
  public static function fillBackground(canvas:RenderCanvas, top:RgbColor, bottom:RgbColor):Void {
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

  /** Draw 1-pixel divider lines between cells of a `cols x rows` panel grid. */
  public static function drawGridDividers(canvas:RenderCanvas, cols:Int, rows:Int, cellW:Int, cellH:Int):Void {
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

  /** Draw panel label and RGB orientation axes triad onto `canvas`. */
  public static function drawPanelDecorations(canvas:RenderCanvas, panel:PanelRect, cam:CameraBasis,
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

  static function blitTileAlphaOver(pixels:Bytes, width:Int, panel:ShadedPanelPlan, tile:Bytes):Void {
    if (tile.length < panel.w * panel.h * 4) return;
    for (ty in 0...panel.h) {
      final dstRow = (panel.y + ty) * width + panel.x;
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
      case 81: [14, 17, 17, 17, 21, 18, 13]; // Q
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
      case 37: [25, 25, 2, 4, 8, 19, 19]; // %
      case 45: [0, 0, 0, 31, 0, 0, 0]; // -
      case 46: [0, 0, 0, 0, 0, 12, 12]; // .
      case 47: [1, 1, 2, 4, 8, 16, 16]; // /
      case 58: [0, 12, 12, 0, 12, 12, 0]; // :
      case 61: [0, 0, 31, 0, 31, 0, 0]; // =
      case 91: [14, 8, 8, 8, 8, 8, 14]; // [
      case 93: [14, 2, 2, 2, 2, 2, 14]; // ]
      default: null;
    };
  }
}
