package framingkit.geometry;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.PurlinRoof.RoofSteelPart;

class PurlinGeometry {
  /** Swept section in building coordinates. */
  public static function solid(part:RoofSteelPart):Part {
    final stock = Part.prism([for (p in part.section.outline) new Vector(p.y, p.z)], 0, part.length);
    defer stock.close();
    final o = part.origin, a = part.across, b = part.along;
    return stock.placed(new Plane(new Vector(o.x, o.y, o.z), new Vector(a.x, a.y, a.z),
      new Vector(b.x, b.y, b.z)).location());
  }
}
