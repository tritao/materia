package materia.process.session;

import NativeKitScene;
import nativekit.scene.GeometryData;
import std.bytes.Bytes;

/** Flat-shaded triangles in one frame, published as SceneKit geometry. Points and normals are metres. */
class FlatMesh {
  final positions:Array<Float> = [];
  final normals:Array<Float> = [];
  final indices:Array<Int> = [];

  public function new() {}

  public function isEmpty():Bool return indices.length == 0;

  /** Adds the triangle `a`, `b`, `c` facing unit `normal`, winding it to agree with that normal. */
  public function triangle(a:Array<Float>, b:Array<Float>, c:Array<Float>, normal:Array<Float>):Void {
    final cross = [
      (b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1]),
      (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2]),
      (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    ];
    final flip = cross[0] * normal[0] + cross[1] * normal[1] + cross[2] * normal[2] < 0;
    final base = (positions.length / 3).toInt();
    for (point in [a, b, c]) {
      for (axis in 0...3) positions.push(point[axis]);
      for (axis in 0...3) normals.push(normal[axis]);
    }
    indices.push(base);
    indices.push(flip ? base + 2 : base + 1);
    indices.push(flip ? base + 1 : base + 2);
  }

  /** The triangles as geometry, with one RGBA colour on every vertex when given. */
  public function geometry(?rgba:Int):GeometryData {
    final vertices = (positions.length / 3).toInt();
    final data = GeometryData();
    final positionBytes = Bytes.alloc(vertices * 12);
    final normalBytes = Bytes.alloc(vertices * 12);
    final indexBytes = Bytes.alloc(indices.length * 4);
    final minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...vertices * 3) {
      positionBytes.setFloat(i * 4, positions[i]);
      normalBytes.setFloat(i * 4, normals[i]);
      final axis = i % 3;
      minimum[axis] = Math.min(minimum[axis], positions[i]);
      maximum[axis] = Math.max(maximum[axis], positions[i]);
    }
    for (i in 0...indices.length) indexBytes.setInt32(i * 4, indices[i]);
    data.addStream(NksceneVertexSemantic.Position, NksceneVertexFormat.Float32x3, positionBytes, vertices, 12);
    data.addStream(NksceneVertexSemantic.Normal, NksceneVertexFormat.Float32x3, normalBytes, vertices, 12);
    final colour:Null<Int> = rgba;
    if (colour != null) {
      final colours = Bytes.alloc(vertices * 4);
      for (vertex in 0...vertices) {
        colours.set(vertex * 4, (colour >>> 24) & 0xFF);
        colours.set(vertex * 4 + 1, (colour >>> 16) & 0xFF);
        colours.set(vertex * 4 + 2, (colour >>> 8) & 0xFF);
        colours.set(vertex * 4 + 3, colour & 0xFF);
      }
      data.addStream(NksceneVertexSemantic.Color0, NksceneVertexFormat.Unorm8x4, colours, vertices, 4);
    }
    data.setIndexBuffer(indexBytes, indices.length);
    if (vertices > 0) data.setBounds(minimum[0], minimum[1], minimum[2], maximum[0], maximum[1], maximum[2]);
    return data;
  }
}
