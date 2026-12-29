package materia.bim.ui;

import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.Rect;
import haxeon.ui.theme.ThemeTokens;
import materia.bim.core.Stair;

private typedef AxonPoint = {x:Float, y:Float, depth:Float}
private typedef AxonFace = {points:Array<AxonPoint>, depth:Float, color:Color}

/** Project the same prisms as CAD without evaluating an OCCT transaction per pointer event. */
class StairPreview {
  public static function paint(s:Stair, canvas:Canvas, t:ThemeTokens, bounds:Rect):Void {
    final faces:Array<AxonFace> = [];
    var left = Math.POSITIVE_INFINITY;
    var right = Math.NEGATIVE_INFINITY;
    var top = left;
    var bottom = right;
    function project(x:Float, y:Float, z:Float):AxonPoint {
      final u = 0.84 * x + 0.54 * y;
      final v = 0.27 * x - 0.42 * y - 0.866 * z;
      left = Math.min(left, u);
      right = Math.max(right, u);
      top = Math.min(top, v);
      bottom = Math.max(bottom, v);
      return {x: u, y: v, depth: 0.468 * x - 0.727 * y + 0.5 * z};
    }
    for (p in s.pieces) {
      final group = s.group(p);
      final glass = group == ":derived:glass";
      final metal = group == ":derived:rail" && s.spec.railing.railMaterial != "timber";
      final base = if (glass) Color.rgba(0.30, 0.70, 0.83, 0.34) else if (metal)
        (if (s.spec.railing.railMaterial == "steel") Color.rgba(0.19, 0.27, 0.36, 1) else Color.rgba(0.7, 0.76, 0.8, 1))
        else if (group == "") Color.rgba(0.84, 0.63, 0.41, 1) else Color.rgba(0.61, 0.38, 0.21, 1);
      function face(points:Array<AxonPoint>, shade:Float):Void {
        var depth = 0.0;
        for (pt in points) depth += pt.depth;
        faces.push({
          points: points,
          depth: depth / points.length,
          color: Color.rgba(base.red * shade, base.green * shade, base.blue * shade, glass ? 0.32 : 1)
        });
      }
      function ring(d:Float):Array<AxonPoint> return [for (v in p.path)
        if (p.horizontal) project(v.u, v.z, d) else if (p.vertical) project(d, v.u, v.z) else project(v.u, d, v.z)];
      final a = ring(p.low);
      final b = ring(p.high);
      face(a, 0.79);
      face(b, 0.96);
      for (j in 0...a.length) {
        final k = (j + 1) % a.length;
        face([a[j], a[k], b[k], b[j]], p.path[j].z == p.path[k].z ? 1.0 : 0.68);
      }
    }
    final scale = Math.min((bounds.width - 20) / (right - left), (bounds.height - 20) / (bottom - top));
    final cx = bounds.x + bounds.width / 2 - (left + right) * scale / 2;
    final cy = bounds.y + bounds.height / 2 - (top + bottom) * scale / 2;
    canvas.fillRoundedRect(bounds, 8, t.surfaceRaised);
    faces.sort((a, b) -> std.Comparison.compare(a.depth, b.depth));
    for (f in faces) {
      final path = PathBuilder();
      for (i in 0...f.points.length) {
        final pt = f.points[i];
        final x = cx + pt.x * scale;
        final y = cy + pt.y * scale;
        if (i == 0) path.moveTo(x, y);
        else path.lineTo(x, y);
      }
      final shape = path.close().build();
      canvas.fillTransient(shape, f.color);
      canvas.strokeTransient(shape, Color.rgba(0.14, 0.21, 0.28, 0.52), 0.45);
    }
  }
}
