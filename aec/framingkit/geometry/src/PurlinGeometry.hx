package framingkit.geometry;

import framingkit.MemberPose;
import framingkit.PurlinRoof.RoofSteelPart;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;

class PurlinGeometry {
  /** Swept section in building coordinates. */
  public static function solid(part:RoofSteelPart):Part {
    final stock = Part.prism([for (p in part.section.outline) Vector(p.y, p.z)], 0, part.length);
    defer stock.close();
    return stock.placed(MachinedProfile.toPlane(MemberPose.forPurlin(part)).location());
  }
}
