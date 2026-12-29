import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcSolidMesh;
import materia.bim.IfcWallPart.IfcPartGeometry;
import std.bytes.Bytes;
import std.test.Expect;

/** A tetrahedron whose faces each own their three vertices, as a CAD tessellation gives them. */
function faceLocalTetrahedron():Array<IfcPoint3> {
  final p = [IfcPoint3(0, 0, 0), IfcPoint3(100, 0, 0), IfcPoint3(0, 100, 0), IfcPoint3(0, 0, 100)];
  return [for (i in [0, 2, 1, 0, 1, 3, 1, 2, 3, 2, 0, 3]) p[i]];
}

function buffers(points:Array<IfcPoint3>, indices:Array<Int>):IfcPartGeometry {
  final vertices = Bytes.alloc(points.length * 24);
  for (i in 0...points.length) {
    vertices.setDouble(i * 24, points[i].x);
    vertices.setDouble(i * 24 + 8, points[i].y);
    vertices.setDouble(i * 24 + 16, points[i].z);
  }
  final triangles = Bytes.alloc(indices.length * 4);
  for (i in 0...indices.length) triangles.setInt32(i * 4, indices[i]);
  return IfcSolidMesh.fromBuffers(vertices, points.length, triangles, indices.length, "tetrahedron");
}

function describe(geometry:IfcPartGeometry):String return switch geometry {
  case Tessellation(vertices, triangles):
    [for (v in vertices) '${v.x},${v.y},${v.z}'].join(";") + "|" + triangles.join(",");
  case Box(_, _, _) | Sweep(_, _): "";
};

function failure(run:() -> IfcPartGeometry):String {
  try _ = run() catch (error:Exception) return error.message;
  return "";
}

@:test function buffersAndPointsWeldAlike():Void {
  final points = faceLocalTetrahedron();
  final indices = [for (i in 0...12) i];
  final welded = IfcSolidMesh.fromPoints(points, indices, "tetrahedron");
  switch welded {
    case Tessellation(vertices, triangles):
      Expect.equal(vertices.length, 4);
      Expect.equal(triangles.join(","), "0,1,2,0,2,3,2,1,3,1,0,3");
    case Box(_, _, _) | Sweep(_, _): Expect.that(false);
  }
  Expect.equal(describe(buffers(points, indices)), describe(welded));
}

@:test function openAndNonmanifoldShellsAreRejected():Void {
  final points = faceLocalTetrahedron();
  final open = [for (i in 0...9) i];
  final repeated = [for (i in 0...15) i % 12];
  for (weld in [
    (indices:Array<Int>) -> IfcSolidMesh.fromPoints(points, indices, "tetrahedron"),
    (indices:Array<Int>) -> buffers(points, indices)
  ]) {
    Expect.that(failure(() -> weld(open)).contains("Open IFC tessellation for tetrahedron"));
    Expect.that(failure(() -> weld([])).contains("Open IFC tessellation for tetrahedron"));
    Expect.that(failure(() -> weld(repeated)).contains("Nonmanifold IFC tessellation for tetrahedron"));
  }
}
