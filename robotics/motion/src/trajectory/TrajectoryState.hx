package materia.motion.trajectory;

/** Analytic state of a native polynomial trajectory at one instant. */
class TrajectoryState {

  public function new(public final positions:Array<Float>, public final velocities:Array<Float>,
      public final accelerations:Array<Float>, public final jerks:Array<Float>) {}
}
