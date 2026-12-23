package machinekit.authoring;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import cadkit.parametric.TopologyResolver;

typedef CylinderPick = {member:String, name:String, axis:String}

/** The stored axis is the independent world coordinate along the line of travel. */
class CoaxialMate {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final axis:String;
  public final parentFace:String;
  public final childFace:String;

  internal function new(id:String, parent:String, child:String, axis:String, parentFace:String, childFace:String) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.axis = axis;
    this.parentFace = parentFace;
    this.childFace = childFace;
  }

  static function cylinder(shape:Shape, index:Int):CadKit.GeometricAxis {
    if (index < 0 || index >= shape.faces().count()) throw new Exception("Pick a cylindrical face");
    final face = shape.subshape(CadKit.ShapeKind.Face, index);
    defer face.close();
    if (face.surfaceKind() != CadKit.SurfaceKind.Cylinder)
      throw new Exception("Pick a cylindrical wall of a hole or shaft");
    return face.faceAxis();
  }

  static function dominant(line:CadKit.GeometricAxis):String {
    final d = Vector.fromNative(line.get_direction());
    final x = Math.abs(d.x), y = Math.abs(d.y), z = Math.abs(d.z);
    return x >= y && x >= z ? "x" : y >= z ? "y" : "z";
  }

  public static function capture(member:String, shape:Shape, index:Int):CylinderPick {
    final line = cylinder(shape, index);
    final name = shape.elementName(CadKit.ShapeKind.Face, index);
    if (TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name).index != index)
      throw new Exception("This cylinder has no unique persistent face name");
    return {member: member, name: name, axis: dominant(line)};
  }

  function resolve(shape:Shape, member:String, name:String):CadKit.GeometricAxis {
    final face = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name);
    if (face.index < 0) throw new RecipeFailure("assembly.axis", id, "Missing or ambiguous cylinder on #" + member);
    return cylinder(shape, face.index);
  }

  static function component(v:Vector, index:Int):Float return index == 0 ? v.x : index == 1 ? v.y : v.z;

  /** Rotate about the occurrence origin. Cylinder lines are unoriented, so opposite directions already agree. */
  internal function orient(fixed:Shape, moving:InstanceElement):Vector {
    final target = Vector.fromNative(resolve(fixed, parent, parentFace).get_direction()).normalized();
    final source = Vector.fromNative(resolve(moving.shape(), child, childFace).get_direction()).normalized();
    if (Math.abs(component(target, ["x", "y", "z"].indexOf(axis))) < 1e-6)
      throw new RecipeFailure("assembly.axis", id,
        "Cylinder no longer travels along " + axis + ". Pick the mate again.");
    final dot = source.dot(target);
    final cross = source.cross(dot < 0 ? target.scale(-1) : target);
    if (cross.length() > 1e-12) {
      // Shortest rotation between unit vectors, in Rodrigues form.
      function rotate(v:Vector):Vector {
        final turn = cross.cross(v);
        return v.add(turn).add(cross.cross(turn).scale(1 / (1 + Math.abs(dot))));
      }
      final plane = moving.localPlacement.location.plane;
      moving.setPlacement(new Placement(new Plane(plane.origin, rotate(plane.xDirection), rotate(plane.normal))));
    }
    return target;
  }

  function translation(fixed:Shape, moving:Shape, index:Int):Float {
    final line = resolve(fixed, parent, parentFace);
    final other = resolve(moving, child, childFace);
    final delta = Vector.fromNative(line.get_origin()).subtract(Vector.fromNative(other.get_origin()));
    final direction = Vector.fromNative(line.get_direction());
    final independent = ["x", "y", "z"].indexOf(axis);
    // Compare the two lines at the same independent coordinate, regardless of kernel axis origins.
    return component(delta, index) - component(direction, index) * component(delta, independent) / component(direction,
      independent);
  }

  internal function drivers():Array<AxisDriver> return [for (name in ["x", "y", "z"]) if (name != axis)
    new AxisDriver(id, parent, child, name, translation)];
}
