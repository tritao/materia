package tests;

import kinematicskit.KinematicSnapshot;
import kinematicskit.KinematicState;
import kinematicskit.RootMotion;
import robotkit.core.RobotCommand;
import robotkit.kinematics.RobotKinematics;
import robotkit.manipulation.IkOptions;
import robotkit.manipulation.Manipulator;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointCoupling;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** M2 acceptance tests for robotkit.manipulation: Manipulator, Jacobian, IK, Manipulator. */
class KinematicsTests {
  static var assertions = 0;

  public static function run():Int {
    assertions = 0;
    testPlanar2RClosedForm();
    testUR5StyleZeroPose();
    testJacobianNumericVsAnalytic();
    testIKRecoversReachableTargets();
    testIKReportsNonConvergence();
    testToJointTargetsThroughSimulatedRobot();
    testWholeModelMatchesChain();
    testCoupledArm();
    testSummedFollower();
    testSolveWithMovingBase();
    println('RobotKit kinematics tests passed ($assertions assertions)');
    return assertions;
  }

  static function testPlanar2RClosedForm():Void {
    var fixture = build2RFixture(1.0, 0.7);
    var samples = [[0.0, 0.0], [0.4, -0.9], [-1.2, 0.6], [Math.PI * 0.5, Math.PI * 0.25]];
    for (sample in samples) {
      var fk = fixture.arm.forwardKinematics(sample);
      var q1 = sample[0], q2 = sample[1];
      var expectedX = 1.0 * Math.cos(q1) + 0.7 * Math.cos(q1 + q2);
      var expectedY = 1.0 * Math.sin(q1) + 0.7 * Math.sin(q1 + q2);
      check(approx(fk.translation().x, expectedX, 1e-9) && approx(fk.translation().y, expectedY, 1e-9)
        && approx(fk.translation().z,
        0.0,
        1e-9),
        "2R planar arm FK matches the closed-form position");
      var rpy = fk.rotation().toRollPitchYaw();
      check(approx(Pose2WrapDiff(rpy.yaw, q1 + q2), 0.0, 1e-9), "2R planar arm FK yaw matches q1 + q2");
    }
  }

  static function testUR5StyleZeroPose():Void {
    var fixture = buildUR5Fixture();
    var zero = [for (_ in 0...6) 0.0];
    var fk = fixture.arm.forwardKinematics(zero);
    var expected = Vec3.zero();
    for (offset in fixture.zeroPoseOffsets) expected = expected.add(offset);
    check(approx(fk.translation().x, expected.x, 1e-9) && approx(fk.translation().y, expected.y, 1e-9)
      && approx(fk.translation().z,
      expected.z,
      1e-9),
      "UR5-style 6R arm FK at zero pose matches the summed published link offsets");
    check(fk.rotation().angularDistance(Quat.identity()) < 1e-9, "UR5-style 6R arm has no net rotation at zero pose");
    check(fixture.arm.dofCount() == 6, "UR5-style fixture exposes six degrees of freedom");
  }

  static function testJacobianNumericVsAnalytic():Void {
    var fixture = buildUR5Fixture();
    var q = [0.3, -0.5, 0.8, -0.2, 0.6, -0.4];
    var analytic = fixture.arm.jacobian(q);
    var eps = 1e-6;
    for (i in 0...6) {
      var plus = q.copy();
      plus[i] += eps;
      var minus = q.copy();
      minus[i] -= eps;
      var fkPlus = fixture.arm.forwardKinematics(plus);
      var fkMinus = fixture.arm.forwardKinematics(minus);
      var linear = fkPlus.translation().sub(fkMinus.translation()).scale(1.0 / (2.0 * eps));
      var angular = logMap(fkMinus.rotation(), fkPlus.rotation()).scale(1.0 / (2.0 * eps));
      check(approx(analytic[0][i], linear.x, 1e-6) && approx(analytic[1][i], linear.y, 1e-6) && approx(analytic[2][i],
        linear.z,
        1e-6),
        'Analytic Jacobian linear column $i matches the numeric central difference');
      check(approx(analytic[3][i], angular.x, 1e-6) && approx(analytic[4][i], angular.y, 1e-6) && approx(analytic[5][i],
        angular.z,
        1e-6),
        'Analytic Jacobian angular column $i matches the numeric central difference');
    }
  }

  static function testIKRecoversReachableTargets():Void {
    var fixture = buildUR5Fixture();
    var group = fixture.arm.group;
    var rng = new Rng(2026);
    for (trial in 0...6) {
      var qTrue = [for (_ in 0...6)(rng.next() - 0.5) * 2.0];
      var target = fixture.arm.forwardKinematics(qTrue);
      // Warm-started near the true configuration, like a real IK caller re-solving
      // from its last known joint state; a fixed cold-start seed can land in a
      // different (still valid) solution branch of this redundant-looking wrist.
      var seed = [for (i in 0...6) qTrue[i] + (rng.next() - 0.5) * 0.2];
      var result = fixture.arm.solve(target, seed, new IkOptions(1e-4, 1e-3, 100, 0.02).flange());
      check(result.converged, 'IK converges for seeded reachable target $trial');
      check(result.positionError < 1e-4, 'IK position error is within tolerance for target $trial');
      check(result.orientationError < 1e-3, 'IK orientation error is within tolerance for target $trial');
      var achieved = fixture.arm.forwardKinematics(result.q);
      check(approx(achieved.translation().x, target.translation().x, 1e-3) && approx(achieved.translation().y,
        target.translation().y,
        1e-3) && approx(achieved.translation().z,
        target.translation().z,
        1e-3),
        'IK solution forward-kinematics matches the requested target position for trial $trial');
    }
  }

  static function testIKReportsNonConvergence():Void {
    var fixture = buildUR5Fixture();
    var group = fixture.arm.group;
    var unreachable = Transform3.from(new Vec3(100.0, 100.0, 100.0), Quat.identity());
    var seed = [for (_ in 0...6) 0.0];
    var result = fixture.arm.solve(unreachable, seed, new IkOptions(1e-4, 1e-3, 25, 0.02).flange());
    check(!result.converged, "IK reports non-convergence for an unreachable target instead of throwing");
    check(result.iterations == 25, "IK non-convergence result reports the iteration budget it used");
    check(result.q.length == 6, "IK non-convergence result still returns a full joint vector");
    switch fixture.arm.trySolveIK(unreachable, seed, new IkOptions(1e-4, 1e-3, 25, 0.02).flange()) {
      case Err(NotConverged(res)):
        check(!res.converged && res.iterations == 25, "trySolveIK reports NotConverged on unreachable target");
      case other:
        throw 'expected NotConverged from trySolveIK, got $other';
    }
    switch fixture.arm.trySolveIK(unreachable, [0.0], new IkOptions(1e-4, 1e-3, 25, 0.02).flange()) {
      case Err(InvalidInput(_)):
        check(true, "trySolveIK reports InvalidInput on wrong seed length");
      case other:
        throw 'expected InvalidInput from trySolveIK, got $other';
    }
    var reachable = fixture.arm.forwardKinematics(seed);
    switch fixture.arm.trySolveIK(reachable, seed, new IkOptions(1e-4, 1e-3, 100, 0.02).flange()) {
      case Ok(res):
        check(res.converged, "trySolveIK returns Ok on reachable target");
      case Err(err):
        throw 'unexpected trySolveIK error on reachable target: $err';
    }
  }

  static function testToJointTargetsThroughSimulatedRobot():Void {
    var fixture = buildUR5Fixture();
    var manipulator = fixture.arm;
    var blueprint = RobotRuntimeCompiler.compile(fixture.model, new robotkit.profile.RobotProfile());
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("ur5-fixture",
      runtime,
      fixture.model.name,
      [for (link in fixture.model.links) link.name],
      [for (joint in fixture.model.joints) joint.name]);

    var q = [0.2, -0.3, 0.5, -0.1, 0.4, -0.2];
    var targets = manipulator.toJointTargets(q);
    check(targets.length == 6, "toJointTargets emits one target per chain joint");
    robot.submit(RobotCommand.JointTargets(targets, null));
    simulationHarness.step(Int64.ofInt(0));
    simulationHarness.step(Int64.ofInt(1));
    var snapshot = robot.snapshot();
    for (i in 0...6) check(approx(snapshot.positions.get(i), q[i], 1e-6),
      'Joint $i reaches its commanded target through RobotCommand and SimulatedRobot');
    simulationHarness.dispose();
  }

  static function testWholeModelMatchesChain():Void {
    var fixture = buildUR5Fixture();
    var model = RobotKinematics.compile(fixture.model);
    check(model.dofCount() == 6 && model.dofId(0) == "shoulder_pan_joint",
      "whole-model compile keeps authored joint order and IDs");
    var flange = model.frameIndex("flange");
    var state = new KinematicState(model);
    var snapshot = new KinematicSnapshot(model);
    var rng = new Rng(99);
    for (_ in 0...10) {
      var q = [for (_ in 0...6)(rng.next() - 0.5) * 4.0];
      for (i in 0...6) state.q[i] = q[i];
      snapshot.evaluate(state);
      var whole = snapshot.framePose(flange);
      var chain = fixture.arm.forwardKinematics(q);
      check(whole.translation().sub(chain.translation()).norm() < 1e-12
        && whole.rotation().angularDistance(chain.rotation()) < 1e-9,
        "the compiled whole model and the Manipulator agree at the flange");
    }
  }

  /** A planar arm whose third joint follows the second (ratio -0.5): two arm DOFs, three moving joints. */
  static function testCoupledArm():Void {
    var model = new RobotModel("coupled-arm");
    var links = [for (name in ["base", "l1", "l2", "l3"]) model.addLink(new Link(name))];
    for (i in 0...3) {
      var joint = model.addJoint(new Joint('j$i', JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = [i == 0 ? 0.0 : 0.5, 0.0, 0.0];
      joint.axis = [0.0, 0.0, 1.0];
      joint.limits.lower = -3.0;
      joint.limits.upper = 3.0;
    }
    model.addCoupling(new JointCoupling("follow", model.joints[1].id, model.joints[2].id, -0.5, 0.0));
    var flange = model.addFrame(new Frame("flange", links[3]));
    flange.position = [0.5, 0.0, 0.0];
    var arm = new Manipulator(model, links[0].id, flange.id);
    check(arm.dofCount() == 2 && arm.jointIds().join(",") == "j0,j1", "a coupled follower is not an arm DOF");
    var q = [0.3, 0.8];
    var pose = arm.forwardKinematics(q);
    var a1 = 0.3, a2 = 0.3 + 0.8, a3 = a2 - 0.4;
    check(approx(pose.translation().x, 0.5 * Math.cos(a1) + 0.5 * Math.cos(a2) + 0.5 * Math.cos(a3), 1e-12)
      && approx(pose.translation().y,
      0.5 * Math.sin(a1) + 0.5 * Math.sin(a2) + 0.5 * Math.sin(a3),
      1e-12),
      "the follower turns by -0.5 x its leader in the arm's FK");
    var result = arm.solve(pose, [0.1, 0.5], new IkOptions(1e-9, 1e-9, 200, 0.01).flange());
    check(result.converged && approx(result.q[1], 0.8, 1e-6), "IK through the coupling recovers the leader angle");
    check(arm.toJointTargets(q).length == 2, "joint targets go to the leaders; the runtime moves followers");
  }

  /** A third joint that follows the sum of two leaders (a differential): still two arm DOFs, and the model checks its terms. */
  static function testSummedFollower():Void {
    var model = new RobotModel("summed-arm");
    var links = [for (name in ["base", "l1", "l2", "l3"]) model.addLink(new Link(name))];
    for (i in 0...3) {
      var joint = model.addJoint(new Joint('j$i', JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = [i == 0 ? 0.0 : 0.5, 0.0, 0.0];
      joint.axis = [0.0, 0.0, 1.0];
      joint.limits.lower = -3.0;
      joint.limits.upper = 3.0;
    }
    model.addCoupling(new JointCoupling("sum-0", "j0", "j2", 0.5, 0.0));
    model.addCoupling(new JointCoupling("sum-1", "j1", "j2", -0.25, 0.1));
    check(model.validate().length == 0, "two leaders for one follower are a valid model");
    var flange = model.addFrame(new Frame("flange", links[3]));
    flange.position = [0.5, 0.0, 0.0];
    var arm = new Manipulator(model, links[0].id, flange.id);
    check(arm.dofCount() == 2 && arm.jointIds().join(",") == "j0,j1", "a follower of two leaders is not an arm DOF");
    var q = [0.3, 0.8];
    var pose = arm.forwardKinematics(q);
    var a1 = 0.3, a2 = 0.3 + 0.8, a3 = a2 + 0.5 * 0.3 - 0.25 * 0.8 + 0.1;
    check(approx(pose.translation().x, 0.5 * Math.cos(a1) + 0.5 * Math.cos(a2) + 0.5 * Math.cos(a3), 1e-12)
      && approx(pose.translation().y,
      0.5 * Math.sin(a1) + 0.5 * Math.sin(a2) + 0.5 * Math.sin(a3),
      1e-12),
      "the follower turns by the sum of its terms in the arm's FK");
    var result = arm.solve(pose, [0.1, 0.5], new IkOptions(1e-9, 1e-9, 200, 0.01).flange());
    check(result.converged && approx(result.q[0], 0.3, 1e-6) && approx(result.q[1], 0.8, 1e-6),
      "IK through both couplings recovers the leaders");
    var decoded = robotkit.model.RobotModelCodec.decode(robotkit.model.RobotModelCodec.encode(model));
    check(decoded.couplings.length == 2 && decoded.couplings[1].follower == "j2" && decoded.couplings[1].ratio == -0.25,
      "both terms survive the model's saved form");
    // The same leader twice for one follower is refused, and so is a cycle through the terms.
    model.addCoupling(new JointCoupling("again", "j0", "j2", 1.0, 0.0));
    check(model.validate().length == 1, "a leader twice for one follower is reported: " + model.validate());
    model.couplings.pop();
    model.addCoupling(new JointCoupling("loop", "j2", "j0", 1.0, 0.0));
    check(model.validate().length == 1 && JointCoupling.cycleThrough(model.couplings) != null,
      "a cycle through the terms is reported: " + model.validate());
  }

  /** A UR5-sized arm and a tool target 2.2 m away: out of reach from a fixed base, reachable once the base moves. */
  static function testSolveWithMovingBase():Void {
    var fixture = buildUR5Fixture();
    var arm = fixture.arm;
    var seed = [0.3, -0.8, 1.1, -0.5, 0.4, 0.2];
    var target = Transform3.from(new Vec3(2.0, 0.9, 0.35), Quat.fromAxisAngle(new Vec3(0.0, 1.0, 0.0), Math.PI * 0.5));
    check(arm.baseMotion() == RootMotion.Fixed, "a robot without base flags has a fixed base");
    var fixed = arm.solve(target, seed, new IkOptions(1e-4, 1e-3, 200).movingBase(Transform3.identity()));
    var fixedBase:Null<Transform3> = fixed.rootPose;
    check(!fixed.converged && fixedBase != null && (cast fixedBase:Transform3).translation().norm() == 0.0,
      "from a fixed base the far target is out of reach and the base stays put");

    arm.profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("left", "right", 0.1,
      0.5),
      1.0,
      1.0);
    check(arm.baseMotion() == RootMotion.Planar, "a mobile-base robot moves on the floor");
    var driven = arm.solve(target, seed, new IkOptions(1e-4, 1e-3, 200).movingBase(Transform3.identity()));
    check(driven.converged && driven.rootPose != null, 'a mobile base drives so the arm reaches (${driven.status})');
    var base:Transform3 = cast driven.rootPose;
    check(Math.abs(base.translation().z) < 1e-12 && Math.abs(base.rotation().x) < 1e-12
      && Math.abs(base.rotation().y) < 1e-12,
      "the mobile base stays on the floor and upright");
    var tool = base.compose(arm.tcpPose(driven.q));
    check(tool.translation().sub(target.translation()).norm() < 1e-4
      && tool.rotation().angularDistance(target.rotation()) < 1e-3,
      "base pose and joints together put the tool on the target");

    arm.profile.mobileBase = null;
    fixture.model.floatingBase = true;
    check(arm.baseMotion() == RootMotion.Floating, "a floating-base robot moves freely");
    var floating = arm.solve(target, seed, new IkOptions(1e-4, 1e-3, 200).movingBase(Transform3.identity()));
    var floatingBase = floating.rootPose;
    check(floating.converged && floatingBase != null
      && floatingBase.compose(arm.tcpPose(floating.q)).translation().sub(target.translation()).norm() < 1e-4,
      'a floating base reaches it too (${floating.status})');
  }

  // -- fixtures --------------------------------------------------------

  static function build2RFixture(l1:Float, l2:Float):{model:RobotModel, arm:Manipulator} {
    var model = new RobotModel("2r-arm");
    var base = model.addLink(new Link("base"));
    var link1 = model.addLink(new Link("link1"));
    var link2 = model.addLink(new Link("link2"));
    var joint1 = model.addJoint(new Joint("joint1", JointType.Revolute, base, link1));
    joint1.axis = [0.0, 0.0, 1.0];
    var joint2 = model.addJoint(new Joint("joint2", JointType.Revolute, link1, link2));
    joint2.parentFramePosition = [l1, 0.0, 0.0];
    joint2.axis = [0.0, 0.0, 1.0];
    var tip = model.addFrame(new Frame("tip", link2));
    tip.position = [l2, 0.0, 0.0];
    var arm = new Manipulator(model, base.id, tip.id);
    return {model: model, arm: arm};
  }

  /** A 6R arm laid out with the axis pattern and published DH-equivalent offsets of a UR5. */
  static function buildUR5Fixture():{model:RobotModel, arm:Manipulator, zeroPoseOffsets:Array<Vec3>} {
    var d1 = 0.089159,
      shoulderOffset = 0.13585,
      elbowOffset = -0.1197,
      a2 = 0.425,
      a3 = 0.39225,
      d4 = 0.10915,
      d5 = 0.09465,
      d6 = 0.0823;
    var model = new RobotModel("ur5-fixture");
    var linkNames = [
      "base_link",
      "shoulder_link",
      "upper_arm_link",
      "forearm_link",
      "wrist_1_link",
      "wrist_2_link",
      "wrist_3_link"
    ];
    var links = [for (name in linkNames) model.addLink(new Link(name))];
    var offsets = [
      new Vec3(0.0, 0.0, d1),
      new Vec3(0.0, shoulderOffset, 0.0),
      new Vec3(0.0, elbowOffset, a2),
      new Vec3(0.0, 0.0, a3),
      new Vec3(0.0, d4, 0.0),
      new Vec3(0.0, 0.0, d5)
    ];
    var axes = [[0.0, 0.0, 1.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0], [0.0, 1.0, 0.0]];
    var jointNames = [
      "shoulder_pan_joint",
      "shoulder_lift_joint",
      "elbow_joint",
      "wrist_1_joint",
      "wrist_2_joint",
      "wrist_3_joint"
    ];
    for (i in 0...6) {
      var joint = model.addJoint(new Joint(jointNames[i], JointType.Revolute, links[i], links[i + 1]));
      joint.parentFramePosition = offsets[i].toArray();
      joint.axis = axes[i];
      joint.limits.lower = -2.0 * Math.PI;
      joint.limits.upper = 2.0 * Math.PI;
      joint.limits.velocity = null;
    }
    var flangeOffset = new Vec3(0.0, d6, 0.0);
    var flange = model.addFrame(new Frame("flange", links[6]));
    flange.position = flangeOffset.toArray();
    var arm = new Manipulator(model, links[0].id, flange.id);
    return {model: model, arm: arm, zeroPoseOffsets: offsets.concat([flangeOffset])};
  }

  // -- small local helpers ---------------------------------------------

  static function logMap(from:Quat, to:Quat):Vec3 {
    var error = to.multiply(from.conjugate());
    if (error.w < 0.0) error = new Quat(-error.x, -error.y, -error.z, -error.w);
    var sinHalf = Math.sqrt(error.x * error.x + error.y * error.y + error.z * error.z);
    if (sinHalf < 1e-9) return Vec3.zero();
    var angle = 2.0 * Math.atan2(sinHalf, error.w);
    return new Vec3(error.x / sinHalf, error.y / sinHalf, error.z / sinHalf).scale(angle);
  }

  static function Pose2WrapDiff(a:Float, b:Float):Float {
    var tau = Math.PI * 2.0;
    var wrapped = ((a - b) + Math.PI) % tau;
    if (wrapped < 0.0) wrapped += tau;
    return wrapped - Math.PI;
  }

  static function approx(a:Float, b:Float, tolerance:Float):Bool return Math.abs(a - b) <= tolerance;

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}

/** Deterministic linear congruential generator; used only to seed IK test targets. */
private class Rng {
  var state:Int;

  public function new(seed:Int) {
    state = seed;
  }

  /** Returns a value in [0, 1). */
  public function next():Float {
    state = (state * 1103515245 + 12345) & 0x7fffffff;
    return state / 2147483647.0;
  }
}
