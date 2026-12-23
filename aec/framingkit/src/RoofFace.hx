package framingkit;

import bimkit.core.Roof;
import bimkit.core.RoofSurface.RoofVertex;

/** Right-handed axes of one rectangular slope. X follows the eave and Y climbs from the outer eave. */
class RoofFace {
  public final roof:Roof;
  public final index:Int;
  public final id:String;
  public private(set) var origin:RoofVertex;
  public final x:RoofVertex;
  public final y:RoofVertex;
  public final normal:RoofVertex;
  public final length:Float;
  public final width:Float;

  public function new(roof:Roof, index:Int, id:String) {
    this.roof = roof;
    this.index = index;
    this.id = id;
    final v = corners(roof, roof.surface.faces[index - 1]);
    final a = v[0], b = v[1], d = v[3];
    length = distance(a, b);
    width = distance(a, d);
    x = {x: (b.x - a.x) / length, y: (b.y - a.y) / length, z: 0.0};
    y = {x: (d.x - a.x) / width, y: (d.y - a.y) / width, z: (d.z - a.z) / width};
    normal = {x: x.y * y.z, y: -x.x * y.z, z: x.x * y.y - x.y * y.x};
    origin = a;
  }

  // Preserve face winding while rotating the low edge to the start.
  public static function corners(roof:Roof, face:Array<Int>):Array<RoofVertex> {
    final v = [for (i in face) roof.surface.vertices[i]];
    for (i in 0...4) if (v[i].z == v[(i + 1) % 4].z && v[i].z < v[(i + 3) % 4].z)
      return [for (j in 0...4) v[(i + j) % 4]];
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
