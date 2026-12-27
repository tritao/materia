package drawingkit;

import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import std.fs.Files;
import std.text.StringBuilder;

class SheetSvg {
  static function xml(s:String):String return s.replace("&", "&amp;").replace("<", "&lt;").replace(">",
    "&gt;").replace('"', "&quot;");

  static function appendMeta(out:StringBuilder, style:MarkStyle):Void {
    final styleName = style.styleName;
    if (styleName != null) out.append(' data-style="${xml(styleName)}"');
    final faceName = style.faceName;
    if (faceName != null) out.append(' data-face-name="${xml(faceName)}"');
  }

  static function lineAttrs(style:Null<MarkStyle>):String {
    if (style == null) return "";
    final out = new StringBuilder();
    final lineCap = style.lineCap;
    if (lineCap != null) out.append(' stroke-linecap="${xml(lineCap)}"');
    final dashArray = style.dashArray;
    if (dashArray != null) out.append(' stroke-dasharray="${xml(dashArray)}"');
    appendMeta(out, style);
    return out.toString();
  }

  static function shapeAttrs(style:Null<MarkStyle>):String {
    if (style == null) return "";
    final out = new StringBuilder();
    final dashArray = style.dashArray;
    if (dashArray != null) out.append(' stroke-dasharray="${xml(dashArray)}"');
    appendMeta(out, style);
    return out.toString();
  }

  static function textAttrs(style:Null<MarkStyle>):String {
    if (style == null) return "";
    final out = new StringBuilder();
    final anchor = style.textAnchor;
    if (anchor != null) out.append(' text-anchor="${xml(anchor)}"');
    appendMeta(out, style);
    return out.toString();
  }

  public static function render(sheet:Sheet):Result<String, String> {
    final issue = sheet.problem();
    if (issue != "") return Err(issue);
    final out = new StringBuilder();
    final w = sheet.width, h = sheet.height;
    out.append('<svg xmlns="http://www.w3.org/2000/svg" width="${w}mm" height="${h}mm" viewBox="0 0 $w $h" font-family="Liberation Sans, Helvetica, Arial" text-anchor="middle">\n');
    function draw(marks:Array<Mark>, styles:Map<Int, MarkStyle>):Void {
      for (index in 0...marks.length) {
        final style = styles.get(index);
        switch marks[index] {
          case Polygon(points, ink, stroke):
            final path = [for (p in points) '${p.x},${p.y}'].join(" ");
            out.append('<polygon points="$path" fill="$ink" stroke="${Sheet.dark}" stroke-width="$stroke"${shapeAttrs(style)}/>\n');
          case Box(x, y, a, b, ink, stroke):
            out.append('<rect x="$x" y="$y" width="$a" height="$b" fill="$ink" stroke="${Sheet.dark}" stroke-width="$stroke"${shapeAttrs(style)}/>\n');
          case Line(x, y, u, v, ink, stroke):
            out.append('<line x1="$x" y1="$y" x2="$u" y2="$v" stroke="$ink" stroke-width="$stroke"${lineAttrs(style)}/>\n');
          case Circle(cx, cy, r, ink, stroke):
            final fillColor = style?.fill;
            final hasFill = fillColor != null && fillColor != "";
            if (Math.isFinite(r) && r > 1e-6 && (stroke > 0 || hasFill)) {
              final fillAttr = hasFill && fillColor != null ? xml(fillColor) : "none";
              final strokeAttr = stroke > 0 ? ink : "none";
              out.append('<circle cx="$cx" cy="$cy" r="$r" fill="$fillAttr" stroke="$strokeAttr" stroke-width="$stroke"${lineAttrs(style)}/>\n');
            }
          case Arc(cx, cy, r, startDeg, sweepDeg, ink, stroke):
            if (Math.isFinite(r) && r > 1e-6 && Math.isFinite(startDeg) && Math.isFinite(sweepDeg) && stroke > 0) {
              final absSweep = Math.abs(sweepDeg);
              if (absSweep >= 359.999) {
                out.append('<circle cx="$cx" cy="$cy" r="$r" fill="none" stroke="$ink" stroke-width="$stroke"${lineAttrs(style)}/>\n');
              } else if (absSweep > 1e-5) {
                final a0 = startDeg * Math.PI / 180.0;
                final a1 = (startDeg + sweepDeg) * Math.PI / 180.0;
                final x1 = cx + Math.cos(a0) * r;
                final y1 = cy + Math.sin(a0) * r;
                final x2 = cx + Math.cos(a1) * r;
                final y2 = cy + Math.sin(a1) * r;
                final largeArc = absSweep > 180.0 ? 1 : 0;
                final sweepFlag = sweepDeg > 0.0 ? 1 : 0;
                out.append('<path d="M $x1 $y1 A $r $r 0 $largeArc $sweepFlag $x2 $y2" fill="none" stroke="$ink" stroke-width="$stroke"${lineAttrs(style)}/>\n');
              }
            }
          case VerticalLabel(x, y, text, size, ink):
            out.append('<text transform="translate($x $y) rotate(-90)" x="0" y="${size*0.34}" font-size="$size" fill="$ink"${textAttrs(style)}>${xml(text)}</text>\n');
          case Label(x, y, text, size, ink):
            out.append('<text x="$x" y="${y+size*0.34}" font-size="$size" fill="$ink"${textAttrs(style)}>${xml(text)}</text>\n');
        }
      }
    }
    draw(sheet.marks, sheet.markStyles);
    for (v in sheet.views) {
      out.append('<g id="view-${xml(v.id)}" transform="translate(${v.x} ${v.y})">\n');
      draw(v.marks, v.markStyles);
      out.append('</g>\n');
    }
    out.append('</svg>\n');
    return Ok(out.toString());
  }

  /** Validate, render, and atomically write a `drawingkit.Sheet` to an `.svg` file. */
  public static function write(sheet:Sheet, destination:String):Result<Void, String> {
    if (!destination.toLowerCase().endsWith(".svg")) return Err("Choose a filename ending in .svg");
    final text = try render(sheet);
    return Files.writeAtomicText(destination, text).mapErr(e -> 'Cannot save SVG: ${e.describe()}');
  }
}
