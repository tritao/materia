package drawingkit;

import drawingkit.Sheet.Mark;
import std.text.StringBuilder;

class SheetSvg {
  static function xml(s:String):String return s.replace("&", "&amp;").replace("<", "&lt;").replace(">",
    "&gt;").replace('"', "&quot;");

  public static function render(sheet:Sheet):Result<String, String> {
    final issue = sheet.problem();
    if (issue != "") return Err(issue);
    final out = new StringBuilder();
    final w = sheet.width, h = sheet.height;
    out.append('<svg xmlns="http://www.w3.org/2000/svg" width="${w}mm" height="${h}mm" viewBox="0 0 $w $h" font-family="Liberation Sans, Helvetica, Arial" text-anchor="middle">\n');
    function draw(marks:Array<Mark>):Void {
      for (mark in marks) switch mark {
        case Polygon(points, ink, stroke):
          final path = [for (p in points) '${p.x},${p.y}'].join(" ");
          out.append('<polygon points="$path" fill="$ink" stroke="${Sheet.dark}" stroke-width="$stroke"/>\n');
        case Box(x, y, a, b, ink, stroke):
          out.append('<rect x="$x" y="$y" width="$a" height="$b" fill="$ink" stroke="${Sheet.dark}" stroke-width="$stroke"/>\n');
        case Line(x, y, u, v, ink, stroke):
          out.append('<line x1="$x" y1="$y" x2="$u" y2="$v" stroke="$ink" stroke-width="$stroke"/>\n');
        case VerticalLabel(x, y, text, size, ink):
          out.append('<text transform="translate($x $y) rotate(-90)" x="0" y="${size*0.34}" font-size="$size" fill="$ink">${xml(text)}</text>\n');
        case Label(x, y, text, size, ink):
          out.append('<text x="$x" y="${y+size*0.34}" font-size="$size" fill="$ink">${xml(text)}</text>\n');
      }
    }
    draw(sheet.marks);
    for (v in sheet.views) {
      out.append('<g id="view-${xml(v.id)}" transform="translate(${v.x} ${v.y})">\n');
      draw(v.marks);
      out.append('</g>\n');
    }
    out.append('</svg>\n');
    return Ok(out.toString());
  }
}
