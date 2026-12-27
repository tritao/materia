package cadkit.modeling;

/** Right-handed workplane. xDirection and normal must be perpendicular. */
struct Plane implements Hashable {
  public final origin:Vector;
  public final xDirection:Vector;
  public final yDirection:Vector;
  public final normal:Vector;

  public function new(origin:Vector, xDirection:Vector, normal:Vector) {
    this.origin = origin;
    this.xDirection = xDirection.normalized();
    this.normal = normal.normalized();
    if (Math.abs(this.xDirection.dot(this.normal)) > 1e-10) throw "plane axes must be perpendicular";
    yDirection = this.normal.cross(this.xDirection).normalized();
  }

  /**
   * The plane through three points: its origin is `a`, its x direction runs from `a` towards `b`, and its normal follows the
   * right-hand rule from `a` to `b` to `c`. Throws when the points are in a line.
   */
  public static function through(a:Vector, b:Vector, c:Vector):Plane {
    var along = b.subtract(a), across = c.subtract(a);
    var normal = along.cross(across);
    if (along.length() < 1e-12
      || normal.length() < 1e-9 * Math.max(1, along.length() * across.length())) {
      throw "a plane needs three points that are not in a line";
    }
    return new Plane(a, along, normal);
  }

  /**
   * The plane at `point` perpendicular to `direction` (an edge's tangent there, say). Its x direction is `reference` made
   * perpendicular to `direction`; with none given, the world axis that `direction` is least aligned with.
   */
  public static function normalTo(point:Vector, direction:Vector, ?reference:Vector):Plane {
    var normal = direction.normalized();
    var seed = reference;
    if (seed == null) {
      var axes = [Vector.X(), Vector.Y(), Vector.Z()];
      var best = axes[0];
      for (axis in axes) {
        if (Math.abs(axis.dot(normal)) < Math.abs(best.dot(normal))) best = axis;
      }
      seed = best;
    }
    var inPlane = seed.subtract(normal.scale(seed.dot(normal)));
    if (inPlane.length() < 1e-9) throw "the reference direction is along the plane's normal";
    return new Plane(point, inPlane, normal);
  }

  public static function XY():Plane {
    return new Plane(new Vector(), Vector.X(), Vector.Z());
  }

  public static function XZ():Plane {
    return new Plane(new Vector(), Vector.X(), Vector.Y().scale(-1));
  }

  public static function YZ():Plane {
    return new Plane(new Vector(), Vector.Y(), Vector.X());
  }

  public function offset(distance:Float):Plane {
    return new Plane(origin.add(normal.scale(distance)), xDirection, normal);
  }

  public function toWorld(local:Vector):Vector {
    return origin.add(xDirection.scale(local.x)).add(yDirection.scale(local.y)).add(normal.scale(local.z));
  }

  public function toLocal(world:Vector):Vector {
    var v = world.subtract(origin);
    return new Vector(v.dot(xDirection), v.dot(yDirection), v.dot(normal));
  }

  public function location():Location {
    return new Location(this);
  }
}
