package app.drawing;

import drawingkit.Sheet;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;

/**
 * Shared 2D paper sheet mark painter for `drawingkit.Sheet` documents.
 * Used by both architectural drawing sheets (`SheetView`) and mechanical 2D engineering
 * drawings (`MechanicalDrawingPanel`), including dashed hidden-line and centreline strokes.
 */
class SheetRenderer {
  /** Parse a `#RRGGBB` hex string into a UI `Color`. */
  public static function parseHex(hex:String):Color {
    final n = Int.parse(hex.removePrefix("#"), 16).unwrapOr(0);
    return Color.fromBytes(n >> 16, (n >> 8) & 255, n & 255);
  }

  /** Paint an array of `drawingkit.Sheet.Mark`s at paper origin `(left, top)` scaled by `scale`. */
  public static function drawMarks(canvas:Canvas, fonts:Null<FontCollection>, surface:DrawingSurface,
      marks:Array<Mark>, left:Float, top:Float, scale:Float, ?styles:Map<Int, MarkStyle>):Void {
    for (index in 0...marks.length) {
      final style = styles == null ? null : styles.get(index);
      switch marks[index] {
        case Polygon(points, ink, stroke):
          if (points.length < 3) continue;
          final path = new PathBuilder();
          path.moveTo(left + points[0].x * scale, top + points[0].y * scale);
          for (i in 1...points.length) path.lineTo(left + points[i].x * scale, top + points[i].y * scale);
          final shape = path.close().build();
          canvas.fillTransient(shape, parseHex(ink));
          if (stroke > 0) canvas.strokeTransient(shape, parseHex(Sheet.dark), Math.max(0.6, stroke * scale));
        case Box(x, y, w, h, ink, stroke):
          final r = new Rect(left + x * scale, top + y * scale, w * scale, h * scale);
          if (ink != "none" && ink != "") canvas.fillRect(r, parseHex(ink));
          if (stroke > 0) canvas.drawRectBorder(r, Math.max(0.6, stroke * scale), parseHex(Sheet.dark));
        case Line(x, y, u, v, ink, stroke):
          final x0 = left + x * scale, y0 = top + y * scale;
          final x1 = left + u * scale, y1 = top + v * scale;
          final sw = Math.max(0.6, stroke * scale);
          final c = parseHex(ink);
          final dash = style == null ? null : style.dashArray;
          if (dash != null && dash != "") strokeDashed(canvas, x0, y0, x1, y1, dash, scale, c, sw);
          else {
            final path = new PathBuilder();
            path.moveTo(x0, y0).lineTo(x1, y1);
            canvas.strokeTransient(path.build(), c, sw);
          }
        case VerticalLabel(x, y, text, size, ink):
          canvas.save();
          canvas.translate(left + x * scale, top + y * scale);
          canvas.rotate(-Math.PI / 2);
          surface.label(canvas, fonts, text, 0, 0, 4096, parseHex(ink), Math.max(6.0, size * scale));
          canvas.restore();
        case Label(x, y, text, size, ink):
          surface.label(canvas, fonts, text, left + x * scale, top + y * scale, 4096, parseHex(ink),
            Math.max(6.0, size * scale));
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

  static function strokeDashed(canvas:Canvas, x0:Float, y0:Float, x1:Float, y1:Float, dashSpec:String,
      scale:Float, color:Color, strokeWidth:Float):Void {
    final dx = x1 - x0, dy = y1 - y0;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4) return;
    final pattern = parseDashPattern(dashSpec, scale);
    if (pattern.length < 2) {
      final path = new PathBuilder();
      path.moveTo(x0, y0).lineTo(x1, y1);
      canvas.strokeTransient(path.build(), color, strokeWidth);
      return;
    }
    final ux = dx / len, uy = dy / len;
    final path = new PathBuilder();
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
    if (hasSeg) canvas.strokeTransient(path.build(), color, strokeWidth);
  }
}
