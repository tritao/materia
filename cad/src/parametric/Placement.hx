package materia.cad.parametric;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;

/** Immutable rigid transform used by document elements. */
class Placement {
  public final location:Location;

  public function new(?plane:Plane) {
    location = Location(plane ?? Plane.XY());
  }

  public static function identity():Placement return Placement();
  public function compose(child:Placement):Placement return Placement(location.compose(child.location).plane);
  public function inverse():Placement return Placement(location.inverse().plane);
  public function isIdentity():Bool {
    final p = location.plane;
    return p.origin.x == 0 && p.origin.y == 0 && p.origin.z == 0 && p.xDirection.x == 1
      && p.xDirection.y == 0 && p.xDirection.z == 0 && p.normal.x == 0 && p.normal.y == 0 && p.normal.z == 1;
  }
}
