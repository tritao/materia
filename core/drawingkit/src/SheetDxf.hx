package drawingkit;

import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import std.bytes.Bytes;
import std.fs.Files;
import std.text.StringBuilder;

/**
 * Exports a validated `drawingkit.Sheet` to standard AutoCAD R12 (`AC1009`) ASCII DXF
 * in paper millimetres (Y-up CAD coordinates), preserving engineering layers, linetypes
 * (`CONTINUOUS`, `DASHED`, `CENTER`), and R12 ASCII symbol escapes (`%%C`, `%%D`, `%%P`).
 */
class SheetDxf {
  static inline final LAYER_VISIBLE = "VISIBLE";
  static inline final LAYER_HIDDEN = "HIDDEN";
  static inline final LAYER_CENTER = "CENTER";
  static inline final LAYER_SECTION = "SECTION";
  static inline final LAYER_HATCH = "HATCH";
  static inline final LAYER_DIMENSION = "DIMENSION";
  static inline final LAYER_TEXT = "TEXT";

  /** Render a validated `drawingkit.Sheet` to R12 ASCII DXF text. */
  public static function render(sheet:Sheet):Result<String, String> {
    final issue = sheet.problem();
    if (issue != "") return Err(issue);

    final out = new StringBuilder();
    final h = sheet.height * 1.0;

    pair(out, 0, "SECTION");
    pair(out, 2, "HEADER");
    pair(out, 9, "$ACADVER");
    pair(out, 1, "AC1009");
    pair(out, 9, "$INSUNITS");
    pair(out, 70, "4"); // Millimetres
    pair(out, 0, "ENDSEC");

    // Linetype & layer tables so hidden lines and centrelines render dashed in CAD viewers.
    pair(out, 0, "SECTION");
    pair(out, 2, "TABLES");

    pair(out, 0, "TABLE");
    pair(out, 2, "LTYPE");
    pair(out, 70, "3");
    ltype(out, "CONTINUOUS", "Solid line", 0, []);
    ltype(out, "DASHED", "Hidden dashed line", 2, [1.5, -1.0]);
    ltype(out, "CENTER", "Center chain line", 4, [4.0, -1.0, 0.8, -1.0]);
    pair(out, 0, "ENDTAB");

    pair(out, 0, "TABLE");
    pair(out, 2, "LAYER");
    pair(out, 70, "7");
    layerDef(out, LAYER_VISIBLE, 7, "CONTINUOUS");
    layerDef(out, LAYER_HIDDEN, 8, "DASHED");
    layerDef(out, LAYER_CENTER, 4, "CENTER");
    layerDef(out, LAYER_SECTION, 7, "CONTINUOUS");
    layerDef(out, LAYER_HATCH, 8, "CONTINUOUS");
    layerDef(out, LAYER_DIMENSION, 3, "CONTINUOUS");
    layerDef(out, LAYER_TEXT, 7, "CONTINUOUS");
    pair(out, 0, "ENDTAB");

    pair(out, 0, "ENDSEC");

    pair(out, 0, "SECTION");
    pair(out, 2, "ENTITIES");

    function emitLine(layer:String, x1:Float, y1:Float, x2:Float, y2:Float):Void {
      final dx = x2 - x1, dy = y2 - y1;
      if (dx * dx + dy * dy <= 1e-10) return;
      pair(out, 0, "LINE");
      pair(out, 8, layer);
      num(out, 10, x1);
      num(out, 20, h - y1);
      num(out, 30, 0.0);
      num(out, 11, x2);
      num(out, 21, h - y2);
      num(out, 31, 0.0);
    }

    function emitCircle(layer:String, cx:Float, cy:Float, r:Float):Void {
      if (!Math.isFinite(r) || r <= 1e-6) return;
      pair(out, 0, "CIRCLE");
      pair(out, 8, layer);
      num(out, 10, cx);
      num(out, 20, h - cy);
      num(out, 30, 0.0);
      num(out, 40, r);
    }

    function normAngleDeg(deg:Float):Float {
      var a = deg % 360.0;
      if (a < 0.0) a += 360.0;
      return a >= 360.0 ? 0.0 : a;
    }

    function emitArc(layer:String, cx:Float, cy:Float, r:Float, startDeg:Float, sweepDeg:Float):Void {
      if (!Math.isFinite(r) || r <= 1e-5 || !Math.isFinite(startDeg) || !Math.isFinite(sweepDeg)) return;
      final absSweep = Math.abs(sweepDeg);
      if (absSweep >= 359.999) {
        emitCircle(layer, cx, cy, r);
        return;
      }
      if (absSweep <= 1e-4) return;
      // Paper angles: 0° = +X, 90° = +Y down; DXF Y-up angle phi = -paperAngle, always sweeping CCW.
      final dxfStart = sweepDeg > 0.0 ? normAngleDeg(-(startDeg + sweepDeg)) : normAngleDeg(-startDeg);
      final dxfEnd = sweepDeg > 0.0 ? normAngleDeg(-startDeg) : normAngleDeg(-(startDeg + sweepDeg));
      pair(out, 0, "ARC");
      pair(out, 8, layer);
      num(out, 10, cx);
      num(out, 20, h - cy);
      num(out, 30, 0.0);
      num(out, 40, r);
      num(out, 50, dxfStart);
      num(out, 51, dxfEnd);
    }

    function emitText(layer:String, x:Float, y:Float, size:Float, raw:String, rotationDeg:Float):Void {
      final ascii = toR12Ascii(raw);
      if (ascii == "" || !Math.isFinite(size) || size <= 0.1) return;
      pair(out, 0, "TEXT");
      pair(out, 8, layer);
      num(out, 10, x);
      num(out, 20, h - y);
      num(out, 30, 0.0);
      num(out, 40, size);
      if (Math.abs(rotationDeg) > 1e-3) num(out, 50, rotationDeg);
      pair(out, 1, ascii);
    }

    function emitMarks(marks:Array<Mark>, styles:Map<Int, MarkStyle>, ox:Float, oy:Float):Void {
      for (index in 0...marks.length) {
        final style = styles.get(index);
        final layer = layerForStyle(style);
        switch marks[index] {
          case Line(x, y, u, v, _, _):
            emitLine(layer, ox + x, oy + y, ox + u, oy + v);
          case Circle(cx, cy, r, _, stroke):
            final fillColor = style?.fill;
            final hasFill = fillColor != null && fillColor != "";
            if (stroke > 0 || hasFill) emitCircle(layer, ox + cx, oy + cy, r);
          case Arc(cx, cy, r, startDeg, sweepDeg, _, stroke):
            if (stroke > 0) emitArc(layer, ox + cx, oy + cy, r, startDeg, sweepDeg);
          case Box(x, y, w, bh, _, stroke):
            if (stroke > 0 && w > 1e-5 && bh > 1e-5) {
              emitLine(layer, ox + x, oy + y, ox + x + w, oy + y);
              emitLine(layer, ox + x + w, oy + y, ox + x + w, oy + y + bh);
              emitLine(layer, ox + x + w, oy + y + bh, ox + x, oy + y + bh);
              emitLine(layer, ox + x, oy + y + bh, ox + x, oy + y);
            }
          case Polygon(points, _, _):
            if (points.length >= 2) {
              for (i in 0...points.length) {
                final a = points[i];
                final b = points[(i + 1) % points.length];
                emitLine(layer, ox + a.x, oy + a.y, ox + b.x, oy + b.y);
              }
            }
          case Label(x, y, text, size, _):
            emitText(LAYER_TEXT, ox + x, oy + y, size, text, 0.0);
          case VerticalLabel(x, y, text, size, _):
            emitText(LAYER_TEXT, ox + x, oy + y, size, text, 90.0);
        }
      }
    }

    emitMarks(sheet.marks, sheet.markStyles, 0.0, 0.0);
    for (view in sheet.views) emitMarks(view.marks, view.markStyles, view.x, view.y);

    pair(out, 0, "ENDSEC");
    pair(out, 0, "EOF");
    return Ok(out.toString());
  }

  /** Validate, render, and atomically write a `drawingkit.Sheet` to a `.dxf` file. */
  public static function write(sheet:Sheet, destination:String):Result<Void, String> {
    if (!destination.toLowerCase().endsWith(".dxf")) return Err("Choose a filename ending in .dxf");
    final text = render(sheet)?;
    return Files.writeAtomicText(destination, text).mapErr(e -> 'Cannot save DXF: ${e.describe()}');
  }

  /**
   * Transliterate Unicode engineering/GD&T symbols into standard DXF R12 printable ASCII
   * (using AutoCAD R12 `%%C`/`%%D`/`%%P` control codes where defined).
   */
  public static function toR12Ascii(text:String):String {
    final mapped = text.replace("∅", "%%C")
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

  static function layerForStyle(style:Null<MarkStyle>):String {
    if (style == null) return LAYER_VISIBLE;
    return switch style.styleName {
      case "hidden" | "thread-minor" | "detail-ring": LAYER_HIDDEN;
      case "centre" | "center" | "section-cut": LAYER_CENTER;
      case "section": LAYER_SECTION;
      case "section-hatch" | "hatch": LAYER_HATCH;
      case "dimension" | "dimension-arrow" | "dim-dot" | "note-dot" | "elevation-marker"
        | "callout-leader" | "detail-leader" | "balloon" | "gdt": LAYER_DIMENSION;
      case "callout-label" | "dimension-text" | "view-title" | "view-scale": LAYER_TEXT;
      case "door-swing" | "roof-penetration": LAYER_VISIBLE;
      default: LAYER_VISIBLE;
    };
  }

  static function ltype(out:StringBuilder, name:String, desc:String, count:Int, pattern:Array<Float>):Void {
    pair(out, 0, "LTYPE");
    pair(out, 2, name);
    pair(out, 70, "0");
    pair(out, 3, desc);
    pair(out, 72, "65");
    pair(out, 73, '$count');
    var total = 0.0;
    for (p in pattern) total += Math.abs(p);
    num(out, 40, total);
    for (p in pattern) num(out, 49, p);
  }

  static function layerDef(out:StringBuilder, name:String, color:Int, lineType:String):Void {
    pair(out, 0, "LAYER");
    pair(out, 2, name);
    pair(out, 70, "0");
    pair(out, 62, '$color');
    pair(out, 6, lineType);
  }

  static function pair(out:StringBuilder, code:Int, value:String):Void {
    out.append('$code\n$value\n');
  }

  static function num(out:StringBuilder, code:Int, value:Float):Void {
    final rounded = value.roundTo(3);
    final clean = Math.abs(rounded) < 1e-9 ? 0.0 : rounded;
    pair(out, code, '$clean');
  }
}
