package materia.motion.robot;
import materia.motion.kinematics.AffineJointMap;
import materia.motion.kinematics.IkTolerance;
import materia.motion.kinematics.KinematicsSolver;
import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.Twist6;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.AnalyticIk.AnalyticBranch;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Compiled 6R exact inverse; the model supplies FK and differential kinematics. */
class EaikKinematics implements KinematicsSolver implements AnalyticIk {
  public final manipulator:KinematicGroup;
  public final analytic:EaikAnalyticIk;
  final differential:ManipulatorKinematics;
  public function new(group:KinematicGroup) {
    manipulator = group;
    analytic = EaikAnalyticIk(group);
    differential = ManipulatorKinematics(group);
  }
  public function affineMap():Null<AffineJointMap> return null;
  public function fork():KinematicsSolver return EaikKinematics(manipulator);
  public function family():String return analytic.family();
  public function jointCount():Int return analytic.jointCount();
  public function forward(q:Array<Float>):Transform3 return analytic.forward(q);
  public function branches(target:Transform3,
      seed:Array<Float>, ?freedom:OrientationPolicy):Array<AnalyticBranch> return analytic.branches(target,
    seed,
    freedom);
  static function distance(q:Array<Float>, seed:Array<Float>):Float {
    var sum = 0.0;
    for (i in 0...q.length) sum += (q[i] - seed[i]) * (q[i] - seed[i]);
    return sum;
  }
  public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    if (!ToolFreedom.isFull(freedom)) return differential.solvePose(target, seed, tolerance, freedom);
    final candidates = branches(target, seed, freedom);
    candidates.sort((a, b) -> {
      final delta = distance(a.q, seed) - distance(b.q, seed);
      return if (delta < 0) -1 else if (delta > 0) 1 else a.branch - b.branch;
    });
    return candidates.length == 0 ? null : candidates[0].q;
  }
  public function sampleCandidates(target:Transform3,
      maxCount:Int, tolerance:IkTolerance, ?freedom:OrientationPolicy):Array<Array<Float>> {
    if (maxCount < 0) throw "EAIK candidate count must be non-negative";
    if (maxCount == 0) return [];
    if (!ToolFreedom.isFull(freedom)) return differential.sampleCandidates(target, maxCount, tolerance, freedom);
    final seed = [for (_ in 0...jointCount()) 0.0];
    final candidates = branches(target, seed, freedom);
    candidates.sort((a, b) -> {
      final delta = distance(a.q, seed) - distance(b.q, seed);
      return if (delta < 0) -1 else if (delta > 0) 1 else a.branch - b.branch;
    });
    return [for (branch in candidates.slice(0, maxCount)) branch.q];
  }
  public function solveDifferential(q:Array<Float>,
      twist:Twist6,
      ?redundancyRate:Array<Float>,
      ?freedom:OrientationPolicy):Null<Array<Float>> return differential.solveDifferential(q,
    twist,
    redundancyRate,
    freedom);
  public function solvePath(request:PathRequest):Array<Null<Array<Float>>> {
    // A single pose has no path to choose.
    if (request.distances.length < 2) return request.followPointByPoint(this);
    final curve = StructuredJointPathPlanner.forGroup(manipulator).planSamples(request);
    return [for (q in curve.q) q.copy()];
  }
}
