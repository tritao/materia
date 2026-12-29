package materia.motion.robot;

import materia.motion.kinematics.IkTolerance;
import materia.robot.manipulation.IkOptions;

/** Options helper shared by the redundancy parameterizations. */
class RedundancyPoses {
  public static function options(tolerance:IkTolerance):IkOptions return IkOptions(tolerance.position,
    tolerance.orientation,
    tolerance.maxIterations,
    tolerance.damping);
}
