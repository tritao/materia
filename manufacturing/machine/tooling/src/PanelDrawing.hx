package materia.machine.tooling;

import materia.casting.CastingProfileGeometry;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.spatial.Vec2;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelPlan;

/** Rendering stays in MachineKit; existing CadKit SVG/DXF writers consume Drawing2D. */
class PanelDrawing {
  public static function drawing(source:PanelPlan):Drawing2D {
    final p = PanelCodec.copy(source);
    final entities:Array<DrawingEntity> = [];
    final bounds = CastingProfileGeometry.bounds(PanelContours.outside(p));
    var row = 0;
    entities.push(Label(Text,
      Vec2(0, bounds.height + 5),
      2.5,
      p.id + " thickness=" + p.stock.measuredThickness + " mm label-side=" + p.labelSide));
    for (op in p.operations) {
      final layer = DrawingLayer.Process((op.kind:String).toUpperCase().split("-").join("_"));
      for (segment in PanelCad.curves(op)) entities.push(Curve(layer, segment));
      entities.push(Label(Text,
        Vec2(0, bounds.height + 10 + row++ * 5),
        2.5,
        op.id
        + " " + op.kind + " " + op.side + " depth=" + op.depth + " tool=" + op.toolDiameter + " setup=" + op.setupId));
    }
    entities.push(Label(Text, Vec2(p.labelX - 15, p.labelY - 1), Math.min(2.5, 30 / (0.6 * p.id.codePointCount())),
      p.id));
    entities.push(Label(Text,
      Vec2(0, -8),
      2.5,
      "Finished geometry / mm / no cutter compensation / review drawing"));
    return Drawing2D(entities);
  }
}
