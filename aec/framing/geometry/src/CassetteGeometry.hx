package materia.framing.geometry;

import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ConnectionPattern;
import materia.framing.ConnectionPattern.Rivet;
import materia.framing.MemberPose;
import materia.framing.RoofCassette;
import materia.framing.RoofCassette.InsulationPanel;

/** Rotation shared by centred editor meshes and the roof-relative IFC placements. */
class CassetteGeometry {
  public static function rivet(r:Rivet):Part {
    final spec = r.spec();
    final h = spec.headHeight;
    final radius = spec.headRadius;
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
    return MachinedProfile.toPlane(MemberPose.forRivet(r));

  public static function rotate(unit:RoofCassette, v:Vector):Vector
    return MachinedProfile.toVector(MemberPose.cassetteRotate(unit, MachinedProfile.fromVector(v)));

  public static function orient(unit:RoofCassette, plane:Plane):Plane
    return MachinedProfile.toPlane(MemberPose.cassetteOrient(unit, MachinedProfile.fromPlane(plane)));

  public static function size(unit:RoofCassette, length:Float, width:Float, height:Float):Vector
    return MachinedProfile.toVector(MemberPose.cassetteSize(unit, length, width, height));

  /** Centred tapered prism with the extrusion along the eave. */
  public static function insulation(panel:InsulationPanel):Part {
    final y = panel.width / 2;
    final z = panel.high / 2;
    final stock = Part.prism([Vector(-y, -z), Vector(y, -z),
      Vector(y, z), Vector(-y, panel.low - z)], -panel.length / 2, panel.length / 2);
    defer stock.close();
    return stock.placed(Plane.YZ().location());
  }
}
