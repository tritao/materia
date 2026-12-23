package motionkit.robot;

import motionkit.kinematics.IkTolerance;
import robotkit.manipulation.IkOptions;

/** Options helper shared by the redundancy parameterizations. */
class RedundancyPoses {
  public static function options(tolerance:IkTolerance):IkOptions return new IkOptions(tolerance.position,
    tolerance.orientation,
    tolerance.maxIterations,
    tolerance.damping);
}
