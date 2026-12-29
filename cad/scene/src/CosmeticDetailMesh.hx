package materia.cad.scene;

import NativeKitScene;

import materia.cad.scene.CadGeometryData.CadDetailGeometry;
import materia.project.SurfaceDetailRenderData.SurfaceDetailKinds;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/**
 * A detailed face's overlay geometry: the base mesh's own triangles for that face, with texture coordinates made from the
 * face's axis frame, u round the axis (times the tooth count for a knurl) and v along it. Vertices are not shared, so a
 * triangle that crosses the seam gets its own unwrapped u.
 */
class CosmeticDetailMesh {
  public static function build(base:GeometryData, detail:CadDetailGeometry):GeometryData {
    final face = base.subelementGeometry(detail.source.faceIndex);
    if (face == null) throw 'Detail ${detail.source.faceName} has no base face triangles';
    final positions = face.stream(NksceneVertexSemantic.Position);
    final normals = face.stream(NksceneVertexSemantic.Normal);
    if (positions == null || normals == null || positions.format != NksceneVertexFormat.Float32x3
      || normals.format != NksceneVertexFormat.Float32x3) {
      throw 'Detail ${detail.source.faceName} needs Float32 position and normal streams';
    }
    final positionStride = positions.stride == 0 ? 12 : positions.stride;
    final normalStride = normals.stride == 0 ? 12 : normals.stride;
    final triangles = face.triangleCount();
    final count = triangles * 3;
    final positionBytes = Bytes.alloc(count * 12);
    final normalBytes = Bytes.alloc(count * 12);
    final uvBytes = Bytes.alloc(count * 8);
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    final repeats = detail.source.kind == SurfaceDetailKinds.KNURL ? detail.source.count : 1;
    final result = GeometryData();
    for (triangle in 0...triangles) {
      final us:Array<Float> = [];
      final vs:Array<Float> = [];
      for (corner in 0...3) {
        final index = face.indexAt(triangle * 3 + corner);
        final x = positions.bytes.getFloat(index * positionStride);
        final y = positions.bytes.getFloat(index * positionStride + 4);
        final z = positions.bytes.getFloat(index * positionStride + 8);
        final local = detail.frame.toLocal(materia.cad.modeling.Vector(x, y, z));
        final angle = Math.atan2(local.y, local.x) / (2 * Math.PI);
        us.push(angle < 0 ? angle + 1 : angle);
        vs.push(local.z / detail.length);
      }
      // A triangle across the seam takes its low corners round to the high side.
      final spread = Math.max(us[0], Math.max(us[1], us[2])) - Math.min(us[0], Math.min(us[1], us[2]));
      for (corner in 0...3) {
        final out = triangle * 3 + corner;
        final index = face.indexAt(triangle * 3 + corner);
        for (axis in 0...3) {
          final value = positions.bytes.getFloat(index * positionStride + axis * 4);
          positionBytes.setFloat(out * 12 + axis * 4, value);
          normalBytes.setFloat(out * 12 + axis * 4, normals.bytes.getFloat(index * normalStride + axis * 4));
          low[axis] = Math.min(low[axis], value);
          high[axis] = Math.max(high[axis], value);
        }
        final u = spread > 0.5 && us[corner] < 0.5 ? us[corner] + 1 : us[corner];
        uvBytes.setFloat(out * 8, u * repeats);
        uvBytes.setFloat(out * 8 + 4, vs[corner]);
      }
      result.addTriangle(triangle * 3, triangle * 3 + 1, triangle * 3 + 2);
    }
    result.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positionBytes, count, 12);
    result.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normalBytes, count, 12);
    result.addStream(NksceneVertexSemantic.Texcoord0, NksceneVertexFormat.Float32x2, uvBytes, count, 8);
    result.addSubelement(0, result.triangleCount(), detail.source.faceIndex);
    if (count > 0) result.setBounds(low[0], low[1], low[2], high[0], high[1], high[2]);
    return result;
  }
}
