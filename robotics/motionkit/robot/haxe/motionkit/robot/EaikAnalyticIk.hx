package motionkit.robot;
import MotionKitNative;
import TrajectoryCore;
import motionkit.kinematics.SixAxisConfiguration;
import motionkit.path.OrientationPolicy;
import motionkit.robot.AnalyticIk.AnalyticBranch;
import robotkit.manipulation.KinematicGroup;
import spatialkit.Transform3;

/** Exact compiled-chain inverse with physical geometric labels and periodic turns. */
class EaikAnalyticIk implements AnalyticIk {
  public final chain:EaikChain;
  public final configuration:EaikConfiguration;
  final lifts:JointLifts;
  public function new(group:KinematicGroup) {
    chain = new EaikChain(group);
    var built:EaikConfiguration;
    try built = new EaikConfiguration(chain) catch (error:Exception) {
      chain.dispose();
      throw error;
    }
    configuration = built;
    lifts = new JointLifts(group, [for (i in 0...group.group.count()) !group.external[i]]);
  }
  public function family():String return "EAIK";
  public function jointCount():Int return chain.group.group.count();
  public function forward(q:Array<Float>):Transform3 return chain.group.tcpPose(q);
  public function branches(target:Transform3, seed:Array<Float>, ?freedom:OrientationPolicy):Array<AnalyticBranch> {
    if (!ToolFreedom.isFull(freedom)) throw "EAIK requires a sampled fixed tool orientation";
    var result = MotionKitNative.mk_eaik_inverse_labelled(chain.solver,
      configuration.native,
      chain.localTarget(target, seed),
      [for (j in chain.armIndices) seed[j]],
      32);
    if (result.status != TrajectoryCoreConstants.MK_OK) throw 'EAIK inverse failed: ${result.status}';
    var answers:Array<AnalyticBranch> = [];
    for (i in 0...result.out_count) {
      var raw = result.out_solutions[i], q = seed.copy(), arm = [for (j in 0...6) raw.get_joints(j)];
      var branch = raw.get_branch();
      for (j in 0...6) q[chain.armIndices[j]] = arm[j];
      for (lift in lifts.enumerate(q)) {
        answers.push(new AnalyticBranch(lift.q,
          branch,
          raw.get_singular() != 0,
          true,
          SixAxisConfiguration.of("EAIK", branch, [for (j in chain.armIndices) lift.q[j]])));
      }
    }
    answers.sort((a, b) -> std.Comparison.compare(a.branch, b.branch));
    return answers;
  }
}
