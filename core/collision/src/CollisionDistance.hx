package materia.collision;

/** Closest witness points and unit separation normal from `a` toward `b` in world coordinates. */
typedef CollisionContactGeometry = {
  pointA:Array<Float>,
  pointB:Array<Float>,
  normal:Array<Float>
}

/**
 * A pair's closest approach in world coordinates: the objects and their
 * bodies (-1: the world), the signed distance (negative when penetrating),
 * the closest point on each object (x, y, z), and the unit normal from `a`
 * toward `b`.
 */
class CollisionDistance {
  public final pointA:Array<Float>;
  public final pointB:Array<Float>;
  public final normal:Array<Float>;

  public function new(public final a:Int,
      public final b:Int,
      public final bodyA:Int,
      public final bodyB:Int,
      public final distance:Float,
      contact:CollisionContactGeometry) {
    pointA = contact.pointA;
    pointB = contact.pointB;
    normal = contact.normal;
  }
}
