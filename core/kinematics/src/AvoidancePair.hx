package materia.kinematics;

import materia.spatial.Vec3;

/** Safety margin `ds` and influence distance `di` for an `AvoidancePair`. */
typedef AvoidanceMargins = {
  safety:Float,
  influence:Float
}

/**
 * Two bodies within the influence distance of each other (COLLISION.md
 * CL-D4, CL5), as a collision world reports them: the closest points on each
 * (world frame), the unit normal from `a` toward `b`, the signed distance,
 * and the pair's safety margin `ds` and influence distance `di`. A side that
 * is not a body of the solved model (the environment, another robot) is -1:
 * it does not move with the solve.
 */
struct AvoidancePair implements Hashable {
  public final safety:Float;
  public final influence:Float;

  public function new(public final bodyA:Int,
      public final bodyB:Int,
      public final pointA:Vec3,
      public final pointB:Vec3,
      public final normal:Vec3,
      public final distance:Float,
      margins:AvoidanceMargins) {
    safety = margins.safety;
    influence = margins.influence;
    if (!(influence > safety) || safety < 0) throw "An avoidance pair needs 0 <= ds < di";
  }
}
