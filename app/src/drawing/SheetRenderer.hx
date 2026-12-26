package app.drawing;

import cadkit.drawing.Drawing2D;
import cadkit.drawing.DrawingEntity;
import cadkit.drawing.DrawingLayer;
import cadkit.sheetmetal.Segment;
import drawingkit.Sheet;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import spatialkit.Vec2;
import std.bytes.Bytes;

/**
 * Shared 2D paper sheet renderer and DXF converter for `drawingkit.Sheet` documents.
 * Used by both architectural drawing sheets (`SheetView`) and mechanical 2D engineering
 * drawings (`MechanicalDrawingPanel`), including dashed hidden-line and centerline rendering.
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

  /**
   * Convert an entire composed `drawingkit.Sheet` (sheet frame, title block, projected views,
   * section hatches, BOM tables, balloons, GD&T frames, and dimensions) into a CadKit `Drawing2D`
   * in paper millimetres (Y-up CAD coordinates) ready for `Dxf.write(...)`.
   */
  public static function toDrawing2D(sheet:Sheet):Drawing2D {
    final entities:Array<DrawingEntity> = [];
    final h = sheet.height * 1.0;

    function addLine(layer:DrawingLayer, x1:Float, y1:Float, x2:Float, y2:Float):Void {
      final dx = x2 - x1, dy = y2 - y1;
      if (dx * dx + dy * dy <= 1e-10) return;
      entities.push(Curve(layer, Segment.line(new Vec2(x1, h - y1), new Vec2(x2, h - y2))));
    }

    function emitMarks(marks:Array<Mark>, styles:Null<Map<Int, MarkStyle>>, ox:Float, oy:Float):Void {
      for (index in 0...marks.length) {
        final style = styles == null ? null : styles.get(index);
        final layer:DrawingLayer = switch style?.styleName {
          case "hidden": DrawingLayer.Etch;
          case "section-hatch" | "callout-leader": DrawingLayer.Etch;
          case "dimension" | "callout-label" | "view-title" | "view-scale": DrawingLayer.Text;
          default: DrawingLayer.Outline;
        };
        switch marks[index] {
          case Line(x, y, u, v, _, _):
            addLine(layer, ox + x, oy + y, ox + u, oy + v);
          case Box(x, y, w, bh, _, stroke):
            if (stroke > 0 && w > 1e-5 && bh > 1e-5) {
              addLine(layer, ox + x, oy + y, ox + x + w, oy + y);
              addLine(layer, ox + x + w, oy + y, ox + x + w, oy + y + bh);
              addLine(layer, ox + x + w, oy + y + bh, ox + x, oy + y + bh);
              addLine(layer, ox + x, oy + y + bh, ox + x, oy + y);
            }
          case Polygon(points, _, _):
            if (points.length >= 2) {
              for (i in 0...points.length) {
                final a = points[i];
                final b = points[(i + 1) % points.length];
                addLine(layer, ox + a.x, oy + a.y, ox + b.x, oy + b.y);
              }
            }
          case Label(x, y, text, size, _):
            final ascii = toDxfR12Ascii(text);
            if (ascii != "" && size > 0.1)
              entities.push(Label(DrawingLayer.Text, new Vec2(ox + x, h - (oy + y)), size, ascii));
          case VerticalLabel(x, y, text, size, _):
            final ascii = toDxfR12Ascii(text);
            if (ascii != "" && size > 0.1)
              entities.push(Label(DrawingLayer.Text, new Vec2(ox + x, h - (oy + y)), size, ascii));
        }
      }
    }

    emitMarks(sheet.marks, sheet.markStyles, 0.0, 0.0);
    for (view in sheet.views) emitMarks(view.marks, view.markStyles, view.x, view.y);
    return new Drawing2D(entities);
  }

  /**
   * Transliterate Unicode engineering/GD&T symbols into standard DXF R12 printable ASCII
   * (using AutoCAD R12 `%%C`/`%%D`/`%%P` control codes where defined).
   */
  public static function toDxfR12Ascii(text:String):String {
    final mapped = text
      .replace("∅", "%%C")
      .replace("Ø", "%%C")
      .replace("ø", "%%C")
      .replace("°", "%%D")
      .replace("±", "%%P")
      .replace("⌖", "POS")
      .replace("⊥", "PERP")
      .replace("∥", "PAR")
      .replace("◎", "CONC")
      .replace("⌭", "CYL")
      .replace("○", "CIRC")
      .replace("⏥", "FLAT")
      .replace("·", "-")
      .replace("—", "-")
      .replace("–", "-")
      .replace("×", "x");
    final src = Bytes.ofString(mapped);
    final dst = Bytes.alloc(src.length);
    var len = 0;
    for (i in 0...src.length) {
      final b = src.get(i);
      if (b >= 32 && b <= 126) {
        dst.set(len, b);
        len++;
      }
    }
    return dst.getString(0, len).trim();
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
