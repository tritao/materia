package cadkit.sheetmetal;

import cadkit.sheetmetal.FlatPattern;
import drawingkit.dxf.Drawing2D;
import drawingkit.dxf.DrawingEntity;
import drawingkit.dxf.DrawingLayer;
import drawingkit.dxf.Segment;
import spatialkit.Vec2;

/** Builds an exact 2D drawing from a developed sheet-metal flat pattern. */
class SheetDrawing {
  public static function of(flat:FlatPattern):Drawing2D {
    var entities:Array<DrawingEntity> = [];
    for (region in flat.regions()) {
      for (loop in region.loops()) {
        for (segment in loop) {
          entities.push(Curve(Outline, segment));
        }
      }
    }
    for (bend in flat.bends()) {
      var layer = bend.up() ? DrawingLayer.BendUp : DrawingLayer.BendDown;
      for (line in bend.lines()) entities.push(Curve(layer, line));
      var lines = bend.lines();
      if (lines.length > 0) {
        entities.push(Label(Text, lines[0].point(0.5), 2.5,
          "B" + bend.id + " " + (bend.up() ? "UP" : "DOWN") + " " + Math.abs(bend.angle) * 180 / Math.PI + " deg"));
      }
    }
    if (flat.material.grainAngle != null) {
      var bounds = flat.bounds();
      var length = Math.min(20, (bounds.maxX - bounds.minX) / 3);
      var x = bounds.minX + length / 2;
      var y = bounds.minY + length / 2;
      var tip = new Vec2(x + length, y);
      entities.push(Curve(Etch, Segment.line(new Vec2(x, y), tip)));
      entities.push(Curve(Etch, Segment.line(tip, new Vec2(tip.x - length / 4, tip.y + length / 8))));
      entities.push(Curve(Etch, Segment.line(tip, new Vec2(tip.x - length / 4, tip.y - length / 8))));
      entities.push(Label(Text, new Vec2(x, y + length / 4), 2.5, "GRAIN"));
    }
    return new Drawing2D(entities);
  }
}
