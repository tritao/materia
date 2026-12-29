package materia.bim;

import materia.bim.IfcGeometry.IfcPoint3;
import materia.bim.IfcWallPart.IfcPartGeometry;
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

/** Merges vertices on a 1e-6 grid and checks that every edge joins exactly two opposed triangles. */
private class MeshWelder {
  final vertices:Array<IfcPoint3> = [];
  final indices:Array<Int> = [];
  final byPoint = Map<GridVertexKey, Int>();
  final remap:Array<Int> = [];
  /** 1 or -1 is the direction of the only triangle so far, 2 a closed edge. */
  final edges = Map<EdgeKey, Int>();

  public function new(final source:String, vertexCount:Int, indexCount:Int) {
    remap.reserve(vertexCount);
    indices.reserve(indexCount);
  }

  public function vertex(p:IfcPoint3):Void {
    final key = GridVertexKey(gridKey(p.x), gridKey(p.y), gridKey(p.z));
    final known = byPoint.get(key);
    if (known == null) {
      final next = vertices.length;
      byPoint.set(key, next);
      vertices.push(p);
      remap.push(next);
    } else {
      remap.push(known);
    }
  }

  /** Corners index the vertices in the order they were added. A triangle that welding collapses is dropped. */
  public function triangle(i:Int, j:Int, k:Int):Void {
    final a = remap[i];
    final b = remap[j];
    final c = remap[k];
    if (a == b || b == c || c == a) return;
    edge(a, b);
    edge(b, c);
    edge(c, a);
    indices.push(a);
    indices.push(b);
    indices.push(c);
  }

  public function finish():IfcPartGeometry {
    if (indices.length == 0) throw BimError('Open IFC tessellation for $source');
    for (value in edges) {
      if (value != 2) throw BimError('Open IFC tessellation for $source');
    }
    return Tessellation(vertices, indices);
  }

  function edge(a:Int, b:Int):Void {
    final key = a < b ? EdgeKey(a, b) : EdgeKey(b, a);
    final old = edges.get(key) ?? 0;
    final direction = a < b ? 1 : -1;
    if (old == 0) edges.set(key, direction);
    else if (old == -direction) edges.set(key, 2);
    else throw BimError('Nonmanifold IFC tessellation for $source');
  }

  static inline function gridKey(value:Float):Int64 return Int64.fromFloat(Math.ffloor(value * 1e6 + 0.5));
}

/** Join face-local tessellation vertices into a closed manifold IFC shell. */
class IfcSolidMesh {
  /** Weld interleaved little-endian float64 XYZ vertices (`vertexCount * 24` bytes) and
      little-endian int32 triangle indices (`indexCount * 4` bytes) into a closed `Tessellation`. */
  public static function fromBuffers(verticesBytes:Bytes, vertexCount:Int, indicesBytes:Bytes, indexCount:Int,
      source:String):IfcPartGeometry {
    final welder = MeshWelder(source, vertexCount, indexCount);
    for (i in 0...vertexCount) {
      final at = i * 24;
      welder.vertex(IfcPoint3(verticesBytes.getDouble(at), verticesBytes.getDouble(at + 8),
        verticesBytes.getDouble(at + 16)));
    }
    for (i in 0...(indexCount / 3).toInt()) {
      final at = i * 12;
      welder.triangle(indicesBytes.getInt32(at), indicesBytes.getInt32(at + 4), indicesBytes.getInt32(at + 8));
    }
    return welder.finish();
  }

  /** Weld explicit `IfcPoint3` vertices and triangle indices into a closed manifold `Tessellation`. */
  public static function fromPoints(rawVertices:Array<IfcPoint3>, rawIndices:Array<Int>,
      source:String):IfcPartGeometry {
    final welder = MeshWelder(source, rawVertices.length, rawIndices.length);
    for (v in rawVertices) welder.vertex(v);
    for (i in 0...(rawIndices.length / 3).toInt()) {
      final at = i * 3;
      welder.triangle(rawIndices[at], rawIndices[at + 1], rawIndices[at + 2]);
    }
    return welder.finish();
  }
}
