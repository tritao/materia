package materia.collision;

/** Optional interval checking with a caller-certified partition of rigidly moving bodies. */
interface RigidMotionCollisionWorld extends CollisionWorld {
  /**
   * Equal nonzero groups mean constant relative poses; zero means independent motion.
   * Pair rules, required margins and geometric uncertainty still apply.
   */
  function rigidViolations(poses:Array<Float>, margins:CollisionMargins, rigidGroups:Array<Int>,
      ?inflation:Array<Float>):Array<Bool>;
}
