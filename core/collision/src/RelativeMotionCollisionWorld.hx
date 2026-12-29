package materia.collision;

/** Optional interval queries with caller-certified bounds on pair separation in a common rigid frame. */
interface RelativeMotionCollisionWorld extends RigidMotionCollisionWorld {
  /**
   * bodyPairs holds two ids per pair; relativeInflation is set-major, one bound per pair.
   * Unlisted pairs keep their independent body bounds; all geometry and pair policies remain checked.
   */
  function relativeViolations(poses:Array<Float>, margins:CollisionMargins, bodyPairs:Array<Int>,
      relativeInflation:Array<Float>, ?inflation:Array<Float>):Array<Bool>;
}
