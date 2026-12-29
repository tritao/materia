package materia.framing.geometry;

import materia.bim.core.Slab;
import materia.cad.modeling.Plane;
import materia.framing.MemberPose;

/** Map shop coordinates to plan coordinates. Mesh instances rotate about their own centre. */
class HorizontalPlacement {
  public static function axes(p:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.horizontalAxes(MachinedProfile.fromPlane(p)));

  public static function place(panel:Slab, p:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.horizontalPlace(panel, MachinedProfile.fromPlane(p)));
}
