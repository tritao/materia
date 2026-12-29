package materia.collision;

/** A declared rule between two bodies (-1: the world) or two objects of a `CollisionDescription`, with its reason. */
class DescribedRule {

  public function new(public final a:Int, public final b:Int, public final rule:CollisionPairRule,
      public final reason:CollisionPairStatus) {}
}
