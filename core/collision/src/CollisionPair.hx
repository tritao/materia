package materia.collision;

/** Two collision objects, the lower id first, with the bodies they are on (-1: the world). */
struct CollisionPair implements Hashable {

  public function new(public final a:Int, public final b:Int, public final bodyA:Int, public final bodyB:Int) {}
}
