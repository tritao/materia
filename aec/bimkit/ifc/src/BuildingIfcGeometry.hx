package bimkit.ifc;

import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcSolidMesh;
import bimkit.IfcWallPart;
import bimkit.IfcWallPart.IfcPartGeometry;
import bimkit.IfcWallPart.IfcWallPartKind;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;

/** Conversions from CAD frames and solids to the pure-data types of `bimkit`, and the origins that IFC hosts use. */
internal class BuildingIfcGeometry {
  public static inline function toPoint(v:Vector):IfcPoint3 return IfcPoint3(v.x, v.y, v.z);

  public static inline function toIfcPlane(p:Plane):IfcPlane
    return IfcPlane(toPoint(p.origin), toPoint(p.xDirection), toPoint(p.normal));

  public static inline function toCadPlane(p:IfcPlane):Plane
    return Plane(Vector(p.origin.x, p.origin.y, p.origin.z),
      Vector(p.xDirection.x, p.xDirection.y, p.xDirection.z),
      Vector(p.normal.x, p.normal.y, p.normal.z));

  /** World axes at `origin`. */
  public static function upright(origin:Vector):Plane return Plane(origin, Vector.X(), Vector.Z());

  /** Closed IFC mesh of a solid. `source` names it in errors. */
  public static function solidMesh(part:Part, source:String):IfcPartGeometry {
    final mesh = part.shape.tessellate(0.01, 0.1);
    return IfcSolidMesh.fromBuffers(mesh.vertices, mesh.vertexCount, mesh.indices, mesh.indexCount, source);
  }

  /** Must match the roof placement in `bimkit.IfcExportElements`, which parts are relative to. */
  public static function roofOrigin(roof:bimkit.core.Roof):Vector
    return Vector(roof.west,
      roof.panels != null || roof.spec.form == "hip" || roof.alongX() ? roof.south : roof.north, roof.low);

  public static function columnOrigin(c:bimkit.core.Column):Vector return Vector(c.left(), c.south(), c.bottom);

  public static function beamOrigin(b:bimkit.core.Beam):Vector return Vector(b.left, b.south, b.bottom);

  /** A drilled concrete body, `at` relative to its host. */
  public static function concretePart(guid:String, tag:String, label:String, role:String, at:Vector,
      stock:Part):IfcWallPart
    return IfcWallPart(guid, tag, label, role, Panel, "Concrete", toIfcPlane(upright(at)), solidMesh(stock, tag),
      volume: stock.volume());

  /** A steel anchor, bearing or dowel, `at` relative to its host. Its length is the grip of its kind. */
  public static function hardwarePart(guid:String, id:String, label:String, role:String, kind:IfcWallPartKind,
      at:Vector, stock:Part):IfcWallPart {
    final length:Null<Float> = switch kind {
      case Rivet(_, grip) | AnchorBolt(_, grip) | SuspensionRod(_, grip) | Dowel(_, grip): grip;
      case Member | Stud | Panel | Insulation: null;
    };
    return IfcWallPart(guid, id, label, role, kind, "Steel", toIfcPlane(upright(at)), solidMesh(stock, id), length:,
      volume: stock.volume());
  }
}
