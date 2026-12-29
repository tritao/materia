package materia.motion.robot;

/** Smooth redundancy geometry shared by refinement and differentiation. */
interface RedundancyCurve {
  public function evaluate(distance:Float):materia.motion.robot.RedundancySpline.SplineSample;
}
