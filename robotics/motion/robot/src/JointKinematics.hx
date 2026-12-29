package materia.motion.robot;

import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.spatial.Transform3;

/** Joint-program planning for machines without a Cartesian tool frame. */
class JointKinematics implements KinematicsSolver {
  public function new(final count:Int) {
    if (count < 1) throw "Joint kinematics needs at least one joint";
  }
  public function jointCount():Int return count;
  public function affineMap():Null<AffineJointMap> return null;
  public function fork():KinematicsSolver return this;
  public function forward(q:Array<Float>):Transform3 throw "This machine exposes joint motion only";
  public function solvePose(target:Transform3, seed:Array<Float>, tolerance:IkTolerance,
      ?freedom:OrientationPolicy):Null<Array<Float>> throw "This machine exposes joint motion only";
  public function sampleCandidates(target:Transform3, maxCount:Int, tolerance:IkTolerance,
      ?freedom:OrientationPolicy):Array<Array<Float>> throw "This machine exposes joint motion only";
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> throw "This machine exposes joint motion only";
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> throw "This machine exposes joint motion only";
}
