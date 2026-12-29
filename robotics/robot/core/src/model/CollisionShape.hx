package materia.robot.model;

import materia.collision.CollisionGeometry;
import materia.hardware.ContactSurfaceSpec.ContactFilter;
import materia.hardware.ContactSurfaceSpec.SurfaceResponseSpec;

/**
 * How a collision shape touches others. Zero fields keep the simulator's
 * default. friction is sliding, torsional and rolling; frictionDimensions is 1
 * (frictionless), 3 (sliding), 4 (with torsional) or 6 (with rolling);
 * contactTimeConstant (s) and contactDampingRatio set how stiff and how damped
 * the soft contact is.
 */
class ContactSurface {
  public var friction:Array<Float>;

  public function new(?friction:Array<Float>,
      public var frictionDimensions:Int = 0,
      public var contactTimeConstant:Float = 0.0,
      public var contactDampingRatio:Float = 0.0) {
    this.friction = friction ?? [0.0, 0.0, 0.0];
  }

  public function validate():Null<String> {
    if (friction == null || friction.length != 3) return "contact friction needs three values";
    for (value in friction) {
      if (!Math.isFinite(value)
        || value < 0.0) {
        return "contact friction must be finite and non-negative";
      }
    }
    if (frictionDimensions != 0 && frictionDimensions != 1 && frictionDimensions != 3
      && frictionDimensions != 4 && frictionDimensions != 6) {
      return "friction dimensions must be 0, 1, 3, 4 or 6";
    }
    if (!Math.isFinite(contactTimeConstant) || contactTimeConstant < 0.0 || !Math.isFinite(contactDampingRatio)
      || contactDampingRatio < 0.0) {
      return "contact time constant and damping ratio must be finite and non-negative";
    }
    return null;
  }

  public static function fromSpec(spec:SurfaceResponseSpec):ContactSurface return ContactSurface(spec.friction,
    spec.frictionDimensions,
    spec.contactTimeConstant,
    spec.contactDampingRatio);

  public function toSpec():SurfaceResponseSpec return {
    friction: friction.copy(),
    frictionDimensions: frictionDimensions,
    contactTimeConstant: contactTimeConstant,
    contactDampingRatio: contactDampingRatio
  };
}

/** Which contacts a collision shape takes part in. */
typedef ShapeContact = ContactFilter;

/** One collision shape, posed in its link's frame. */
class CollisionShape {
  public var inflation:Float = 0.0;
  /** Source identity, such as a CAD occurrence id. */
  public var name:String = "";
  public var position:Array<Float>;
  /** Unit quaternion in x, y, z, w order. */
  public var rotation:Array<Float>;
  /** Contact surface; null keeps the simulator's defaults. */
  public var surface:Null<ContactSurface> = null;
  public var contact:ShapeContact = ShapeContact.Layers;

  public function new(public var geometry:CollisionGeometry, ?position:Array<Float>, ?rotation:Array<Float>) {
    if (geometry == null) throw "Collision shape geometry is required";
    this.position = position ?? [0.0, 0.0, 0.0];
    this.rotation = rotation ?? [0.0, 0.0, 0.0, 1.0];
  }

  /** Convex vertices in the link frame, including this shape's pose. */
  public function convexVertices():Array<Float> {
    final points = switch geometry {
      case Convex(value):
        value;
      case _:
        throw "Shape is not convex";
    };
    final result:Array<Float> = [];
    final qx = rotation[0];
    final qy = rotation[1];
    final qz = rotation[2];
    final qw = rotation[3];
    for (i in 0...(points.length / 3).toInt()) {
      final x = points[3 * i];
      final y = points[3 * i + 1];
      final z = points[3 * i + 2];
      final tx = 2 * (qy * z - qz * y);
      final ty = 2 * (qz * x - qx * z);
      final tz = 2 * (qx * y - qy * x);
      result.push(position[0] + x + qw * tx + qy * tz - qz * ty);
      result.push(position[1] + y + qw * ty + qz * tx - qx * tz);
      result.push(position[2] + z + qw * tz + qx * ty - qy * tx);
    }
    return result;
  }

  /** Returns why the shape is invalid, or null when it is valid. */
  public function validate():Null<String> {
    if (!Math.isFinite(inflation) || inflation < 0.0) return "collision inflation must be finite and non-negative";
    if (geometry == null) return "collision geometry is required";
    final sizes = switch geometry {
      case Box(x, y, z):
        [x, y, z];
      case Sphere(radius):
        [radius];
      case Capsule(radius, half), Cylinder(radius, half):
        [radius, half];
      case Convex(points):
        if (points == null
          || points.length < 12 || points.length % 3 != 0) {
          return "convex collision needs at least four XYZ points";
        }
        for (value in points) {
          if (!Math.isFinite(value)) return "convex collision points must be finite";
        }
        [];
      case Mesh(_, _), HeightField(_, _, _, _, _), HalfSpace(_, _, _, _):
        return "scene geometry is not accepted on a link";
    };
    for (size in sizes) {
      if (!Math.isFinite(size)
        || size <= 0.0) {
        return "collision shape sizes must be finite and positive";
      }
    }
    if (position == null || position.length != 3) return "collision shape position needs three values";
    for (value in position) {
      if (!Math.isFinite(value)) return "collision shape position must be finite";
    }
    if (rotation == null || rotation.length != 4) return "collision shape rotation needs four values";
    var norm = 0.0;
    for (value in rotation) {
      if (!Math.isFinite(value)) return "collision shape rotation must be finite";
      norm += value * value;
    }
    if (Math.abs(norm - 1.0) > 1e-6) return "collision shape rotation must be a unit quaternion";
    final surfaceValue = surface;
    return surfaceValue?.validate();
  }
}
