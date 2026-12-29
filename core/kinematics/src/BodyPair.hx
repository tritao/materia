package materia.kinematics;

/** Two bodies of a model, the lower index first, and how they are related. */
class BodyPair {

  public function new(public final a:Int, public final b:Int, public final relation:BodyPairRelation) {}
}
