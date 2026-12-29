package materia.machine.hmi;

import materia.cad.modeling.Footprint;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.Dimension;
import materia.cad.parametric.recording.DocumentBuilder;

/** Geometry and placement of a cylinder rotated from +Z about `axis` by `angle`, then translated to `position`. */
typedef TurnedCylinderSpec = {
  radius:Float,
  length:Float,
  axis:Vector,
  angle:Float,
  position:Vector
}

/**
 * Placement helpers for recording an enclosure part as labelled parametric features. Primitives sit at their origin
 * corner and point along +Z, so a placement is a translate and a sideways hole tool is a rotate then a translate.
 */
class PanelRecorder {

  public function new(public final b:DocumentBuilder) {}

  public function boxAt(text:String, x0:Float, y0:Float, z0:Float, w:Float, h:Float, d:Float):Feature
    return b.label(b.translate(b.label(b.box(w, h, d), text + " box"), x0, y0, z0), text);

  public function cylinderZ(text:String, radius:Float, z0:Float, z1:Float, x:Float, y:Float):Feature
    return b.label(b.translate(b.label(b.cylinder(radius, z1 - z0), text + " cylinder"), x, y, z0), text);

  /** A cylinder turned from +Z onto `spec.axis` by `spec.angle`, then placed at `spec.position`. */
  public function cylinderTurned(text:String, spec:TurnedCylinderSpec):Feature {
    final solid = b.label(b.cylinder(spec.radius, spec.length), text + " cylinder");
    final turned = b.label(b.rotate(solid, Vector(), spec.axis, spec.angle), text + " turn");
    return b.label(b.translate(turned, spec.position.x, spec.position.y, spec.position.z), text);
  }

  /** A footprint extruded from z0 to z1, centred at (x, y). */
  public function footprint(text:String, shape:Footprint, x:Float, y:Float, z0:Float, z1:Float):Feature
    return switch shape {
      case Circle(diameter): cylinderZ(text, diameter / 2, z0, z1, x, y);
      case Rect(w, h): boxAt(text, x - w / 2, y - h / 2, z0, w, h, z1 - z0);
      case Shifted(inner, dx, dy): footprint(text, inner, x + dx, y + dy, z0, z1);
      case _: throw "Unknown footprint";
    };

  /** A rounded rectangle centred on the axis, extruded from z0 to z1. */
  public function rounded(text:String, width:Dimension, height:Dimension, radius:Dimension, z0:Float,
      z1:Float):Feature {
    final plane = Plane(Vector(0, 0, z0), Vector.X(), Vector.Z());
    final profile = b.label(b.roundedRectangle(width, height, radius, plane), text + " profile");
    return b.label(b.extrude(profile, z1 - z0), text);
  }

  public function fuse(text:String, a:Feature, tool:Feature):Feature return b.label(b.add(a, tool), text);

  public function cut(text:String, a:Feature, tool:Feature):Feature return b.label(b.subtract(a, tool), text);
}
