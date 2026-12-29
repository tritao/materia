import materia.motion.kinematics.IkTolerance;
import materia.motion.path.OrientationPolicy;
import materia.motion.robot.ManipulatorKinematics;
import materia.motion.robot.RevoluteReachBound;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class RevoluteReachBoundTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  public static function main():Void {
    final model = RobotModel("reach-bound");
    final links = [for (i in 0...6) model.addLink(Link('link-$i'))];
    final kinds = [JointType.Fixed, JointType.Revolute, JointType.Fixed, JointType.Continuous, JointType.Fixed];
    for (i in 0...5) {
      final joint = model.addJoint(Joint('joint-$i', kinds[i], links[i], links[i + 1]));
      joint.parentFramePosition = [0.1, 0.02, 0.03];
      joint.childFramePosition = [-0.02, 0.01, 0.04];
      joint.parentFrameRotation = Quat.fromRollPitchYaw(0.1, 0.2, 0.3).toArray();
      joint.childFrameRotation = Quat.fromRollPitchYaw(-0.2, 0.1, -0.3).toArray();
    }
    final flange = model.addFrame(Frame("flange", links[5]));
    flange.position = [0.08, -0.02, 0.05];
    final group = KinematicGroup(model,
      links[0].id,
      flange.id,
      null,
      Transform3.from(Vec3(0.04, 0.03, 0.02), Quat.fromRollPitchYaw(0.2, -0.1, 0.4)));
    final bound = RevoluteReachBound.of(group);
    check(bound != null, "revolute chain has a bound");
    if (bound == null) throw "expected revolute chain reach bound";
    for (i in 0...41) {
      for (j in 0...41) {
        final pose = group.tcpPose([-Math.PI + i * Math.PI / 20, -Math.PI + j * Math.PI / 20]);
        check(!bound.excludes(pose, 0, 0, true), "fixed spans and rotated joint frames preserve full reach");
        check(!bound.excludes(pose, 0, 0, false), "free orientation never excludes generated TCP");
        final spun = Transform3.from(pose.translation(), pose.rotation().multiply(Quat.fromRollPitchYaw(0, 0, 0.7)));
        check(!bound.excludes(spun, 0, 0, false, true), "free tool spin retains generated TCP");
      }
    }
    final far = Transform3.from(Vec3(10, 0, 0), Quat.identity());
    check(bound.excludes(far, 0.001, 0.001, true), "distant full pose excluded");
    check(bound.excludes(far, 0.001, 0.001, false), "distant free pose excluded");
    final solver = ManipulatorKinematics(group);
    final tolerance = IkTolerance(0.00005, 0.001);
    check(solver.solvePose(Transform3(10, 0, 0, 0, 0, 0, 1), [0, 0], tolerance) == null,
      "adapter rejects unreachable pose");
    check(solver.lastFailure == "Tool pose is outside the revolute chain reach bound",
      "adapter reports geometric rejection");
    check(solver.sampleCandidates(Transform3(10, 0, 0, 0, 0, 0, 1), 12, tolerance).length == 0,
      "global discovery rejects impossible seeds");

    final simple = RobotModel("orientation-bound");
    final base = simple.addLink(Link("base"));
    final elbow = simple.addLink(Link("elbow"));
    final tip = simple.addLink(Link("tip"));
    simple.addJoint(Joint("shoulder", JointType.Revolute, base, elbow));
    final wrist = simple.addJoint(Joint("wrist", JointType.Revolute, elbow, tip));
    wrist.parentFramePosition = [0.6, 0, 0];
    final tool = simple.addFrame(Frame("tool", tip));
    tool.position = [0.4, 0, 0];
    final simpleGroup = KinematicGroup(simple, base.id, tool.id);
    final simpleBound = RevoluteReachBound.of(simpleGroup);
    if (simpleBound == null) throw "expected simple revolute reach bound";
    final reversed = Transform3.from(Vec3(1, 0, 0), Quat.fromRollPitchYaw(0, 0, Math.PI));
    check(simpleBound.excludes(reversed, 0, 0, true), "orientation places wrist outside reach");
    check(!simpleBound.excludes(reversed, 0, 0, false), "free orientation retains reachable TCP");
    check(!simpleBound.excludes(reversed, 0, 0, false, true), "free spin retains perpendicular tool offset");
    check(!simpleBound.excludes(simpleGroup.tcpPose([0, 0]), 0, 0, true), "straight boundary accepted");
    final outside = Transform3.from(Vec3(1.0001, 0, 0), Quat.identity());
    check(!simpleBound.excludes(outside, 0.0002, 0, true), "position tolerance enlarges bound");
    final axialTool = simple.addFrame(Frame("axial-tool", tip));
    axialTool.position = [0, 0, 0.4];
    final axial = RevoluteReachBound.of(KinematicGroup(simple, base.id, axialTool.id));
    if (axial == null) throw "expected axial revolute reach bound";
    final axisAway = Transform3.from(Vec3(0.8, 0, 0), Quat.fromRollPitchYaw(0, -Math.PI / 2, 0));
    check(!axial.excludes(axisAway, 0, 0, false), "unrestricted orientation retains TCP sphere");
    check(axial.excludes(axisAway, 0, 0, false, true), "fixed tool axis excludes unreachable wrist");
    final sliding = RobotModel("sliding");
    final rail = sliding.addLink(Link("rail"));
    final carriage = sliding.addLink(Link("carriage"));
    sliding.addJoint(Joint("slide", JointType.Prismatic, rail, carriage));
    final slidingTool = sliding.addFrame(Frame("sliding-tool", carriage));
    check(RevoluteReachBound.of(KinematicGroup(sliding, rail.id, slidingTool.id)) == null,
      "prismatic chain keeps unrestricted solver behavior");
    check(RevoluteReachBound.of(KinematicGroup(simple, base.id, tool.id, tool.id)) == null,
      "moving work frame keeps unrestricted solver behavior");
    projectedPrefixes();
    println('Revolute reach bound tests passed ($assertions assertions)');
  }

  static function projectedPrefixes():Void {
    for (variant in 0...3) {
      final model = RobotModel('projected-prefix-$variant');
      final links = [for (i in 0...7) model.addLink(Link('link-$i'))];
      final offsets = [
        [0.0, 0, 0.1],
        [0.0, 0.135, 0],
        [0.0, -0.12, 0.425],
        [0.0, 0, 0.392],
        [0.0, 0.109, 0],
        [0.0, 0, 0.095]
      ];
      final axes = [[0.0, 0, 1], [0.0, 1, 0], [0.0, 1, 0], [1.0, 0, 0], [0.0, 1, 0], [0.0, 0, 1]];
      if (variant == 1) axes[2] = [0.3, 0.95, 0.2];
      for (i in 0...6) {
        final joint = model.addJoint(Joint('joint-$i', JointType.Revolute, links[i], links[i + 1]));
        joint.axis = Vec3.fromArray(axes[i]).normalized().toArray();
        joint.parentFramePosition = offsets[i];
        if (variant == 2) {
          joint.childFramePosition = [0.01, -0.02, 0.03];
          joint.childFrameRotation = Quat.fromRollPitchYaw(0.1, 0.2, -0.3).toArray();
        }
      }
      final frame = model.addFrame(Frame("tip", links[6]));
      frame.position = [0, 0.08, 0];
      final group = KinematicGroup(model, links[0].id, frame.id);
      final bound = RevoluteReachBound.of(group);
      if (bound == null) throw 'expected projected prefix reach bound ($variant)';
      for (sample in 0...2000) {
        final q = [for (joint in 0...6) Math.sin((sample + 1) * (joint + 2) * 0.617) * Math.PI];
        final actual = group.tcpPose(q);
        check(!bound.excludes(actual, 0, 0, true), 'Projected prefix retains full FK pose ($variant)');
        check(!bound.excludes(actual, 0, 0, false, true), 'Projected prefix retains axis FK pose ($variant)');
      }
      if (variant == 0) {
        check(bound.excludes(Transform3.from(Vec3(1.1, 0.08, 0.1), Quat.identity()), 0, 0, true),
          "Axial offsets cancel: reject a pose inside the old triangle-only sphere");
      }
    }
  }
}
