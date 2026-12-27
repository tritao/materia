package bimkit;

import bimkit.IfcWallPart.IfcPartGeometry;
import cadkit.Mesh;
import cadkit.modeling.Vector;

/** Join CadKit's face-local tessellation vertices into a closed IFC shell. */
class IfcSolidMesh {
  public static function geometry(mesh:Mesh, source:String):IfcPartGeometry {
    final vertices:Array<Vector> = [];
    final indices:Array<Int> = [];
    final byPoint:Map<String, Int> = [];
    final remap:Array<Int> = [];
    for (i in 0...mesh.vertexCount) {
      final offset = i * 24;
      final x = mesh.vertices.getDouble(offset);
      final y = mesh.vertices.getDouble(offset + 8);
      final z = mesh.vertices.getDouble(offset + 16);
      final key = '${grid(x)},${grid(y)},${grid(z)}';
      final known = byPoint.get(key);
      if (known == null) {
        final next = vertices.length;
        byPoint.set(key, next);
        vertices.push(new Vector(x, y, z));
        remap.push(next);
      } else {
        remap.push(known);
      }
    }

    final edges:Map<String, Int> = [];
    function edge(a:Int, b:Int):Void {
      final key = a < b ? '$a:$b' : '$b:$a';
      final old = edges.get(key) ?? 0;
      final direction = a < b ? 1 : -1;
      if (old == 0) edges.set(key, direction);
      else if (old == -direction) edges.set(key, 2);
      else throw new Exception('Nonmanifold IFC tessellation for $source');
    }
    for (i in 0...(mesh.indexCount / 3).toInt()) {
      final byte = i * 12;
      final a = remap[mesh.indices.getInt32(byte)];
      final b = remap[mesh.indices.getInt32(byte + 4)];
      final c = remap[mesh.indices.getInt32(byte + 8)];
      if (a == b || b == c || c == a) continue;
      edge(a, b);
      edge(b, c);
      edge(c, a);
      indices.push(a);
      indices.push(b);
      indices.push(c);
    }
    if (indices.length == 0 || edges.valueArray().any(value -> value != 2))
      throw new Exception('Open IFC tessellation for $source');
    return Tessellation(vertices, indices);
  }

  static function grid(value:Float):Float return Math.ffloor(value * 1e6 + 0.5);
}
