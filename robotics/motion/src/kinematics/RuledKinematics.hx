package materia.motion.kinematics;

/** Kinematics that can certify both wire station points, in the motion frame. */
interface RuledKinematics extends KinematicsSolver {
  function stationPoints(q:Array<Float>):Array<Float>;
  function ruledProblem(q:Array<Float>):Null<String>;
  /**
   * Check the whole straight paired-station span between these joint
   * configurations, including interior spring slack.
   */
  function linearSpanProblem(start:Array<Float>, end:Array<Float>):Null<String>;
}
