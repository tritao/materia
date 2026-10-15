package app;

import haxe.io.Bytes;
import nativekit.scene.GeometryData;

/** Flat-shaded triangles in one frame, published as SceneKit geometry. Points and normals are metres. */
class FlatMesh {
  final positions:Array<Float> = [];
  final normals:Array<Float> = [];
  final indices:Array<Int> = [];

  public function new() {}

  public function isEmpty():Bool return indices.length == 0;

  /** Adds the triangle `a`, `b`, `c` facing unit `normal`, winding it to agree with that normal. */
  public function triangle(a:Array<Float>, b:Array<Float>, c:Array<Float>, normal:Array<Float>):Void {
    var cross = [(b[1] - a[1]) * (c[2] - a[2]) - (b[2] - a[2]) * (c[1] - a[1]),
      (b[2] - a[2]) * (c[0] - a[0]) - (b[0] - a[0]) * (c[2] - a[2]),
      (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])];
    var flip = cross[0] * normal[0] + cross[1] * normal[1] + cross[2] * normal[2] < 0;
    var base = Std.int(positions.length / 3);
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
    var vertices = Std.int(positions.length / 3), data = new GeometryData();
    var positionBytes = Bytes.alloc(vertices * 12), normalBytes = Bytes.alloc(vertices * 12);
    var indexBytes = Bytes.alloc(indices.length * 4);
    var minimum = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var maximum = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (i in 0...vertices * 3) {
      positionBytes.setFloat(i * 4, positions[i]);
      normalBytes.setFloat(i * 4, normals[i]);
      var axis = i % 3;
      minimum[axis] = Math.min(minimum[axis], positions[i]);
      maximum[axis] = Math.max(maximum[axis], positions[i]);
    }
    for (i in 0...indices.length) indexBytes.setInt32(i * 4, indices[i]);
    data.addStream(1, 2, positionBytes, vertices, 12);
    data.addStream(2, 2, normalBytes, vertices, 12);
    var colour:Null<Int> = rgba;
    if (colour != null) {
      var colours = Bytes.alloc(vertices * 4);
      for (vertex in 0...vertices) {
        colours.set(vertex * 4, (colour >>> 24) & 0xFF);
        colours.set(vertex * 4 + 1, (colour >>> 16) & 0xFF);
        colours.set(vertex * 4 + 2, (colour >>> 8) & 0xFF);
        colours.set(vertex * 4 + 3, colour & 0xFF);
      }
      data.addStream(6, 4, colours, vertices, 4);
    }
    data.setIndexBuffer(indexBytes, indices.length);
    if (vertices > 0) data.setBounds(minimum[0], minimum[1], minimum[2], maximum[0], maximum[1], maximum[2]);
    return data;
  }
}
