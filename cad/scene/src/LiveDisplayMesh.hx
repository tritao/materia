package materia.cad.scene;

import NativeKitScene;

import materia.cad.scene.CadGeometryData.CadDetailGeometry;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** A display's picture: a quad or disc just above the face, with texture coordinates running over the picture. */
class LiveDisplayMesh {
  /** The segments round a disc's rim. */
  static inline final RIM:Int = 32;

  /** A fan's points for a disc inscribed in the square: the centre, then the rim counter-clockwise. */
  static function disc(rim:Int):Array<Array<Float>> {
    final points:Array<Array<Float>> = [[0.0, 0.0]];
    for (i in 0...rim) points.push([Math.cos(2 * Math.PI * i / rim), Math.sin(2 * Math.PI * i / rim)]);
    return points;
  }

  public static function build(detail:CadDetailGeometry):GeometryData {
    final frame = detail.frame;
    final halfWidth = detail.width / 2;
    final halfHeight = detail.height / 2;
    final lift = detail.width * 0.0002;
    final corners = detail.source.round ? disc(RIM) : [[-1.0, -1.0], [1.0, -1.0], [1.0, 1.0], [-1.0, 1.0]];
    final count = corners.length;
    final positions = Bytes.alloc(count * 12);
    final normals = Bytes.alloc(count * 12);
    final uvs = Bytes.alloc(count * 8);
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY,
      Math.NEGATIVE_INFINITY
    ];
    for (i in 0...count) {
      final point = frame.toWorld(materia.cad.modeling.Vector(corners[i][0] * halfWidth,
        corners[i][1] * halfHeight, lift));
      final values = [point.x, point.y, point.z];
      for (axis in 0...3) {
        positions.setFloat(i * 12 + axis * 4, values[axis]);
        low[axis] = Math.min(low[axis], values[axis]);
        high[axis] = Math.max(high[axis], values[axis]);
      }
      normals.setFloat(i * 12, frame.normal.x);
      normals.setFloat(i * 12 + 4, frame.normal.y);
      normals.setFloat(i * 12 + 8, frame.normal.z);
      uvs.setFloat(i * 8, (corners[i][0] + 1) / 2);
      // Image rows run top-down.
      uvs.setFloat(i * 8 + 4, (1 - corners[i][1]) / 2);
    }
    final result = GeometryData();
    if (detail.source.round) {
      for (i in 1...count) result.addTriangle(0, i, i == count - 1 ? 1 : i + 1);
    } else {
      result.addTriangle(0, 1, 2);
      result.addTriangle(0, 2, 3);
    }
    result.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positions, count, 12);
    result.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normals, count, 12);
    result.addStream(NksceneVertexSemantic.Texcoord0, NksceneVertexFormat.Float32x2, uvs, count, 8);
    result.addSubelement(0, result.triangleCount(), detail.source.faceIndex);
    result.setBounds(low[0], low[1], low[2], high[0], high[1], high[2]);
    return result;
  }
}
