package bimkit;

import bimkit.IfcGeometry.IfcPlane;
import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcWallPart.IfcPartGeometry;
import bimkit.core.PolygonRoom;
import bimkit.core.PolygonRoom.Corner;
import std.text.StringBuilder;

/** Pure-data IFC4 placement, swept solid, and triangulated face set builders. */
internal class IfcExportGeometry {
  final ctx:IfcExportContext;

  public function new(ctx:IfcExportContext) {
    this.ctx = ctx;
  }

  public function solidOverrideRepresentation(sourceId:String):Null<String> {
    final meshes = ctx.solidMeshes.get(sourceId);
    if (meshes == null || meshes.length == 0) return null;
    return "#" + addPartGeometryTessellation(meshes);
  }

  public function addPartGeometryTessellation(geometries:Array<IfcPartGeometry>):Int {
    final items:Array<Int> = [];
    for (geom in geometries) {
      switch geom {
        case Tessellation(vertices, triangles):
          items.push(addTriangulatedFaceSet(vertices, triangles));
        default:
          throw BimError("IFC solid mesh override requires Tessellation geometry");
      }
    }
    if (items.length == 0) throw BimError("IFC tessellation requires at least one face set");
    return addTessellation(items);
  }

  public function addLocalPlacement(plane:IfcPlane):Int
    return ctx.step.add("IFCLOCALPLACEMENT", ["$", "#" + addAxisPlacement(plane)]);

  public function addLocalPlacementRelative(parent:Int, plane:IfcPlane):Int
    return ctx.step.add("IFCLOCALPLACEMENT", ["#" + parent, "#" + addAxisPlacement(plane)]);

  public function addAxisPlacement(plane:IfcPlane):Int {
    final point = ctx.step.add("IFCCARTESIANPOINT", [
      "(" + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.x)) + ","
        + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.y)) + ","
        + IfcStepWriter.real(IfcStepWriter.toMeters(plane.origin.z)) + ")"
    ]);
    final axis = addDirection(plane.normal);
    final reference = addDirection(plane.xDirection);
    return ctx.step.add("IFCAXIS2PLACEMENT3D", ["#" + point, "#" + axis, "#" + reference]);
  }

  public function addDirection(vector:IfcPoint3):Int
    return ctx.step.add("IFCDIRECTION", [
      "(" + IfcStepWriter.real(vector.x) + "," + IfcStepWriter.real(vector.y) + ","
        + IfcStepWriter.real(vector.z) + ")"
    ]);

  public function addBoxSolid(width:Float, depth:Float, height:Float, fromCorner:Bool, ?position:IfcPlane):Int {
    if (!Math.isFinite(width) || !Math.isFinite(depth) || !Math.isFinite(height)
      || width <= 0 || depth <= 0 || height <= 0) {
      throw BimError("IFC swept box dimensions must be finite and positive");
    }
    final point = fromCorner
      ? "(" + IfcStepWriter.real(width * IfcStepWriter.LengthScale / 2) + ","
      + IfcStepWriter.real(depth * IfcStepWriter.LengthScale / 2) + ")"
      : "(0.,0.)";
    final origin = ctx.step.add("IFCCARTESIANPOINT", [point]);
    final profilePlacement = ctx.step.add("IFCAXIS2PLACEMENT2D", ["#" + origin, "$"]);
    final profile = ctx.step.add("IFCRECTANGLEPROFILEDEF", [
      ".AREA.",
      "$",
      "#" + profilePlacement,
      IfcStepWriter.real(IfcStepWriter.toMeters(width)),
      IfcStepWriter.real(IfcStepWriter.toMeters(depth))
    ]);
    final posArg = position == null ? "$" : "#" + addAxisPlacement(position);
    final up = ctx.step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    return ctx.step.add("IFCEXTRUDEDAREASOLID", [
      "#" + profile,
      posArg,
      "#" + up,
      IfcStepWriter.real(IfcStepWriter.toMeters(height))
    ]);
  }

  public function addBoxRepresentation(width:Float, depth:Float, height:Float, fromCorner:Bool = false):Int
    return addSweptItems([addBoxSolid(width, depth, height, fromCorner)]);

  public function addProfileSolid(outline:Array<IfcPoint3>, length:Float, ?position:IfcPlane):Int {
    if (outline.length < 3 || length <= 0 || !Math.isFinite(length)) {
      throw BimError("Invalid IFC swept profile");
    }
    final points = [for (point in outline) ctx.step.add("IFCCARTESIANPOINT", [
      "(" + IfcStepWriter.real(point.x * IfcStepWriter.LengthScale) + ","
        + IfcStepWriter.real(point.y * IfcStepWriter.LengthScale) + ")"
    ])];
    points.push(points[0]);
    final curve = ctx.step.add("IFCPOLYLINE", [IfcStepWriter.idList(points)]);
    final profile = ctx.step.add("IFCARBITRARYCLOSEDPROFILEDEF", [".AREA.", "$", "#" + curve]);
    final posArg = position == null ? "$" : "#" + addAxisPlacement(position);
    final up = ctx.step.add("IFCDIRECTION", ["(0.,0.,1.)"]);
    return ctx.step.add("IFCEXTRUDEDAREASOLID", [
      "#" + profile,
      posArg,
      "#" + up,
      IfcStepWriter.real(IfcStepWriter.toMeters(length))
    ]);
  }

  public function addProfileRepresentation(outline:Array<IfcPoint3>, length:Float):Int
    return addSweptItems([addProfileSolid(outline, length)]);

  public function addSweptItems(solids:Array<Int>):Int {
    final representation = ctx.step.add("IFCSHAPEREPRESENTATION", [
      "#" + ctx.representationContext,
      IfcStepWriter.string("Body"),
      IfcStepWriter.string("SweptSolid"),
      IfcStepWriter.idList(solids)
    ]);
    return ctx.step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  public function addTessellatedRepresentation(vertices:Array<IfcPoint3>, triangles:Array<Int>):Int
    return addTessellation([addTriangulatedFaceSet(vertices, triangles)]);

  public function addTriangulatedFaceSet(vertices:Array<IfcPoint3>, triangles:Array<Int>):Int {
    final coordBuf = StringBuilder();
    coordBuf.append("(");
    for (i in 0...vertices.length) {
      if (i > 0) coordBuf.append(",");
      final v = vertices[i];
      coordBuf.append("(");
      coordBuf.append(IfcStepWriter.meshCoordinate(v.x));
      coordBuf.append(",");
      coordBuf.append(IfcStepWriter.meshCoordinate(v.y));
      coordBuf.append(",");
      coordBuf.append(IfcStepWriter.meshCoordinate(v.z));
      coordBuf.append(")");
    }
    coordBuf.append(")");
    final points = ctx.step.add("IFCCARTESIANPOINTLIST3D", [coordBuf.toString()]);

    final idxBuf = StringBuilder();
    idxBuf.append("(");
    final triCount = (triangles.length / 3).toInt();
    for (triangle in 0...triCount) {
      if (triangle > 0) idxBuf.append(",");
      final i = triangle * 3;
      idxBuf.append("(");
      idxBuf.append('${triangles[i] + 1}');
      idxBuf.append(",");
      idxBuf.append('${triangles[i + 1] + 1}');
      idxBuf.append(",");
      idxBuf.append('${triangles[i + 2] + 1}');
      idxBuf.append(")");
    }
    idxBuf.append(")");
    return ctx.step.add("IFCTRIANGULATEDFACESET", ["#" + points, "$", ".T.", idxBuf.toString(), "$"]);
  }

  public function addTessellation(items:Array<Int>):Int {
    final representation = ctx.step.add("IFCSHAPEREPRESENTATION", [
      "#" + ctx.representationContext,
      IfcStepWriter.string("Body"),
      IfcStepWriter.string("Tessellation"),
      IfcStepWriter.idList(items)
    ]);
    return ctx.step.add("IFCPRODUCTDEFINITIONSHAPE", ["$", "$", "(#" + representation + ")"]);
  }

  public static function ccwOutline(path:Array<Corner>):Array<IfcPoint3> {
    final pts = [for (p in path) IfcPoint3(p.x, p.y, 0.0)];
    if (PolygonRoom.area(path) < 0) pts.reverse();
    return pts;
  }
}
