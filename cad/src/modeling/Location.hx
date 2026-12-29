package materia.cad.modeling;

import CadKit;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.ShapeKey;
import materia.cad.modeling.Plane as Plane;

/** Rigid placement. compose(child) applies child first, then this placement. */
class Location {

  public function new(public final plane:Plane) {}

  public static function identity():Location {
    return Location(Plane.XY());
  }

  public static function translation(delta:Vector):Location {
    return Location(Plane(delta, Vector.X(), Vector.Z()));
  }

  public static function rotation(axis:Axis, angle:Float):Location {
    if (!Math.isFinite(angle)) throw "angle must be finite";
    final x = rotateVector(Vector.X(), axis.direction, angle);
    final z = rotateVector(Vector.Z(), axis.direction, angle);
    final origin = axis.origin.subtract(rotateVector(axis.origin, axis.direction, angle));
    return Location(Plane(origin, x, z));
  }

  static function rotateVector(v:Vector, n:Vector, a:Float):Vector {
    return v.scale(Math.cos(a)).add(n.cross(v).scale(Math.sin(a))).add(n.scale(n.dot(v) * (1 - Math.cos(a))));
  }

  public function direction(v:Vector):Vector {
    return plane.xDirection.scale(v.x).add(plane.yDirection.scale(v.y)).add(plane.normal.scale(v.z));
  }

  public function compose(child:Location):Location {
    return Location(Plane(plane.toWorld(child.plane.origin),
      direction(child.plane.xDirection),
      direction(child.plane.normal)));
  }

  public function inverse():Location {
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    final o = plane.origin;
    return Location(Plane(Vector(-o.dot(x), -o.dot(y), -o.dot(z)),
      Vector(x.x, y.x, z.x),
      Vector(x.z, y.z, z.z)));
  }

  public function applyOperation(shape:Shape):Operation {
    return Operation(CadKit.shapePlaceOperationChecked(shape.borrowHandle(),
      plane.origin.native(),
      plane.xDirection.native(),
      plane.normal.native()),
      [shape],
      ShapeKey.op("place-op", placeParams(), [shape]),
      "place");
  }

  /** The placement as key text: exact bits of the plane the shape is carried to. */
  function placeParams():String {
    function v(x:Vector):String return ShapeKey.number(x.x) + "," + ShapeKey.number(x.y) + "," + ShapeKey.number(x.z);
    return v(plane.origin) + "|" + v(plane.xDirection) + "|" + v(plane.normal);
  }

  public function apply(shape:Shape):Shape {
    if (shape.faceAttributes().length > 0) {
      final operation = applyOperation(shape);
      defer operation.close();
      final result = operation.resultShape();
      return result;
    }
    final result = Shape.fromOwnedHandle(CadKit.shapePlaceChecked(shape.borrowHandle(),
      plane.origin.native(),
      plane.xDirection.native(),
      plane.normal.native()));
    final key = ShapeKey.op("place", placeParams(), [shape]);
    result.key = key;
    result.gap = key == null ? ShapeKey.gapOf("place", [shape]) : null;
    return result;
  }
}
