import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.ManipulatorKinematics;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Transform3;

class CandidateSeedTests {
  static var checks = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  public static function main():Void {
    for (count in [3, 6, 7]) {
      final model = RobotModel('seed-coverage-$count');
      final links = [for (i in 0...count + 1) model.addLink(Link('link-$i'))];
      for (i in 0...count) {
        final joint = model.addJoint(Joint('joint-$i', JointType.Revolute, links[i], links[i + 1]));
        joint.limits.lower = -1;
        joint.limits.upper = 1;
      }
      final frame = model.addFrame(Frame("tip", links[count]));
      final solver = SeedRecorder(KinematicGroup(model, links[0].id, frame.id));
      final requested = count == 3 ? 1 : 12;
      final limit = if (count == 3) 27 else if (count == 6) 96 else 32;
      solver.sampleCandidates(Transform3(0, 0, 0, 0, 0, 0, 1), requested, IkTolerance());
      check(solver.seeds.length == limit + 2 * count, "the bounded seed budget and near-end probes are applied");
      final unique = Map<String, Bool>();
      for (i in 0...limit) unique.set(solver.seeds[i].join(":"), true);
      var distinct = 0;
      for (_ in unique.keys()) distinct++;
      check(distinct == limit, "Product seeds never repeat; the three-joint lattice stays complete");
      for (joint in 0...count) {
        var low = 0;
        var middle = 0;
        var high = 0;
        for (i in 0...limit) {
          final value = solver.seeds[i][joint];
          if (value == -0.5) low++;
          else if (value == 0) middle++;
          else if (value == 0.5) high++;
          else throw "Product seed is outside the original three levels";
        }
        check(low > 0 && middle > 0 && high > 0, 'Budgeted discovery covers every level of joint $joint');
      }
    }
    final sevenAxis = RobotModel("seed-coverage-seven-axis");
    final sevenLinks = [for (i in 0...8) sevenAxis.addLink(Link('seven-link-$i'))];
    for (i in 0...7) {
      final joint = sevenAxis.addJoint(Joint('seven-joint-$i', JointType.Revolute, sevenLinks[i], sevenLinks[i + 1]));
      joint.limits.lower = -1;
      joint.limits.upper = 1;
    }
    final sevenFrame = sevenAxis.addFrame(Frame("seven-tip", sevenLinks[7]));
    final screen = SeedRecorder(KinematicGroup(sevenAxis, sevenLinks[0].id, sevenFrame.id));
    screen.sampleCandidates(Transform3(0, 0, 0, 0, 0, 0, 1), 1, IkTolerance());
    check(screen.seeds.length == 8 + 14, "A redundant-arm feasibility screen uses eight seeds and endpoint probes");
    println('Candidate seed tests passed ($checks assertions)');
  }
}

private class SeedRecorder extends ManipulatorKinematics {
  public final seeds:Array<Array<Float>> = [];
  public function new(group:KinematicGroup) super(group);
  override public function solvePose(target:Transform3,
      seed:Array<Float>, tolerance:IkTolerance, ?freedom:OrientationPolicy):Null<Array<Float>> {
    seeds.push(seed.copy());
    return null;
  }
}
