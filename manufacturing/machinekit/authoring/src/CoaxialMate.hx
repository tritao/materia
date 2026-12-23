package machinekit.authoring;

import CadKit;
import cadkit.Shape;
import cadkit.parametric.TopologyResolver;

typedef CylinderPick = {member:String, name:String, axis:String}

/** Parallel cylinder axes share the two transverse coordinates. No axial or angular lock. */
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

  static function direction(line:CadKit.GeometricAxis):String {
    final d = line.get_direction();
    if (Math.abs(d.get_x()) > 1 - 1e-10) return "x";
    if (Math.abs(d.get_y()) > 1 - 1e-10) return "y";
    if (Math.abs(d.get_z()) > 1 - 1e-10) return "z";
    throw new Exception("Choose a cylinder parallel to X, Y or Z");
  }

  public static function capture(member:String, shape:Shape, index:Int):CylinderPick {
    final line = cylinder(shape, index);
    final name = shape.elementName(CadKit.ShapeKind.Face, index);
    if (TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name).index != index)
      throw new Exception("This cylinder has no unique persistent face name");
    return {member: member, name: name, axis: direction(line)};
  }

  function coordinate(shape:Shape, member:String, name:String, index:Int):Float {
    final face = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name);
    if (face.index < 0) throw new RecipeFailure("assembly.axis", id, "Missing or ambiguous cylinder on #" + member);
    final line = cylinder(shape, face.index);
    if (direction(line) != axis) throw new RecipeFailure("assembly.axis", id,
      "Cylinder on #" + member + " is no longer parallel to " + axis);
    final p = line.get_origin();
    return index == 0 ? p.get_x() : index == 1 ? p.get_y() : p.get_z();
  }

  function translation(fixed:Shape, moving:Shape, index:Int):Float
    return coordinate(fixed, parent, parentFace, index) - coordinate(moving, child, childFace, index);

  internal function drivers():Array<AxisDriver> return [for (name in ["x", "y", "z"]) if (name != axis)
    new AxisDriver(id, parent, child, name, translation)];
}
