package materia.drawing.ui;

import app.core.editor.viewport.DrawingSurface;
import materia.drawing.Sheet;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;

/** Paper-space origin and uniform scale for `SheetRenderer.drawMarks`. */
typedef SheetPlacement = {
  left:Float,
  top:Float,
  scale:Float
}

private typedef StrokeStyle = {
  ?dashSpec:String,
  scale:Float,
  color:Color,
  strokeWidth:Float
}

private typedef ArcGeometry = {
  cx:Float,
  cy:Float,
  r:Float,
  startDeg:Float,
  sweepDeg:Float
}

/**
 * Shared 2D paper sheet mark painter for `materia.drawing.Sheet` documents.
 * Used by both architectural drawing sheets (`SheetView`) and mechanical 2D engineering
 * drawings (`MechanicalDrawingPanel`), including dashed hidden-line and centreline strokes.
 */
class SheetRenderer {
  /** Parse a `#RRGGBB` hex string into a UI `Color`. */
  public static function parseHex(hex:String):Color {
    final n = Int.parse(hex.removePrefix("#"), 16).unwrapOr(0);
    return Color.fromBytes(n >> 16, (n >> 8) & 255, n & 255);
  }

  /** Paint an array of `materia.drawing.Sheet.Mark`s at `placement` (`left`, `top`, `scale`). */
  public static function drawMarks(canvas:Canvas, fonts:Null<FontCollection>, surface:DrawingSurface,
      marks:Array<Mark>, placement:SheetPlacement, ?styles:Map<Int, MarkStyle>):Void {
    final left = placement.left;
    final top = placement.top;
    final scale = placement.scale;
    for (index in 0...marks.length) {
      final style = styles?.get(index);
      switch marks[index] {
        case Polygon(points, ink, stroke):
          if (points.length < 3) continue;
          final path = PathBuilder();
          path.moveTo(left + points[0].x * scale, top + points[0].y * scale);
          for (i in 1...points.length) path.lineTo(left + points[i].x * scale, top + points[i].y * scale);
          final shape = path.close().build();
          canvas.fillTransient(shape, parseHex(ink));
          if (stroke > 0) canvas.strokeTransient(shape, parseHex(Sheet.dark), Math.max(0.6, stroke * scale));
        case Box(x, y, w, h, ink, stroke):
          final r = Rect(left + x * scale, top + y * scale, w * scale, h * scale);
          if (ink != "none" && ink != "") canvas.fillRect(r, parseHex(ink));
          if (stroke > 0) canvas.drawRectBorder(r, Math.max(0.6, stroke * scale), parseHex(Sheet.dark));
        case Line(x, y, u, v, ink, stroke):
          final x0 = left + x * scale;
          final y0 = top + y * scale;
          final x1 = left + u * scale;
          final y1 = top + v * scale;
          final sw = Math.max(0.6, stroke * scale);
          final c = parseHex(ink);
          final dash = style?.dashArray;
          if (dash != null && dash != "") {
            strokeDashed(canvas, x0, y0, x1, y1, {dashSpec: dash, scale: scale, color: c, strokeWidth: sw});
          }
          else {
            final path = PathBuilder();
            path.moveTo(x0, y0).lineTo(x1, y1);
            canvas.strokeTransient(path.build(), c, sw);
          }
        case Circle(cx, cy, r, ink, stroke):
          final fillHex = style?.fill;
          final hasFill = fillHex != null && fillHex != "" && fillHex != "none";
          if (Math.isFinite(r) && r > 1e-6 && (stroke > 0 || hasFill)) {
            final px = left + cx * scale;
            final py = top + cy * scale;
            final pr = r * scale;
            if (hasFill && fillHex != null) {
              final fillPath = PathBuilder();
              appendArcBezier(fillPath, px, py, pr, 0.0, Math.PI * 2.0, true);
              canvas.fillTransient(fillPath.close().build(), parseHex(fillHex));
            }
            if (stroke > 0) {
              final sw = Math.max(0.6, stroke * scale);
              final c = parseHex(ink);
              final dash = style?.dashArray;
              strokeArc(canvas, {cx: px, cy: py, r: pr, startDeg: 0.0, sweepDeg: 360.0},
                {dashSpec: dash, scale: scale, color: c, strokeWidth: sw});
            }
          }
        case Arc(cx, cy, r, startDeg, sweepDeg, ink, stroke):
          if (Math.isFinite(r) && r > 1e-6 && Math.isFinite(startDeg) && Math.isFinite(sweepDeg) && stroke > 0) {
            final px = left + cx * scale;
            final py = top + cy * scale;
            final pr = r * scale;
            final sw = Math.max(0.6, stroke * scale);
            final c = parseHex(ink);
            final dash = style?.dashArray;
            strokeArc(canvas, {cx: px, cy: py, r: pr, startDeg: startDeg, sweepDeg: sweepDeg},
              {dashSpec: dash, scale: scale, color: c, strokeWidth: sw});
          }
        case VerticalLabel(x, y, text, size, ink):
          canvas.save();
          canvas.translate(left + x * scale, top + y * scale);
          canvas.rotate(-Math.PI / 2);
          surface.label(canvas, fonts, text, {
            cx: 0,
            cy: 0,
            max: 4096,
            color: parseHex(ink),
            size: Math.max(6.0, size * scale)
          });
          canvas.restore();
        case Label(x, y, text, size, ink):
          surface.label(canvas, fonts, text, {
            cx: left + x * scale,
            cy: top + y * scale,
            max: 4096,
            color: parseHex(ink),
            size: Math.max(6.0, size * scale)
          });
      }
    }
  }

  /** Parse an SVG `stroke-dasharray` string (space- or comma-separated) scaled to screen pixels. */
  public static function parseDashPattern(dashSpec:String, scale:Float):Array<Float> {
    final pattern:Array<Float> = [];
    for (tok in dashSpec.replace(",", " ").split(" ")) {
      final trimmed = tok.trim();
      if (trimmed == "") continue;
      switch Float.parse(trimmed) {
        case Ok(v) if (Math.isFinite(v) && v > 0.05): pattern.push(Math.max(1.5, v * scale));
        default:
      }
    }
    return pattern;
  }

  static function strokeDashed(canvas:Canvas, x0:Float, y0:Float, x1:Float, y1:Float, style:StrokeStyle):Void {
    final dx = x1 - x0;
    final dy = y1 - y0;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return;
    final pattern = style.dashSpec != null ? parseDashPattern(style.dashSpec, style.scale) : [];
    if (pattern.length < 2) {
      final path = PathBuilder();
      path.moveTo(x0, y0).lineTo(x1, y1);
      canvas.strokeTransient(path.build(), style.color, style.strokeWidth);
      return;
    }
    final ux = dx / len;
    final uy = dy / len;
    final path = PathBuilder();
    var pos = 0.0;
    var idx = 0;
    var drawOn = true;
    var hasSeg = false;
    while (pos < len) {
      final segLen = pattern[idx % pattern.length];
      final end = Math.min(len, pos + segLen);
      if (drawOn && end > pos + 0.1) {
        path.moveTo(x0 + ux * pos, y0 + uy * pos).lineTo(x0 + ux * end, y0 + uy * end);
        hasSeg = true;
      }
      pos = end;
      idx++;
      drawOn = !drawOn;
    }
    if (hasSeg) canvas.strokeTransient(path.build(), style.color, style.strokeWidth);
  }

  static function appendArcBezier(path:PathBuilder, cx:Float, cy:Float, r:Float, startRad:Float,
      sweepRad:Float, moveToStart:Bool):Void {
    final absSweep = Math.abs(sweepRad);
    if (absSweep < 1e-6) return;
    final segments = Math.max(1, Math.ceil(absSweep / (Math.PI * 0.5))).toInt();
    final step = sweepRad / segments;
    final alpha = (4.0 / 3.0) * Math.tan(step * 0.25);
    if (moveToStart) path.moveTo(cx + Math.cos(startRad) * r, cy + Math.sin(startRad) * r);
    for (i in 0...segments) {
      final t0 = startRad + step * i;
      final t1 = t0 + step;
      final cos0 = Math.cos(t0);
      final sin0 = Math.sin(t0);
      final cos1 = Math.cos(t1);
      final sin1 = Math.sin(t1);
      final x0 = cx + cos0 * r;
      final y0 = cy + sin0 * r;
      final x3 = cx + cos1 * r;
      final y3 = cy + sin1 * r;
      path.cubicTo(x0 - alpha * r * sin0,
        y0 + alpha * r * cos0,
        x3 + alpha * r * sin1,
        y3 - alpha * r * cos1,
        x3,
        y3);
    }
  }

  static function strokeArc(canvas:Canvas, arc:ArcGeometry, style:StrokeStyle):Void {
    final clampedSweep = if (Math.abs(arc.sweepDeg) >= 360.0)(if (arc.sweepDeg >= 0.0) 360.0 else -360.0)
      else arc.sweepDeg;
    if (Math.abs(clampedSweep) < 1e-4 || arc.r < 1e-4) return;
    final startRad = arc.startDeg * Math.PI / 180.0;
    final sweepRad = clampedSweep * Math.PI / 180.0;
    final dashSpec = style.dashSpec;
    final pattern = dashSpec != null && dashSpec != "" ? parseDashPattern(dashSpec, style.scale) : [];
    if (pattern.length < 2) {
      final path = PathBuilder();
      appendArcBezier(path, arc.cx, arc.cy, arc.r, startRad, sweepRad, true);
      if (Math.abs(clampedSweep) >= 359.999) path.close();
      canvas.strokeTransient(path.build(), style.color, style.strokeWidth);
      return;
    }
    final totalLen = arc.r * Math.abs(sweepRad);
    final dir = sweepRad >= 0.0 ? 1.0 : -1.0;
    final path = PathBuilder();
    var pos = 0.0;
    var idx = 0;
    var drawOn = true;
    var hasSeg = false;
    while (pos < totalLen) {
      final segLen = pattern[idx % pattern.length];
      final end = Math.min(totalLen, pos + segLen);
      if (drawOn && end > pos + 0.1) {
        final a0 = startRad + dir * (pos / arc.r);
        final dA = dir * ((end - pos) / arc.r);
        appendArcBezier(path, arc.cx, arc.cy, arc.r, a0, dA, true);
        hasSeg = true;
      }
      pos = end;
      idx++;
      drawOn = !drawOn;
    }
    if (hasSeg) canvas.strokeTransient(path.build(), style.color, style.strokeWidth);
  }
}
