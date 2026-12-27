package machinekit.authoring;

import CadKit;
import cadkit.Shape;

typedef OuterPlane = {position:Float, sign:Int}

/** A stable support is identified by its world axis and outward sign, never by a mesh index. */
class OuterFaces {
  static function component(v:CadKit.Vec3,
      axis:Int):Float return if (axis == 0) v.get_x() else if (axis == 1) v.get_y() else v.get_z();

  public static function at(shape:Shape, index:Int, axis:Int):Null<OuterPlane> {
    final faces = shape.faces();
    if (index < 0 || index >= faces.count()) return null;
    final face = faces.at(index);
    defer face.close();
    if (face.surfaceKind() != CadKit.SurfaceKind.Plane) return null;
    final normal = component(face.normal(), axis);
    if (Math.abs(normal) <= 1 - 1e-10) return null;
    final bounds = shape.bounds();
    final limit = component(normal > 0 ? bounds.get_max() : bounds.get_min(), axis);
    final position = component(face.center(), axis);
    if (Math.abs(position - limit) >= 0.00001) return null;
    return {position: position, sign: normal > 0 ? 1 : -1};
  }

  public static function support(shape:Shape, axis:Int, sign:Int):Null<Float> {
    for (i in 0...shape.faces().count()) {
      final face = at(shape, i, axis);
      if (face != null && face.sign == sign) return face.position;
    }
    return null;
  }
}
