package machinekit.authoring;

import CadKit;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.InstanceElement;
import cadkit.parametric.Placement;
import cadkit.parametric.TopologyResolver;

typedef CylinderPick = {member:String, name:String, axis:String}

/** End names follow the insertion direction when the entry side changes. */
class Insertion {
  public final entrySide:String;
  public final parentEnd:String;
  public final childEnd:String;

  public static function options(key:String):Array<String> return switch key {
    case "entrySide": ["positive", "negative"];
    case "parentEnd": ["entry", "exit"];
    case "childEnd": ["leading", "trailing"];
    default: [];
  };

  public function new(id:String, entrySide:String, parentEnd:String, childEnd:String) {
    this.entrySide = entrySide;
    this.parentEnd = parentEnd;
    this.childEnd = childEnd;
    for (key in ["entrySide", "parentEnd", "childEnd"]) {
      if (!options(key).contains(value(key)))
        throw new RecipeFailure("assembly.insertion", id, "Expected " + key + " to be " + options(key).join(" or "));
    }
  }

  public function value(key:String):String return switch key {
    case "entrySide": entrySide;
    case "parentEnd": parentEnd;
    case "childEnd": childEnd;
    default: throw new Exception("Unknown insertion field " + key);
  };
}

/** The stored axis is the independent world coordinate along the line of travel. */
class CoaxialMate {
  public final id:String;
  public final parent:String;
  public final child:String;
  public final axis:String;
  public final parentFace:String;
  public final childFace:String;
  public final twist:Null<Float>;
  public final offset:Null<Float>;
  public final insertion:Insertion;

  internal function new(id:String, parent:String, child:String, axis:String, parentFace:String, childFace:String,
      twist:Null<Float>, offset:Null<Float>, insertion:Insertion) {
    this.id = id;
    this.parent = parent;
    this.child = child;
    this.axis = axis;
    this.parentFace = parentFace;
    this.childFace = childFace;
    this.twist = twist;
    this.offset = offset;
    this.insertion = insertion;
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

  function faceIndex(shape:Shape, member:String, name:String):Int {
    final face = TopologyResolver.resolveName(shape, CadKit.ShapeKind.Face, name);
    if (face.index < 0) {
      throw new RecipeFailure("directed.reference", id,
        "Missing or ambiguous cylinder on #" + member);
    }
    return face.index;
  }

  function resolve(shape:Shape, member:String, name:String):CadKit.GeometricAxis
    return cylinder(shape, faceIndex(shape, member, name));

  /** Unit direction of the parent's cylinder, oriented toward the positive travel coordinate. */
  internal function travelDirection(fixed:Shape):Vector {
    final direction = Vector.fromNative(resolve(fixed, parent, parentFace).get_direction()).normalized();
    return component(direction, ["x", "y", "z"].indexOf(axis)) < 0 ? direction.scale(-1) : direction;
  }

  /** World displacement for one unit of the independent placement coordinate, even on a tilted bore. */
  public function travelVector(fixed:Shape):Vector {
    final direction = travelDirection(fixed);
    final along = component(direction, ["x", "y", "z"].indexOf(axis));
    if (along < 1e-6) throw new RecipeFailure("directed.travel", id, "Cylinder no longer travels along " + axis);
    return direction.scale(1 / along);
  }

  /** A point on the parent's cylinder line. */
  internal function linePoint(fixed:Shape):Vector
    return Vector.fromNative(resolve(fixed, parent, parentFace).get_origin());

  static function component(v:Vector, index:Int):Float return index == 0 ? v.x : index == 1 ? v.y : v.z;

  /** Local X projected into the bore section. Use local Y for a bore along local X. */
  static function reference(plane:Plane, normal:Vector):Vector {
    function project(v:Vector):Vector return v.subtract(normal.scale(v.dot(normal)));
    final x = project(plane.xDirection);
    return (x.length() < 1e-8 ? project(plane.yDirection) : x).normalized();
  }

  /** Rotate about the occurrence origin. Cylinder lines are unoriented, so opposite directions already agree. */
  internal function orient(fixed:InstanceElement, moving:InstanceElement):Vector {
    final target = Vector.fromNative(resolve(fixed.shape(), parent, parentFace).get_direction()).normalized();
    final source = Vector.fromNative(resolve(moving.shape(), child, childFace).get_direction()).normalized();
    if (Math.abs(component(target, ["x", "y", "z"].indexOf(axis))) < 1e-6) {
      throw new RecipeFailure("directed.travel", id,
        "Cylinder no longer travels along " + axis + ". Pick the mate again.");
    }
    final dot = source.dot(target);
    final cross = source.cross(dot < 0 ? target.scale(-1) : target);
    final degrees = twist;
    final reverse = insertion.entrySide == "negative";
    if (cross.length() < 1e-12 && degrees == null && !reverse) return target;
    // Shortest rotation between unit vectors, in Rodrigues form.
    function rotate(v:Vector):Vector {
      final turn = cross.cross(v);
      return v.add(turn).add(cross.cross(turn).scale(1 / (1 + Math.abs(dot))));
    }
    final plane = moving.localPlacement.location.plane;
    var aligned = new Plane(plane.origin, rotate(plane.xDirection), rotate(plane.normal));
    if (reverse) {
      // A half turn around the child's transverse reference reverses its shaft without changing twist.
      final pivot = reference(aligned, target);
      function flip(v:Vector):Vector return pivot.scale(2 * pivot.dot(v)).subtract(v);
      aligned = new Plane(plane.origin, flip(aligned.xDirection), flip(aligned.normal));
    }
    if (degrees != null) {
      // Positive angles follow the positive travel coordinate, independent of CAD face winding.
      final normal = component(target, ["x", "y", "z"].indexOf(axis)) < 0 ? target.scale(-1) : target;
      final from = reference(aligned, normal);
      final to = reference(fixed.localPlacement.location.plane, normal);
      final angle = Math.atan2(normal.dot(from.cross(to)), from.dot(to)) + (degrees % 360) * Math.PI / 180;
      final cos = Math.cos(angle), sin = Math.sin(angle);
      function spin(v:Vector):Vector return v.scale(cos).add(normal.cross(v).scale(sin))
        .add(normal.scale(normal.dot(v) * (1 - cos)));
      aligned = new Plane(plane.origin, spin(aligned.xDirection), spin(aligned.normal));
    }
    moving.setPlacement(new Placement(aligned));
    return target;
  }

  /** Project the trimmed face onto its own axis. Kernel axis origins need not lie on an end. */
  function endPoint(shape:Shape, member:String, name:String, normal:Vector, high:Bool):Vector {
    final face = shape.subshape(CadKit.ShapeKind.Face, faceIndex(shape, member, name));
    defer face.close();
    final origin = Vector.fromNative(face.faceAxis().get_origin());
    final local = Plane.normalTo(origin, normal).location().inverse().apply(face);
    defer local.close();
    final bounds = local.bounds();
    final distance = high ? bounds.get_max().get_z() : bounds.get_min().get_z();
    return origin.add(normal.scale(distance));
  }

  public function drives(coordinate:String):Bool return coordinate != axis || offset != null;

  function translation(fixed:Shape, moving:Shape, index:Int):Float {
    final line = resolve(fixed, parent, parentFace);
    final distance = offset;
    final independent = ["x", "y", "z"].indexOf(axis);
    if (distance != null && index == independent) {
      final direction = Vector.fromNative(line.get_direction()).normalized();
      // Outward points from the parent toward the selected entry side.
      final reverse = insertion.entrySide == "negative";
      final normal = (component(direction, index) < 0) != reverse ? direction.scale(-1) : direction;
      final start = endPoint(fixed, parent, parentFace, normal, insertion.parentEnd == "entry");
      final end = endPoint(moving, child, childFace, normal, insertion.childEnd == "trailing");
      return component(start.add(normal.scale(distance)).subtract(end), index);
    }
    final other = resolve(moving, child, childFace);
    final delta = Vector.fromNative(line.get_origin()).subtract(Vector.fromNative(other.get_origin()));
    final direction = Vector.fromNative(line.get_direction());
    // Compare the two lines at the same independent coordinate, regardless of kernel axis origins.
    return component(delta, index) - component(direction, index) * component(delta, independent) / component(direction,
      independent);
  }

  internal function drivers():Array<AxisDriver> return [for (name in ["x", "y", "z"]) if (drives(name))
    new AxisDriver(id, parent, child, name, translation)];
}
