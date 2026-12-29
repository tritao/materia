package materia.cam;

import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Segment;
import materia.sheet.SheetPolygon.SheetPoint;
import materia.sheet.SheetPolygon.SheetShape;
import materia.spatial.Vec2;

/** One nested sheet (mm): its size and the outlines placed on it. */
struct CamNestSheet {
  public final width:Float;
  public final height:Float;
  public final parts:Array<SheetShape>;
}

/** Writes nested sheets side by side as one DXF: `SHEET` edges, part `OUTLINE`s and their `CUTOUTS`. */
class CamNestDxf {
  static inline final SHEET_SPACING_MM:Float = 50.0;

  public static function write(sheets:Array<CamNestSheet>):String {
    final entities:Array<DrawingEntity> = [];
    var left = 0.0;
    for (sheet in sheets) {
      loop(entities, DrawingLayer.Process("SHEET"), [
        SheetPoint(x: 0, y: 0),
        SheetPoint(x: sheet.width, y: 0),
        SheetPoint(x: sheet.width, y: sheet.height),
        SheetPoint(x: 0, y: sheet.height)
      ], left);
      for (part in sheet.parts) {
        for (index in 0...part.length)
          loop(entities, index == 0 ? DrawingLayer.Outline : DrawingLayer.Process("CUTOUTS"), part[index], left);
      }
      left += sheet.width + SHEET_SPACING_MM;
    }
    return Dxf.write(Drawing2D(entities));
  }

  static function loop(entities:Array<DrawingEntity>, layer:DrawingLayer, points:Array<SheetPoint>, left:Float):Void {
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      entities.push(Curve(layer, Segment.line(Vec2(left + a.x, a.y), Vec2(left + b.x, b.y))));
    }
  }
}
