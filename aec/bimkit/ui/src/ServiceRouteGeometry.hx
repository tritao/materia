package bimkit.ui;

import NativeKitScene;
import archkit.BuildingSceneMesh;
import archkit.BuildingSceneMesh.CenteredTriangleMesh;
import archkit.BuildingSceneStyle;
import archkit.ServiceLayout.ServicePoint;
import archkit.ServiceLayout.ServiceRoutes;
import archkit.ServiceLayout.ServiceSegment;
import cadkit.scene.CadSceneGeometry;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import std.bytes.Bytes;

/** Desktop SceneKit adapter for shared pure-data `BuildingSceneMesh` service routes and triangle meshes. */
class ServiceRouteGeometry {
  public static function segmentId(segment:ServiceSegment):String {
    return BuildingSceneMesh.serviceSegmentId(segment);
  }

  public static function pointId(point:ServicePoint):String {
    return BuildingSceneMesh.servicePointId(point);
  }

  /** Convert a shared pure-data `CenteredTriangleMesh` (in mm) into SceneKit `GeometryData` (in metres). */
  public static function toGeometryData(source:CenteredTriangleMesh):GeometryData {
    final count = (source.positions.length / 3).toInt();
    final posBytes = Bytes.alloc(source.positions.length * 4);
    for (i in 0...source.positions.length) posBytes.setFloat(i * 4, source.positions[i] / 1000.0);
    final normBytes = Bytes.alloc(source.normals.length * 4);
    for (i in 0...source.normals.length) normBytes.setFloat(i * 4, source.normals[i]);
    final idxBytes = Bytes.alloc(source.indices.length * 4);
    for (i in 0...source.indices.length) idxBytes.setInt32(i * 4, source.indices[i]);
    final hx = source.size[0] / 2000.0;
    final hy = source.size[1] / 2000.0;
    final hz = source.size[2] / 2000.0;
    final mesh = GeometryData();
    mesh.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, posBytes, count, 12);
    mesh.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normBytes, count, 12);
    mesh.setIndexBuffer(idxBytes, source.indices.length);
    mesh.setBounds(-hx, -hy, -hz, hx, hy, hz);
    return mesh;
  }

  /** `mesh` keeps a mesh under a key, and builds it only when no earlier one is there. */
  public static function add(routes:ServiceRoutes, records:Array<SceneObjectData>,
      mesh:(key:String, build:() -> GeometryData) -> Void):Void {
    for (tube in BuildingSceneMesh.serviceTubes(routes)) {
      mesh(tube.meshKey, () -> toGeometryData(BuildingSceneMesh.tube(tube.dx, tube.dy, tube.dz, tube.radius)));
      records.push(CadSceneGeometry.staticRecordMm(tube.id, tube.label, "cad-preview",
        tube.cx, tube.cy, tube.cz, tube.size[0], tube.size[1], tube.size[2],
        BuildingSceneStyle.red(tube.color), BuildingSceneStyle.green(tube.color), BuildingSceneStyle.blue(tube.color),
        tube.meshKey));
    }
    for (pt in BuildingSceneMesh.servicePoints(routes)) {
      final meshKey = pt.meshKey;
      if (pt.isBox || meshKey == null) {
        records.push(CadSceneGeometry.staticRecordMm(pt.id, pt.label, "rectangle",
          pt.x, pt.y, pt.z, pt.diameter, pt.diameter, pt.diameter,
          BuildingSceneStyle.red(pt.color), BuildingSceneStyle.green(pt.color), BuildingSceneStyle.blue(pt.color)));
      } else {
        mesh(meshKey, () -> toGeometryData(BuildingSceneMesh.sphere(pt.diameter * 0.5)));
        records.push(CadSceneGeometry.staticRecordMm(pt.id, pt.label, "cad-preview",
          pt.x, pt.y, pt.z, pt.diameter, pt.diameter, pt.diameter,
          BuildingSceneStyle.red(pt.color), BuildingSceneStyle.green(pt.color), BuildingSceneStyle.blue(pt.color),
          meshKey));
      }
    }
  }
}
