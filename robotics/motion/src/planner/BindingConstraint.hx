package materia.motion.planner;

enum BindingConstraintKind {
  JointVelocity;
  JointAcceleration;
  JointJerk;
  SpeedCap;
}

/** Constraint that sets a reference timing span's path-speed bound. */
class BindingConstraint {
  /** -1 identifies an authored speed cap. */
  public final jointIndex:Int;

  public function new(public final spanIndex:Int, jointIndex:Int, public final kind:BindingConstraintKind,
      public final limit:Float) {
    this.jointIndex = jointIndex;
  }
}
