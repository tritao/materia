package materia.robot.simulation;

/** Shared, explicit contact assumptions for hard machine fixtures and replaceable grip pads. */
class SimulatedContactSurfaces {
  /** Matches MuJoCo's 2*dt floor at a 0.25 ms drive substep. This is a simulation assumption. */
  public static inline final HARD_FIXTURE_TIME_CONSTANT:Float = 0.0005;
  public static function robotPart():materia.robot.model.CollisionShape.ContactSurface return materia.robot
    .model.CollisionShape.ContactSurface(null,
    0,
    HARD_FIXTURE_TIME_CONSTANT,
    1);
  public static function gripperFinger(frictionCoefficient:Float):materia.robot.model.CollisionShape.ContactSurface {
    if (!(frictionCoefficient > 0)
      || !Math.isFinite(frictionCoefficient)) {
      throw "Gripper pad friction must be finite and positive";
    }
    return materia.robot.model.CollisionShape.ContactSurface([frictionCoefficient, 0, 0],
      3,
      HARD_FIXTURE_TIME_CONSTANT,
      1);
  }
  public static function environmentPart(filter:nativekit.sim.SimContactFilter =
    nativekit.sim.SimContactFilter.Layers):nativekit.sim.SimContactSurface return nativekit.sim.SimContactSurface(null,
    0,
    HARD_FIXTURE_TIME_CONSTANT,
    1,
    filter);
}
