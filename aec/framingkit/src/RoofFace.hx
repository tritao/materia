package framingkit;

import bimkit.core.Roof;
import bimkit.core.RoofSurface.RoofVertex;
import framingkit.RoofTopology.RoofFaceNode;

/** Right-handed axes of one rectangular slope. X follows the eave and Y climbs from the outer eave. */
class RoofFace {
  public final roof:Roof;
  public final index:Int;
  public final id:String;
  public final node:RoofFaceNode;
  public private(set) var origin:RoofVertex;
  public final x:RoofVertex;
  public final y:RoofVertex;
  public final normal:RoofVertex;
  public final length:Float;
  public final width:Float;

  public function new(roof:Roof, index:Int, id:String, ?faceNode:RoofFaceNode) {
    this.roof = roof;
    this.index = index;
    this.id = id;
    node = faceNode ?? RoofTopology.from(roof).face(index);
    length = node.length;
    width = node.width;
    x = node.x.toVertex();
    y = node.y.toVertex();
    normal = node.normal.toVertex();
    origin = node.origin.toVertex();
  }

  // Preserve face winding while rotating the low edge to the start.
  public static function corners(roof:Roof, face:Array<Int>):Array<RoofVertex> {
    final v = [for (i in face) roof.surface.vertices[i]];
    for (i in 0...4) {
      if (v[i].z == v[(i + 1) % 4].z && v[i].z < v[(i + 3) % 4].z)
        return [for (j in 0...4) v[(i + j) % 4]];
    }
    return v;
  }

  public static function distance(a:RoofVertex, b:RoofVertex):Float {
    final dx = b.x - a.x, dy = b.y - a.y, dz = b.z - a.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }

  public function point(u:Float, v:Float, w:Float):RoofVertex return {
    x: origin.x + x.x * u + y.x * v + normal.x * w,
    y: origin.y + x.y * u + y.y * v + normal.y * w,
    z: origin.z + y.z * v + normal.z * w
  };
}
