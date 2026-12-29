package materia.cad.sheetmetal;

import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Segment;
import materia.spatial.Vec2;

/** Builds an exact 2D drawing from a developed sheet-metal flat pattern. */
class SheetDrawing {
  /**
   * Build an exact 2D `Drawing2D` from a developed `FlatPattern`.
   * When `separateCutoutsLayer` is `true`, inner cutout loops are placed on `CUTOUTS`
   * (`DrawingLayer.Process("CUTOUTS")`) while outer contours remain on `OUTLINE`.
   */
  public static function of(flat:FlatPattern, separateCutoutsLayer:Bool = false):Drawing2D {
    final entities:Array<DrawingEntity> = [];
    for (region in flat.regions()) {
      final loops = region.loops();
      for (loopIdx in 0...loops.length) {
        final layer = (separateCutoutsLayer && loopIdx > 0) ? DrawingLayer.Process("CUTOUTS") : DrawingLayer.Outline;
        for (segment in loops[loopIdx]) {
          entities.push(Curve(layer, segment));
        }
      }
    }
    for (bend in flat.bends()) {
      final layer = bend.up() ? DrawingLayer.BendUp : DrawingLayer.BendDown;
      for (line in bend.lines()) entities.push(Curve(layer, line));
      final lines = bend.lines();
      if (lines.length > 0) {
        entities.push(Label(Text, lines[0].point(0.5), 2.5,
          "B" + bend.id + " " + (bend.up() ? "UP" : "DOWN") + " " + Math.abs(bend.angle) * 180 / Math.PI + " deg"));
      }
    }
    if (flat.material.grainAngle != null) {
      final bounds = flat.bounds();
      final length = Math.min(20, (bounds.maxX - bounds.minX) / 3);
      final x = bounds.minX + length / 2;
      final y = bounds.minY + length / 2;
      final tip = Vec2(x + length, y);
      entities.push(Curve(Etch, Segment.line(Vec2(x, y), tip)));
      entities.push(Curve(Etch, Segment.line(tip, Vec2(tip.x - length / 4, tip.y + length / 8))));
      entities.push(Curve(Etch, Segment.line(tip, Vec2(tip.x - length / 4, tip.y - length / 8))));
      entities.push(Label(Text, Vec2(x, y + length / 4), 2.5, "GRAIN"));
    }
    return Drawing2D(entities);
  }
}
