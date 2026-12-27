package bimkit;

import bimkit.IfcGeometry.IfcPoint3;
import bimkit.IfcWallPart.IfcPartGeometry;
import std.Int64;
import std.bytes.Bytes;

private struct GridVertexKey implements Hashable {
  public final x:Int64;
  public final y:Int64;
  public final z:Int64;
}

private struct EdgeKey implements Hashable {
  public final a:Int;
  public final b:Int;
}

/** Join face-local tessellation vertices into a closed manifold IFC shell. */
class IfcSolidMesh {
  /** Weld interleaved little-endian float64 XYZ vertices (`vertexCount * 24` bytes) and
      little-endian int32 triangle indices (`indexCount * 4` bytes) into a closed `Tessellation`. */
  public static function fromBuffers(verticesBytes:Bytes, vertexCount:Int, indicesBytes:Bytes, indexCount:Int,
      source:String):IfcPartGeometry {
    final vertices:Array<IfcPoint3> = [];
    final indices:Array<Int> = [];
    final byPoint = new Map<GridVertexKey, Int>();
    final remap:Array<Int> = [];
    remap.reserve(vertexCount);
    for (i in 0...vertexCount) {
      final offset = i * 24;
      final x = verticesBytes.getDouble(offset);
      final y = verticesBytes.getDouble(offset + 8);
      final z = verticesBytes.getDouble(offset + 16);
      final key = new GridVertexKey(gridKey(x), gridKey(y), gridKey(z));
      final known = byPoint.get(key);
      if (known == null) {
        final next = vertices.length;
        byPoint.set(key, next);
        vertices.push(new IfcPoint3(x, y, z));
        remap.push(next);
      } else {
        remap.push(known);
      }
    }

    final edges = new Map<EdgeKey, Int>();
    function edge(a:Int, b:Int):Void {
      final key = a < b ? new EdgeKey(a, b) : new EdgeKey(b, a);
      final old = edges.get(key) ?? 0;
      final direction = a < b ? 1 : -1;
      if (old == 0) edges.set(key, direction);
      else if (old == -direction) edges.set(key, 2);
      else throw new BimError('Nonmanifold IFC tessellation for $source');
    }
    final triCount = (indexCount / 3).toInt();
    indices.reserve(triCount * 3);
    for (i in 0...triCount) {
      final byte = i * 12;
      final a = remap[indicesBytes.getInt32(byte)];
      final b = remap[indicesBytes.getInt32(byte + 4)];
      final c = remap[indicesBytes.getInt32(byte + 8)];
      if (a == b || b == c || c == a) continue;
      edge(a, b);
      edge(b, c);
      edge(c, a);
      indices.push(a);
      indices.push(b);
      indices.push(c);
    }
    if (indices.length == 0) throw new BimError('Open IFC tessellation for $source');
    for (value in edges) {
      if (value != 2) throw new BimError('Open IFC tessellation for $source');
    }
    return Tessellation(vertices, indices);
  }

  /** Weld explicit `IfcPoint3` vertices and triangle indices into a closed manifold `Tessellation`. */
  public static function fromPoints(rawVertices:Array<IfcPoint3>, rawIndices:Array<Int>,
      source:String):IfcPartGeometry {
    final vertices:Array<IfcPoint3> = [];
    final indices:Array<Int> = [];
    final byPoint = new Map<GridVertexKey, Int>();
    final remap:Array<Int> = [];
    remap.reserve(rawVertices.length);
    for (v in rawVertices) {
      final key = new GridVertexKey(gridKey(v.x), gridKey(v.y), gridKey(v.z));
      final known = byPoint.get(key);
      if (known == null) {
        final next = vertices.length;
        byPoint.set(key, next);
        vertices.push(v);
        remap.push(next);
      } else {
        remap.push(known);
      }
    }

    final edges = new Map<EdgeKey, Int>();
    function edge(a:Int, b:Int):Void {
      final key = a < b ? new EdgeKey(a, b) : new EdgeKey(b, a);
      final old = edges.get(key) ?? 0;
      final direction = a < b ? 1 : -1;
      if (old == 0) edges.set(key, direction);
      else if (old == -direction) edges.set(key, 2);
      else throw new BimError('Nonmanifold IFC tessellation for $source');
    }
    final triCount = (rawIndices.length / 3).toInt();
    indices.reserve(triCount * 3);
    for (i in 0...triCount) {
      final base = i * 3;
      final a = remap[rawIndices[base]];
      final b = remap[rawIndices[base + 1]];
      final c = remap[rawIndices[base + 2]];
      if (a == b || b == c || c == a) continue;
      edge(a, b);
      edge(b, c);
      edge(c, a);
      indices.push(a);
      indices.push(b);
      indices.push(c);
    }
    if (indices.length == 0) throw new BimError('Open IFC tessellation for $source');
    for (value in edges) {
      if (value != 2) throw new BimError('Open IFC tessellation for $source');
    }
    return Tessellation(vertices, indices);
  }

  static inline function gridKey(value:Float):Int64 return Int64.fromFloat(Math.ffloor(value * 1e6 + 0.5));
}
