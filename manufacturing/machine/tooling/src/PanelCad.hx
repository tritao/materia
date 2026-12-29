package materia.machine.tooling;

import materia.cad.modeling.Part;
import materia.casting.CastingProfile.CastingSegment;
import materia.drawing.dxf.Segment;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelPlan.PanelOperation;

/** Exact neutral-to-CadKit conversion shared by solid realization and drawings. */
class PanelCad {
  public static function segment(s:CastingSegment):Segment return materia.machine.structural.CastingProfileCad
    .segment(s);

  public static function curves(op:PanelOperation):Array<Segment> return [for (s in PanelContours.operation(op))
    segment(s)];

  public static function prism(op:PanelOperation, z0:Float,
      z1:Float):Part return contourPrism(PanelContours.operation(op),
    z0,
    z1);

  /** What `prism` builds, recorded in `b`. */
  public static function recordPrism(b:materia.cad.parametric.recording.DocumentBuilder, op:PanelOperation, z0:Float,
      z1:Float):materia.cad.parametric.Feature
    return materia.machine.structural.CastingProfileCad.recordPrism(b, PanelContours.operation(op), z0, z1);

  public static function contourPrism(contour:Array<CastingSegment>,
      z0:Float, z1:Float):Part return materia.machine.structural.CastingProfileCad.prism(contour,
    z0,
    z1);
}
