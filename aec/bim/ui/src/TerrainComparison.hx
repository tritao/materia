package materia.bim.ui;

import haxeon.ui.Canvas;
import haxeon.ui.Color;
import haxeon.ui.Path.PathBuilder;
import materia.project.drawing.DrawingCamera.DrawingFrame;
import materia.terrain.Earthworks;

class TerrainComparison {
  public static function existing():Color return Color.rgba(0.28, 0.52, 0.21, 1);
  public static function proposed():Color return Color.rgba(0.75, 0.35, 0.12, 1);
  /** Dark enough for the legend's swatch to stand out from the light theme's toolbar, by 3 to 1 at least. */
  public static function cut(alpha:Float):Color return Color.rgba(0.87, 0.30, 0.12, alpha);
  public static function fill(alpha:Float):Color return Color.rgba(0.09, 0.48, 0.88, alpha);

  public static function draw(canvas:Canvas, frame:DrawingFrame, work:Earthworks, ?alongX:Bool, offset:Float = 0):Void {
    for (remove in [true, false]) {
      final path = PathBuilder();
      var count = 0;
      final opacity = alongX == null ? 0.32 : 0.48;
      final ink = remove ? cut(opacity) : fill(opacity);
      for (zone in (remove ? work.cutZones : work.fillZones)) {
        final outline = alongX == null ? zone.poly : zone.section(alongX, offset);
        if (outline.length < 3) continue;
        for (i in 0...outline.length) {
          final p = outline[i];
          final x = frame.x(alongX == false ? p.y : p.x);
          final y = frame.y(alongX == null ? p.y : p.z);
          if (i == 0) path.moveTo(x, y);
          else path.lineTo(x, y);
        }
        path.close();
        // Keep individual tessellations bounded on dense survey meshes.
        if (++count == 128) {
          canvas.fillTransient(path.build(), ink);
          path.clear();
          count = 0;
        }
      }
      if (count > 0) canvas.fillTransient(path.build(), ink);
    }
  }
}
