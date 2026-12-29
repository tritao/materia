package materia.drawing;

import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.dxf.DxfR12;
import std.bytes.Bytes;
import std.fs.Files;
import std.text.StringBuilder;

/**
 * Exports a validated `materia.drawing.Sheet` to standard AutoCAD R12 (`AC1009`) ASCII DXF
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
  static inline final LAYER_CALLOUTS = "CALLOUTS";
  static inline final LAYER_TEXT = "TEXT";
  static inline final LAYER_EXPLODE_TRAILS = "EXPLODE_TRAILS";

  /** Render a validated `materia.drawing.Sheet` to R12 ASCII DXF text. */
  public static function render(sheet:Sheet):Result<String, String> {
    final issue = sheet.problem();
    if (issue != "") return Err(issue);

    final out = StringBuilder();
    final h = sheet.height * 1.0;

    DxfR12.pair(out, 0, "SECTION");
    DxfR12.pair(out, 2, "HEADER");
    DxfR12.pair(out, 9, "$ACADVER");
    DxfR12.pair(out, 1, "AC1009");
    DxfR12.pair(out, 9, "$INSUNITS");
    DxfR12.pair(out, 70, "4"); // Millimetres
    DxfR12.pair(out, 0, "ENDSEC");

    // Linetype & layer tables so hidden lines and centrelines render dashed in CAD viewers.
    DxfR12.pair(out, 0, "SECTION");
    DxfR12.pair(out, 2, "TABLES");

    DxfR12.pair(out, 0, "TABLE");
    DxfR12.pair(out, 2, "LTYPE");
    DxfR12.pair(out, 70, "4");
    DxfR12.ltype(out, "CONTINUOUS", "Solid line", []);
    DxfR12.ltype(out, "DASHED", "Hidden dashed line", [1.5, -1.0]);
    DxfR12.ltype(out, "CENTER", "Center chain line", [4.0, -1.0, 0.8, -1.0]);
    DxfR12.ltype(out, "PHANTOM", "Explosion trail phantom line", [6.0, -1.5, 1.5, -1.5]);
    DxfR12.pair(out, 0, "ENDTAB");

    DxfR12.pair(out, 0, "TABLE");
    DxfR12.pair(out, 2, "LAYER");
    DxfR12.pair(out, 70, "9");
    DxfR12.layer(out, LAYER_VISIBLE, 7, "CONTINUOUS");
    DxfR12.layer(out, LAYER_HIDDEN, 8, "DASHED");
    DxfR12.layer(out, LAYER_CENTER, 4, "CENTER");
    DxfR12.layer(out, LAYER_SECTION, 7, "CONTINUOUS");
    DxfR12.layer(out, LAYER_HATCH, 8, "CONTINUOUS");
    DxfR12.layer(out, LAYER_DIMENSION, 3, "CONTINUOUS");
    DxfR12.layer(out, LAYER_CALLOUTS, 2, "CONTINUOUS");
    DxfR12.layer(out, LAYER_TEXT, 7, "CONTINUOUS");
    DxfR12.layer(out, LAYER_EXPLODE_TRAILS, 8, "PHANTOM");
    DxfR12.pair(out, 0, "ENDTAB");

    DxfR12.pair(out, 0, "ENDSEC");

    DxfR12.pair(out, 0, "SECTION");
    DxfR12.pair(out, 2, "ENTITIES");

    function emitLine(layer:String, x1:Float, y1:Float, x2:Float, y2:Float):Void {
      if (!Math.isFinite(x1) || !Math.isFinite(y1) || !Math.isFinite(x2) || !Math.isFinite(y2)) return;
      final rx1 = x1.roundTo(3);
      final ry1 = (h - y1).roundTo(3);
      final rx2 = x2.roundTo(3);
      final ry2 = (h - y2).roundTo(3);
      final dx = rx2 - rx1;
      final dy = ry2 - ry1;
      if (dx * dx + dy * dy <= 1e-10) return;
      DxfR12.pair(out, 0, "LINE");
      DxfR12.pair(out, 8, layer);
      DxfR12.rounded(out, 10, rx1);
      DxfR12.rounded(out, 20, ry1);
      DxfR12.rounded(out, 30, 0.0);
      DxfR12.rounded(out, 11, rx2);
      DxfR12.rounded(out, 21, ry2);
      DxfR12.rounded(out, 31, 0.0);
    }

    function emitCircle(layer:String, cx:Float, cy:Float, r:Float):Void {
      if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r)) return;
      final rr = r.roundTo(3);
      if (rr <= 0.0) return;
      DxfR12.pair(out, 0, "CIRCLE");
      DxfR12.pair(out, 8, layer);
      DxfR12.rounded(out, 10, cx);
      DxfR12.rounded(out, 20, h - cy);
      DxfR12.rounded(out, 30, 0.0);
      DxfR12.rounded(out, 40, rr);
    }

    function emitArc(layer:String, cx:Float, cy:Float, r:Float, startDeg:Float, sweepDeg:Float):Void {
      if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r)
        || !Math.isFinite(startDeg) || !Math.isFinite(sweepDeg)) {
        return;
      }
      final rr = r.roundTo(3);
      if (rr <= 0.0) return;
      final absSweep = Math.abs(sweepDeg);
      if (absSweep >= 359.999) {
        emitCircle(layer, cx, cy, rr);
        return;
      }
      if (absSweep <= 1e-4) return;
      // Paper angles: 0° = +X, 90° = +Y down; DXF Y-up angle phi = -paperAngle, always sweeping CCW.
      final rawStart = sweepDeg > 0.0
        ? DxfR12.normalizeDegrees(-(startDeg + sweepDeg)) : DxfR12.normalizeDegrees(-startDeg);
      final rawEnd = sweepDeg > 0.0
        ? DxfR12.normalizeDegrees(-startDeg) : DxfR12.normalizeDegrees(-(startDeg + sweepDeg));
      final dxfStart = DxfR12.normalizeDegrees(rawStart.roundTo(3));
      final dxfEnd = DxfR12.normalizeDegrees(rawEnd.roundTo(3));
      if (Math.abs(dxfStart - dxfEnd) < 1e-6) return;
      DxfR12.pair(out, 0, "ARC");
      DxfR12.pair(out, 8, layer);
      DxfR12.rounded(out, 10, cx);
      DxfR12.rounded(out, 20, h - cy);
      DxfR12.rounded(out, 30, 0.0);
      DxfR12.rounded(out, 40, rr);
      DxfR12.rounded(out, 50, dxfStart);
      DxfR12.rounded(out, 51, dxfEnd);
    }

    function emitText(layer:String, x:Float, y:Float, size:Float, raw:String, rotationDeg:Float,
        endAnchored:Bool = false):Void {
      final ascii = toR12Ascii(raw);
      if (ascii == "" || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(size) || size <= 0.1) return;
      DxfR12.pair(out, 0, "TEXT");
      DxfR12.pair(out, 8, layer);
      // Right-justified text is placed by its second alignment point; the first estimates where it starts.
      DxfR12.rounded(out, 10, endAnchored ? x - ascii.codePointCount() * size * 0.65 : x);
      DxfR12.rounded(out, 20, h - y);
      DxfR12.rounded(out, 30, 0.0);
      DxfR12.rounded(out, 40, size);
      if (Math.abs(rotationDeg) > 1e-3) DxfR12.rounded(out, 50, rotationDeg);
      DxfR12.pair(out, 1, ascii);
      if (endAnchored) {
        DxfR12.pair(out, 72, "2");
        DxfR12.rounded(out, 11, x);
        DxfR12.rounded(out, 21, h - y);
        DxfR12.rounded(out, 31, 0.0);
      }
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
            emitText(LAYER_TEXT, ox + x, oy + y, size, text, 0.0, style?.textAnchor == "end");
          case VerticalLabel(x, y, text, size, _):
            emitText(LAYER_TEXT, ox + x, oy + y, size, text, 90.0);
        }
      }
    }

    emitMarks(sheet.marks, sheet.markStyles, 0.0, 0.0);
    for (view in sheet.views) emitMarks(view.marks, view.markStyles, view.x, view.y);

    DxfR12.pair(out, 0, "ENDSEC");
    DxfR12.pair(out, 0, "EOF");
    return Ok(out.toString());
  }

  /** Validate, render, and atomically write a `materia.drawing.Sheet` to a `.dxf` file. */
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
      .replace("⌴", "CBORE")
      .replace("⌵", "CSK")
      .replace("↧", "DP ")
      .replace("⊥", "PERP")
      .replace("∥", "PAR")
      .replace("◎", "CONC")
      .replace("⌭", "CYL")
      .replace("○", "CIRC")
      .replace("⏥", "FLAT")
      .replace("↗", "RUNOUT")
      .replace("⌰", "TRUNOUT")
      .replace("Ⓜ", "(M)")
      .replace("Ⓛ", "(L)")
      .replace("Ⓢ", "(S)")
      .replace("√", "Ra ")
      .replace("▼", "")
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
      case "centre" | "center" | "centreline" | "centerline" | "centermark" | "pitch-circle"
        | "section-cut": LAYER_CENTER;
      case "explode-trail": LAYER_EXPLODE_TRAILS;
      case "section": LAYER_SECTION;
      case "section-hatch" | "hatch": LAYER_HATCH;
      case "dimension" | "dimension-arrow" | "pitch-dimension" | "dim-dot" | "note-dot" | "elevation-marker"
        | "detail-leader": LAYER_DIMENSION;
      case "callout-leader" | "callout-arrow" | "balloon" | "gdt" | "surface-finish" | "datum": LAYER_CALLOUTS;
      case "callout-label" | "dimension-text" | "view-title" | "view-scale": LAYER_TEXT;
      case "door-swing" | "roof-penetration": LAYER_VISIBLE;
      default: style.dashArray != null && style.dashArray != "" ? LAYER_HIDDEN : LAYER_VISIBLE;
    };
  }
}
