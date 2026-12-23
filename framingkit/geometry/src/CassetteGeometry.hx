package framingkit.geometry;

import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ConnectionPattern;
import framingkit.ConnectionPattern.Rivet;
import framingkit.RoofCassette;
import framingkit.RoofCassette.InsulationPanel;

/** Rotation shared by centred editor meshes and the roof-relative IFC placements. */
class CassetteGeometry {
  public static function rivet(r:Rivet):Part {
    final spec = r.spec();
    final h = spec.headHeight, radius = spec.headRadius;
    final shank = Part.cylinderSpan(spec.diameter / 2, -r.back, r.front);
    defer shank.close();
    final head = !r.recessed ? Part.cylinderSpan(radius, r.front, r.front + h) : Part.cylinderSpan(radius, r.front / 2,
      r.front);
    defer head.close();
    final tail = Part.cylinderSpan(radius, -r.back - h, -r.back);
    defer tail.close();
    if (r.junctionShim > 0) {
      final shim = Part.cylinderSpan(radius, r.jointOffset < 0 ? -r.junctionShim : 0,
        r.jointOffset < 0 ? 0 : r.junctionShim);
      defer shim.close();
      return Part.fuseAll([shank, head, tail, shim]);
    }
    if (r.spacer == 0) return Part.fuseAll([shank, head, tail]);
    final collar = Part.cylinderSpan(radius, -r.spacer, 0);
    defer collar.close();
    return Part.fuseAll([shank, head, tail, collar]);
  }

  public static function rivetAxes(r:Rivet):Plane
    return new Plane(new Vector(0, 0, 0), r.dx == 0 ? Vector.X() : Vector.Y(), new Vector(r.dx, r.dy, r.dz));

  public static function rotate(unit:RoofCassette,
      v:Vector):Vector return new Vector(v.x * unit.x.x + v.y * unit.y.x + v.z * unit.normal.x,
    v.x * unit.x.y + v.y * unit.y.y + v.z * unit.normal.y,
    v.y * unit.y.z + v.z * unit.normal.z);

  public static function orient(unit:RoofCassette, plane:Plane):Plane
    return new Plane(rotate(unit, plane.origin), rotate(unit, plane.xDirection), rotate(unit, plane.normal));

  public static function size(unit:RoofCassette, length:Float, width:Float,
      height:Float):Vector return new Vector(Math.abs(unit.x.x) * length + Math.abs(unit.y.x) * width
    + Math.abs(unit.normal.x) * height,
    Math.abs(unit.x.y) * length + Math.abs(unit.y.y) * width + Math.abs(unit.normal.y) * height,
    unit.y.z * width + unit.normal.z * height);

  /** Centred tapered prism with the extrusion along the eave. */
  public static function insulation(panel:InsulationPanel):Part {
    final y = panel.width / 2, z = panel.high / 2;
    final stock = Part.prism([new Vector(-y, -z), new Vector(y, -z),
      new Vector(y, z), new Vector(-y, panel.low - z)], -panel.length / 2, panel.length / 2);
    defer stock.close();
    return stock.placed(Plane.YZ().location());
  }
}
