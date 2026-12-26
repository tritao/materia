package framingkit.geometry;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import framingkit.MemberPose;
import framingkit.PurlinRoof.RoofSteelPart;

class PurlinGeometry {
  /** Swept section in building coordinates. */
  public static function solid(part:RoofSteelPart):Part {
    final stock = Part.prism([for (p in part.section.outline) new Vector(p.y, p.z)], 0, part.length);
    defer stock.close();
    return stock.placed(MachinedProfile.toPlane(MemberPose.forPurlin(part)).location());
  }
}
