package framingkit.geometry;

import bimkit.core.Slab;
import cadkit.modeling.Plane;
import framingkit.MemberPose;

/** Map shop coordinates to plan coordinates. Mesh instances rotate about their own centre. */
class HorizontalPlacement {
  public static function axes(p:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.horizontalAxes(MachinedProfile.fromPlane(p)));

  public static function place(panel:Slab, p:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.horizontalPlace(panel, MachinedProfile.fromPlane(p)));
}
