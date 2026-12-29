package materia.motion.trajectory;

import materia.trajectory.validation.ValidationGuarantee;

/** Per-check validation claims; sampled checks are not continuous proofs. */
class ValidationGuarantees {
  /** Clearance against the cell (COLLISION.md CL4b); unchecked without a clearance world. */
  public final collision:ValidationGuarantee;

  public function new(public final jointPosition:ValidationGuarantee,
      public final jointVelocity:ValidationGuarantee,
      public final jointAcceleration:ValidationGuarantee,
      public final jerk:ValidationGuarantee,
      public final continuity:ValidationGuarantee,
      public final taskSpace:ValidationGuarantee,
      collision:ValidationGuarantee) {
    this.collision = collision;
  }
}
