package materia.bim.ui;

import NativeKitScene;
import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneMesh.CenteredTriangleMesh;
import materia.arch.BuildingSceneStyle;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.arch.ServiceLayout.ServiceSegment;
import materia.cad.scene.CadSceneGeometry;
import nativekit.scene.GeometryData;
import materia.project.scene.SceneObjectData;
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
      records.push(CadSceneGeometry.staticRecordMm({
        id: tube.id,
        label: tube.label,
        type: "cad-preview",
        xMm: tube.cx,
        yMm: tube.cy,
        zMm: tube.cz,
        widthMm: tube.size[0],
        heightMm: tube.size[1],
        depthMm: tube.size[2],
        red: BuildingSceneStyle.red(tube.color),
        green: BuildingSceneStyle.green(tube.color),
        blue: BuildingSceneStyle.blue(tube.color),
        meshSnapshot: tube.meshKey
      }));
    }
    for (pt in BuildingSceneMesh.servicePoints(routes)) {
      final meshKey = pt.meshKey;
      if (pt.isBox || meshKey == null) {
        records.push(CadSceneGeometry.staticRecordMm({
          id: pt.id,
          label: pt.label,
          type: "rectangle",
          xMm: pt.x,
          yMm: pt.y,
          zMm: pt.z,
          widthMm: pt.diameter,
          heightMm: pt.diameter,
          depthMm: pt.diameter,
          red: BuildingSceneStyle.red(pt.color),
          green: BuildingSceneStyle.green(pt.color),
          blue: BuildingSceneStyle.blue(pt.color)
        }));
      } else {
        mesh(meshKey, () -> toGeometryData(BuildingSceneMesh.sphere(pt.diameter * 0.5)));
        records.push(CadSceneGeometry.staticRecordMm({
          id: pt.id,
          label: pt.label,
          type: "cad-preview",
          xMm: pt.x,
          yMm: pt.y,
          zMm: pt.z,
          widthMm: pt.diameter,
          heightMm: pt.diameter,
          depthMm: pt.diameter,
          red: BuildingSceneStyle.red(pt.color),
          green: BuildingSceneStyle.green(pt.color),
          blue: BuildingSceneStyle.blue(pt.color),
          meshSnapshot: meshKey
        }));
      }
    }
  }
}
