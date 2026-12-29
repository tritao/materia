package materia.framing.geometry;

import materia.bim.core.PadFooting.ConcreteBox;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.framing.ConcreteJoint;

/** Shared machining for editor meshes and the fabrication IFC. */
class JointGeometry {
  static function cylinder(axis:String, radius:Float, half:Float, origin:Vector):Part {
    final stock = Part.cylinderSpan(radius, -half, half);
    defer stock.close();
    final plane = Plane(origin, axis == "x" ? Vector.Y() : Vector.X(),
      if (axis == "z") Vector.Z() else if (axis == "x") Vector.X() else Vector.Y());
    return stock.placed(plane.location());
  }

  public static function dowel(p:ConcreteJoint):Part
    return cylinder(p.axis, ConcreteJoint.diameter / 2, ConcreteJoint.embed, Vector());

  public static function column(c:materia.bim.core.Column):ConcreteBox
    return ConcreteBox(c.left(), c.south(), c.bottom, c.left() + c.width, c.south() + c.depth, c.bottom + c.height);

  public static function drilled(box:ConcreteBox, pins:Array<ConcreteJoint>, ?beam:materia.bim.core.Beam,
      ?anchors:Array<materia.framing.FrameBearing>):Part {
    final stock = if (box.path != null) Part.prism([for (v in box.path) Vector(v.x - box.west, v.y - box.south, 0)], 0,
      box.top - box.bottom) else if (beam == null) Part.box(box.east - box.west, box.north - box.south,
      box.top - box.bottom, Min, Min, Min) else AnchorGeometry.drilledBeam(beam, anchors ?? []);
    defer stock.close();
    final tools:Array<Part> = [];
    defer close(tools);
    for (p in pins) {
      if (box.contains(p.x, p.y, 0) && p.z >= box.bottom && p.z <= box.top) {
        tools.push(cylinder(p.axis, ConcreteJoint.hole / 2, ConcreteJoint.drill,
          Vector(p.x - box.west, p.y - box.south, p.z - box.bottom)));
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
      throw Exception("Concrete drill crosses another hole or an exposed edge");
    }
    return result;
  }

  public static function bounds(b:materia.bim.core.Beam):ConcreteBox
    return ConcreteBox(b.left, b.south, b.bottom, b.left + b.sizeX(), b.south + b.sizeY(), b.bottom + b.spec.depth);

  static function close(parts:Array<Part>):Void for (p in parts) p.close();
}
