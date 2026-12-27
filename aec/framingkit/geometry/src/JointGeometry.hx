package framingkit.geometry;

import bimkit.core.PadFooting.ConcreteBox;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.ConcreteJoint;

/** Shared machining for editor meshes and the fabrication IFC. */
class JointGeometry {
  static function cylinder(axis:String, radius:Float, half:Float, origin:Vector):Part {
    final stock = Part.cylinderSpan(radius, -half, half);
    defer stock.close();
    final plane = new Plane(origin, axis == "x" ? Vector.Y() : Vector.X(),
      axis == "z" ? Vector.Z() : axis == "x" ? Vector.X() : Vector.Y());
    return stock.placed(plane.location());
  }

  public static function dowel(p:ConcreteJoint):Part
    return cylinder(p.axis, ConcreteJoint.diameter / 2, ConcreteJoint.embed, new Vector());

  public static function column(c:bimkit.core.Column):ConcreteBox
    return new ConcreteBox(c.left(), c.south(), c.bottom, c.left() + c.width, c.south() + c.depth, c.bottom + c.height);

  public static function drilled(box:ConcreteBox, pins:Array<ConcreteJoint>, ?beam:bimkit.core.Beam,
      ?anchors:Array<framingkit.FrameBearing>):Part {
    final stock = box.path != null ? Part.prism([for (v in box.path) new Vector(v.x - box.west, v.y - box.south, 0)], 0,
      box.top - box.bottom)
      : beam == null ? Part.box(box.east - box.west, box.north - box.south, box.top - box.bottom, Min, Min, Min)
      : AnchorGeometry.drilledBeam(beam, anchors ?? []);
    defer stock.close();
    final tools:Array<Part> = [];
    defer close(tools);
    for (p in pins) {
      if (box.contains(p.x, p.y, 0) && p.z >= box.bottom && p.z <= box.top) {
        tools.push(cylinder(p.axis, ConcreteJoint.hole / 2, ConcreteJoint.drill,
          new Vector(p.x - box.west, p.y - box.south, p.z - box.bottom)));
      }
    }
    if (tools.length == 0) return stock.refined();
    final cut = stock.subtractAll(tools);
    defer cut.close();
    final result = cut.refined();
    final expected = stock.volume() - tools.length * Math.PI * ConcreteJoint.hole * ConcreteJoint.hole / 4
      * ConcreteJoint.drill;
    if (Math.abs(result.volume() - expected) > 0.01) {
      result.close();
      throw new Exception("Concrete drill crosses another hole or an exposed edge");
    }
    return result;
  }

  public static function bounds(b:bimkit.core.Beam):ConcreteBox
    return new ConcreteBox(b.left, b.south, b.bottom, b.left + b.sizeX(), b.south + b.sizeY(), b.bottom + b.spec.depth);

  static function close(parts:Array<Part>):Void for (p in parts) p.close();
}
