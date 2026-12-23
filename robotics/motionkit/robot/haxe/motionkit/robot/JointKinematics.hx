package motionkit.robot;

import motionkit.kinematics.AffineJointMap;
import motionkit.kinematics.IkTolerance;
import motionkit.kinematics.KinematicsSolver;
import motionkit.kinematics.PathRequest;
import motionkit.kinematics.Twist6;
import motionkit.path.OrientationPolicy;
import spatialkit.Transform3;

/** Joint-program planning for machines without a Cartesian tool frame. */
class JointKinematics implements KinematicsSolver {
  final count:Int;
  public function new(count:Int) {
    if (count < 1) throw "Joint kinematics needs at least one joint";
    this.count = count;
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
