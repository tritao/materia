package app.core.editor.viewport;

import app.core.drawing.DrawingSurface;
import app.core.ui.PerspectiveCamera;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.core.UiKey;

/** Projected screen-space geometry for a 3D drag-handle arrow. */
typedef ProjectedHandleArrow = {
  final ox:Float;
  final oy:Float;
  final tx:Float;
  final ty:Float;
  final dx:Float;
  final dy:Float;
}

/**
 * Shared 3D viewport gizmo rendering, screen-space projection, hit-testing, and Manifold
 * fast-preview HUD badge helpers used by both `.part.hxon` (`PartHandles`) and parametric
 * assembly (`BlueprintViewportHandles`) drag handles.
 */
class ViewportHandleGizmo {
  public static inline final FAST_PREVIEW_BADGE:String = "Fast Preview (Manifold)";

  /** Project a fixed-pixel-length arrow from a 3D world origin along a unit 3D axis. */
  public static function projectScreenArrow(origin:Array<Float>, axis:Array<Float>, shaftPixels:Float,
      camera:PerspectiveCamera, width:Float, height:Float):Null<ProjectedHandleArrow> {
    final p0 = camera.project(origin[0], origin[1], origin[2], width, height);
    final step = Math.max(0.005, camera.distance * 0.05);
    final p1 = camera.project(origin[0] + axis[0] * step, origin[1] + axis[1] * step, origin[2] + axis[2] * step,
      width, height);
    if (p0 == null || p1 == null) return null;
    final vx = p1.x - p0.x;
    final vy = p1.y - p0.y;
    final len = Math.sqrt(vx * vx + vy * vy);
    if (len < 1e-4) return null;
    final dx = vx / len;
    final dy = vy / len;
    return {
      ox: p0.x,
      oy: p0.y,
      tx: p0.x + dx * shaftPixels,
      ty: p0.y + dy * shaftPixels,
      dx: dx,
      dy: dy
    };
  }

  /** Estimate millimetres per screen pixel along a 3D world axis at `origin`. */
  public static function computeMmPerPixel(origin:Array<Float>, axis:Array<Float>, camera:PerspectiveCamera,
      width:Float, height:Float):Float {
    final p0 = camera.project(origin[0], origin[1], origin[2], width, height);
    final probeMetres = 0.01; // 10 mm
    final p1 = camera.project(origin[0] + axis[0] * probeMetres, origin[1] + axis[1] * probeMetres,
      origin[2] + axis[2] * probeMetres, width, height);
    if (p0 != null && p1 != null) {
      final px = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
      if (px > 0.25) return (probeMetres * 1000.0) / px;
    }
    return Math.max(0.05, camera.pixelSizeAt(camera.distance, height) * 1000.0);
  }

  /** Shortest Euclidean distance in screen pixels from `(px, py)` to segment `(x0, y0)-(x1, y1)`. */
  public static function pointToSegmentDistance(px:Float, py:Float, x0:Float, y0:Float, x1:Float, y1:Float):Float {
    final dx = x1 - x0;
    final dy = y1 - y0;
    final lenSq = dx * dx + dy * dy;
    final t = lenSq <= 1e-6 ? 0.0 : Math.max(0.0, Math.min(1.0, ((px - x0) * dx + (py - y0) * dy) / lenSq));
    final rx = px - (x0 + t * dx);
    final ry = py - (y0 + t * dy);
    return Math.sqrt(rx * rx + ry * ry);
  }

  /** Hit-test the outer portion of a screen-space arrow shaft. */
  public static function hitShaft(px:Float, py:Float, x0:Float, y0:Float, x1:Float, y1:Float,
      ?options:{?minT:Float, ?maxT:Float, ?hitRadius:Float}):Bool {
    final minT = options?.minT ?? 0.25;
    final maxT = options?.maxT ?? 1.05;
    final hitRadius = options?.hitRadius ?? 9.0;
    final vx = x1 - x0;
    final vy = y1 - y0;
    final len2 = vx * vx + vy * vy;
    if (len2 < 1.0) return false;
    final t = ((px - x0) * vx + (py - y0) * vy) / len2;
    if (t < minT || t > maxT) return false;
    final dx = px - (x0 + t * vx);
    final dy = py - (y0 + t * vy);
    return dx * dx + dy * dy <= hitRadius * hitRadius;
  }

  /** Parse a numeric input key (`0-9`, keypad `0-9`, `.`, `-`) during precision handle drag. */
  public static function parseNumericKey(key:UiKey):Null<String> {
    final code = key.rawValue;
    if (code >= 48 && code <= 57) return String.fromCharCode(code);
    if (code >= UiKey.Kp0.rawValue && code <= UiKey.Kp0.rawValue + 9)
      return String.fromCharCode(48 + code - UiKey.Kp0.rawValue);
    if (key == UiKey.Period || key == UiKey.KpDecimal) return ".";
    if (key == UiKey.Minus || key == UiKey.KpSubtract) return "-";
    return null;
  }

  /** Paint a 3D drag-handle arrow (optional emphasis halo, shaft, triangular tip, and anchor dot). */
  public static function paintArrow(canvas:Canvas, x0:Float, y0:Float, x1:Float, y1:Float, style:{final color:Color;
  final emphasized:Bool;
  ?haloColor:Color,
    ?whiteRingDot:Bool}):Void {
    final color = style.color;
    final emphasized = style.emphasized;
    final haloColor = style.haloColor;
    final whiteRingDot = style.whiteRingDot ?? false;
    final dx = x1 - x0;
    final dy = y1 - y0;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return;
    final ux = dx / len;
    final uy = dy / len;

    if (emphasized && haloColor != null) {
      canvas.strokeTransient(PathBuilder().moveTo(x0, y0).lineTo(x1, y1).build(), haloColor, 7.0);
    }

    final headLen = emphasized ? 14.0 : 12.0;
    final headHalfW = emphasized ? 6.5 : 5.5;
    final baseX = x1 - ux * headLen;
    final baseY = y1 - uy * headLen;
    canvas.strokeTransient(PathBuilder().moveTo(x0, y0).lineTo(baseX, baseY).build(), color,
      emphasized ? 3.8 : 2.6);

    final head = PathBuilder()
      .moveTo(x1, y1)
      .lineTo(baseX - uy * headHalfW, baseY + ux * headHalfW)
      .lineTo(baseX + uy * headHalfW, baseY - ux * headHalfW)
      .close()
      .build();
    canvas.fillTransient(head, color);

    final dotR = emphasized ? 4.5 : 3.5;
    if (whiteRingDot) {
      canvas.fillRoundedRect(Rect(x0 - dotR, y0 - dotR, dotR * 2.0, dotR * 2.0), dotR,
        Color.rgba(1.0, 1.0, 1.0, 1.0));
      final innerR = Math.max(1.5, dotR - 1.5);
      canvas.fillRoundedRect(Rect(x0 - innerR, y0 - innerR, innerR * 2.0, innerR * 2.0), innerR, color);
    } else {
      canvas.fillRoundedRect(Rect(x0 - dotR, y0 - dotR, dotR * 2.0, dotR * 2.0), dotR, color);
    }
  }

  /** Paint a viewport-clamped rounded readout pill with optional emphasis border. */
  public static function paintReadoutPill(canvas:Canvas, surface:DrawingSurface, fonts:Null<FontCollection>,
    spec:{final cx:Float;
  final cy:Float;
  final viewportWidth:Float;
  final viewportHeight:Float;
  final text:String;
  final bgColor:Color;
  ?borderColor:Color,
    ?minWidth:Float,
    ?maxWidth:Float}):Void {
    final minWidth = spec.minWidth ?? 54.0;
    final maxWidth = spec.maxWidth ?? 210.0;
    final pillW = Math.max(minWidth, Math.min(maxWidth, 18.0 + spec.text.codePointCount() * 6.8));
    final pillH = 20.0;
    final clampedX = Math.max(pillW * 0.5 + 8.0, Math.min(spec.viewportWidth - pillW * 0.5 - 8.0, spec.cx));
    final clampedY = Math.max(pillH * 0.5 + 8.0, Math.min(spec.viewportHeight - pillH * 0.5 - 8.0, spec.cy));
    final rect = Rect(clampedX - pillW * 0.5, clampedY - pillH * 0.5, pillW, pillH);
    canvas.fillRoundedRect(rect, 5.0, spec.bgColor);
    if (spec.borderColor != null) canvas.drawRectBorder(rect, 1.5, spec.borderColor);
    surface.label(canvas, fonts, spec.text, {
      cx: clampedX,
      cy: clampedY,
      max: pillW - 10.0,
      color: Color.rgba(0.96, 0.98, 1.0, 1.0),
      size: 11.0
    });
  }

  /** Paint the shared top-left `Fast Preview (Manifold)` HUD badge + optional live drag readout. */
  public static function paintFastPreviewHud(canvas:Canvas, surface:DrawingSurface, fonts:Null<FontCollection>,
      width:Float, height:Float, readout:Null<String>):Void {
    final bg = Color.rgba(0.06, 0.11, 0.18, 0.92);
    final accent = Color.rgba(0.14, 0.82, 0.94, 1.0);
    final white = Color.rgba(0.96, 0.98, 1.0, 1.0);
    final subText = Color.rgba(0.76, 0.92, 0.98, 1.0);

    final badgeW = Math.min(Math.max(196.0, width - 32.0),
      readout == null ? 204.0 : Math.max(220.0, 32.0 + readout.codePointCount() * 7.2));
    final badgeH = readout == null ? 28.0 : 48.0;
    final x = 16.0;
    final y = Math.min(16.0, Math.max(8.0, height - badgeH - 8.0));

    canvas.fillRoundedRect(Rect(x, y, badgeW, badgeH), 6.0, bg);
    canvas.drawRectBorder(Rect(x, y, badgeW, badgeH), 1.5, accent);
    canvas.fillRoundedRect(Rect(x + 10.0, y + 10.0, 8.0, 8.0), 4.0, accent);
    surface.label(canvas, fonts, FAST_PREVIEW_BADGE, {
      cx: x + badgeW * 0.5 + 6.0,
      cy: y + 14.0,
      max: badgeW - 28.0,
      color: white,
      size: 11.5
    });
    if (readout != null) {
      surface.label(canvas, fonts, readout, {
        cx: x + badgeW * 0.5,
        cy: y + 34.0,
        max: badgeW - 16.0,
        color: subText,
        size: 12.0
      });
    }
  }
}
