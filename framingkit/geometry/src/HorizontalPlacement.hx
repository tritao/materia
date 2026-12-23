package framingkit.geometry;

import bimkit.core.Slab;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;

/** Map shop coordinates to plan coordinates. Mesh instances rotate about their own centre. */
class HorizontalPlacement {
  static function rotate(v:Vector):Vector return new Vector(v.y, -v.x, v.z);

  public static function axes(p:Plane):Plane
    return new Plane(rotate(p.origin), rotate(p.xDirection), rotate(p.normal));

  public static function place(panel:Slab, p:Plane):Plane {
    if (!panel.turned) return p;
    final r = axes(p);
    return new Plane(r.origin.add(new Vector(0, panel.part.depth, 0)), r.xDirection, r.normal);
  }
}
