package tests;

import RobotKitRuntime;
import materia.robot.autonomy.mobile.AckermannDrive;
import materia.robot.autonomy.mobile.DifferentialDrive;
import materia.robot.autonomy.mobile.DifferentialOdometry;
import materia.robot.autonomy.mobile.HolonomicOdometry;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotSnapshot;
import materia.robot.mobile.Footprint;
import materia.robot.mobile.FootprintPoint;
import materia.robot.mobile.MotionLimits;
import materia.robot.mobile.Twist2;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeJointBlueprint;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.throws;

/** Mobile drives, odometry, localization and the mobile base. */
class MobileLayerTests {
  public static function run():Void {
    testMobileLayer();
  }

  static function testMobileLayer():Void {
    final origin = Pose2(1.0, 2.0, Math.PI * 0.5);
    final composed = origin.compose(Pose2(1.0, 0.0, 0.0));
    check(Math.abs(composed.x - 1.0) < 1e-9 && Math.abs(composed.y - 3.0) < 1e-9,
      "Pose2 composes local translation in the parent frame");
    final roundTrip = composed.relativeTo(origin);
    check(Math.abs(roundTrip.x - 1.0) < 1e-9 && Math.abs(roundTrip.y) < 1e-9, "Pose2 computes frame-relative poses");
    final straight = Twist2(1.0, 0.0).integrate(Pose2(), 2.0);
    check(Math.abs(straight.x - 2.0) < 1e-9 && Math.abs(straight.y) < 1e-9, "Pose2 integrates straight body motion");
    final curve = Twist2(1.0, 1.0).integrate(Pose2(), Math.PI * 0.5);
    check(Math.abs(curve.x - 1.0) < 1e-9 && Math.abs(curve.y - 1.0) < 1e-9,
      "Pose2 integrates constant-curvature motion");
    final bodyArc = Twist2(1.0, 0.5, 0.25).integrate(Pose2(2.0, -1.0, 0.4), 2.0);
    final expectedBodyArc = Pose2(2.0, -1.0, 0.4).integrateDisplacement(2.0, 1.0, 0.5);
    check(Math.abs(bodyArc.x - expectedBodyArc.x) < 1e-9 && Math.abs(bodyArc.y - expectedBodyArc.y) < 1e-9
      && Math.abs(Pose2.wrapAngle(bodyArc.yaw - expectedBodyArc.yaw)) < 1e-9,
      "Pose2 integrates forward, lateral, and yaw motion as one constant body twist");

    final footprint = Footprint.rectangle(2.0, 1.0);
    equal(footprint.vertices().length, 4, "rectangular footprint exposes copied vertices");
    check(Math.abs(footprint.radius - 1.118033988749895) < 1e-9, "footprint radius encloses its corners");
    final vertices = footprint.vertices();
    vertices.pop();
    equal(footprint.vertices().length, 4, "footprint vertex list is immutable to callers");
    throws(() -> Footprint([
      FootprintPoint(0.0, 0.0),
      FootprintPoint(1.0, 0.0),
      FootprintPoint(2.0, 0.0)
    ]),
      "degenerate footprint polygons are rejected");

    final differentialRobot = FakeRobot("diff-base");
    differentialRobot.positions = [0.0, 0.0];
    final differential = MobileBase(differentialRobot,
      DifferentialDrive(0, 1, 0.2, 0.6),
      MotionLimits(1.0, 2.0, 0.5, 1.0),
      footprint);
    final bounded = differential.command(Twist2(2.0, 4.0), 1.0);
    check(Math.abs(bounded.linear - 0.5) < 1e-9 && Math.abs(bounded.angular - 1.0) < 1e-9,
      "mobile command applies acceleration limits after speed limits");
    check(switch differentialRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].joint == 0 && targets[1].joint == 1 && targets[0].mode
          == materia.robot.core.JointTargetMode.Velocity
          && targets[1].mode == materia.robot.core.JointTargetMode.Velocity
          && Math.abs(targets[0].target - 1.0) < 1e-9 && Math.abs(targets[1].target - 4.0) < 1e-9;
      case _:
        false;
    }, "differential drive submits both wheel velocities as one atomic command");

    final mobileBlueprint = RobotRuntimeBlueprint(1, 2, 3);
    mobileBlueprint.addJoint(RobotRuntimeJointBlueprint(0,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      1,
      {lower: -100.0, upper: 100.0, maxEffort: 100.0, maxRate: 50.0}));
    mobileBlueprint.addJoint(RobotRuntimeJointBlueprint(1,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      2,
      {lower: -100.0, upper: 100.0, maxEffort: 100.0, maxRate: 50.0}));
    final mobileSimulationHarness = SimulationHarness(0.01);

    final mobileSimulation = mobileSimulationHarness.simulation;
    final simulatedRobot = SimulatedRobot("mobile-sim",
      mobileSimulation.addRobot(mobileBlueprint),
      "mobile simulation",
      ["base", "left-wheel", "right-wheel"],
      ["left-wheel-joint", "right-wheel-joint"]);
    final simulatedBase = MobileBase(simulatedRobot,
      DifferentialDrive(0, 1, 0.1, 0.5),
      MotionLimits(1.0, 2.0));
    simulatedBase.command(Twist2(0.2, 0.0));
    mobileSimulationHarness.step(Int64.ofInt(100));
    final simulatedState = simulatedRobot.snapshot();
    check(Math.abs(simulatedState.velocities.get(0) - 2.0) < 1e-9
      && Math.abs(simulatedState.velocities.get(1) - 2.0) < 1e-9,
      "mobile base drives both simulated wheels through the shared Simulation runtime");
    simulatedRobot.close();
    mobileSimulationHarness.dispose();

    final speedLimited = differential.command(Twist2(10.0, 0.0));
    check(Math.abs(speedLimited.linear - 1.0) < 1e-9, "mobile command applies configured body speed limits");
    differential.stop();
    check(switch differentialRobot.lastStop {
      case Normal:
        true;
      case _:
        false;
    }, "mobile base forwards stop through the wrapped robot");

    final ackermannRobot = FakeRobot("ackermann-base");
    ackermannRobot.positions = [0.0, 0.0];
    final ackermann = MobileBase(ackermannRobot,
      AckermannDrive(0, 1, 1.2, 0.25, 0.5), MotionLimits(2.0, 2.0));
    final ackermannCommand = ackermann.command(Twist2(1.0, 1.0));
    check(ackermannCommand.angular < 1.0 && ackermannCommand.angular > 0.0,
      "Ackermann drive limits yaw rate to the configured steering angle");
    check(switch ackermannRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].mode == materia.robot.core.JointTargetMode.Position && targets[1].mode
          == materia.robot.core.JointTargetMode.Velocity && Math.abs(targets[0].target) <= 0.5
          && targets[1].target > 0.0;
      case _:
        false;
    }, "Ackermann drive submits steering position and wheel velocity together");
    throws(() -> ackermann.command(Twist2(0.0, 1.0)), "Ackermann drive rejects a turn-in-place request");
    throws(() -> ackermann.command(Twist2(1.0, 0.0, 0.1)), "Ackermann drive rejects a lateral command");
    ackermann.command(Twist2.zero());
    check(switch ackermannRobot.lastCommand {
      case JointTargets(targets, _):
        targets[0].target == 0.0 && targets[1].target == 0.0;
      case _:
        false;
    }, "Ackermann drive safely emits zero steering and wheel targets at rest");
    final wideAckermann = AckermannDrive(0, 1, 1.2, 0.25, 1.2);
    final wideTargets = wideAckermann.targets(Twist2(1.0, 2.0));
    check(wideTargets[0].target > 1.1 && wideTargets[0].target < 1.2,
      "Ackermann curvature mapping handles steering ratios above one");

    final holonomicRobot = FakeRobot("holonomic-base");
    holonomicRobot.positions = [0.0, 0.0, 0.0];
    final holonomic = MobileBase(holonomicRobot,
      materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3),
      MotionLimits(1.0, 2.0));
    holonomic.command(Twist2(0.4, 0.5));
    check(switch holonomicRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 3 && targets[0].joint == 0 && targets[1].joint == 1
          && targets[2].joint == 2 && targets[0].mode == materia.robot.core.JointTargetMode.Velocity && targets[1].mode
          == materia.robot.core.JointTargetMode.Velocity
          && targets[2].mode == materia.robot.core.JointTargetMode.Velocity;
      case _:
        false;
    }, "holonomic drive submits all three wheel velocities as one atomic command");
    final straightTargets = materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05,
      0.3).targets(Twist2(1.0, 0.0));
    final sumOfSpeeds = straightTargets[0].target + straightTargets[1].target + straightTargets[2].target;
    check(Math.abs(sumOfSpeeds) < 1e-9,
      "holonomic wheel speeds sum to zero for pure translation (three wheels at 120 degrees)");
    final lateralTargets = materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05,
      0.3).targets(Twist2(0.0, 0.0, 1.0));
    for (i in 0...3) {
      final angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      check(Math.abs(lateralTargets[i].target - Math.cos(angle) / 0.05) < 1e-9,
        "holonomic drive maps body lateral velocity to each wheel's tangent");
    }
    final spinTargets = materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3).targets(Twist2(0.0, 2.0));
    for (target in spinTargets) {
      check(Math.abs(target.target - 0.3 * 2.0 / 0.05) < 1e-9,
        "holonomic in-place rotation drives every wheel at the same tangential rate");
    }
    check(materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3).supportsInPlaceRotation(),
      "holonomic drive supports in-place rotation");
    throws(() -> materia.robot.autonomy.mobile.HolonomicDrive([0, 1, 1], 0.05, 0.3),
      "holonomic drive rejects duplicate wheel joint indices");
    throws(() -> differential.command(Twist2(0.0, 0.0, 0.1)), "differential drive rejects a lateral command");

    final reversedRobot = FakeRobot("reversed-base");
    reversedRobot.positions = [0.0, 0.0];
    final reversed = MobileBase(reversedRobot,
      DifferentialDrive(0, 1, 0.2, 0.6, 1, -1),
      MotionLimits(1.0, 2.0, 0.5, 1.0));
    reversed.command(Twist2(2.0, 4.0), 1.0);
    check(switch reversedRobot.lastCommand {
      case JointTargets(targets, _):
        Math.abs(targets[0].target - 1.0) < 1e-9 && Math.abs(targets[1].target + 4.0) < 1e-9;
      case _:
        false;
    }, "a reversed wheel gets the negated rate for the same twist");
    throws(() -> DifferentialDrive(0, 1, 0.2, 0.6, 1, 0), "wheel directions must be 1 or -1");
    final reversedOdometry = DifferentialOdometry(0, 1, 0.1, 0.5, null, 1, -1);
    function reversedSample(time:Int, left:Float, right:Float):RobotSnapshot return RobotSnapshot("odom",
      Int64.ofInt(time), Int64.ofInt(time), {
        positions: [left, right],
        velocities: [],
        efforts: []
      }, 1, 0, {
        sensors: [],
        sourceClockId: "source-A",
        receivedClockId: "host"
      });
    reversedOdometry.update(reversedSample(10, 0.0, 0.0));
    final reversedForward = reversedOdometry.update(reversedSample(20, 1.0, -1.0));
    check(Math.abs(reversedForward.x - 0.1) < 1e-9 && Math.abs(reversedForward.yaw) < 1e-9,
      "wheel odometry reads a reversed wheel's opposite rotation as straight travel");

    final odometry = DifferentialOdometry(0, 1, 0.1, 0.5);
    function sample(time:Int, left:Float, right:Float, clock:String):RobotSnapshot return RobotSnapshot("odom",
      Int64.ofInt(time), Int64.ofInt(time), {
        positions: [left, right],
        velocities: [],
        efforts: []
      }, 1, 0, {
        sensors: [],
        sourceClockId: clock,
        receivedClockId: "host"
      });
    final initial = odometry.update(sample(10, 0.0, 0.0, "source-A"));
    final forward = odometry.update(sample(20, 1.0, 1.0, "source-A"));
    check(Math.abs(initial.x) < 1e-9 && Math.abs(forward.x - 0.1) < 1e-9,
      "wheel odometry integrates straight wheel travel");
    final turning = odometry.update(sample(30, 1.0, 2.0, "source-A"));
    check(Math.abs(turning.yaw - 0.2) < 1e-9 && turning.y > forward.y,
      "wheel odometry integrates differential wheel displacement");
    odometry.update(sample(1, 4.0, 4.0, "source-B"));
    final afterClockReset = odometry.update(sample(2, 4.2, 4.2, "source-B"));
    check(Math.abs(afterClockReset.yaw - turning.yaw) < 1e-9 && Math.abs(afterClockReset.x - turning.x) < 0.03,
      "wheel odometry resets its encoder baseline when the source clock changes");
    odometry.update(sample(1, 20.0, 20.0, "source-B"));
    final afterStale = odometry.update(sample(3, 4.3, 4.3, "source-B"));
    check(Math.abs(afterStale.x - afterClockReset.x) < 0.03,
      "wheel odometry ignores stale timestamps without moving its baseline");

    final holonomicOdometry = HolonomicOdometry([0, 1, 2], 0.05, 0.3);
    function omniSample(time:Int, positions:Array<Float>):RobotSnapshot return RobotSnapshot("omni-odom",
      Int64.ofInt(time), Int64.ofInt(time), {
        positions: positions,
        velocities: [],
        efforts: []
      }, 1, 0, {
        sensors: [],
        sourceClockId: "omni-clock",
        receivedClockId: "host"
      });
    holonomicOdometry.update(omniSample(10, [0.0, 0.0, 0.0]));
    final lateralDistance = 0.1;
    final lateralPositions = [for (i in 0...3) {
      final angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      Math.cos(angle) * lateralDistance / 0.05;
    }];
    final lateralPose = holonomicOdometry.update(omniSample(20, lateralPositions));
    check(Math.abs(lateralPose.x) < 1e-9 && Math.abs(lateralPose.y - lateralDistance) < 1e-9
      && Math.abs(holonomicOdometry.lastLateralDistance - lateralDistance) < 1e-9,
      "holonomic odometry recovers pure body lateral travel");
    final forwardDistance = 0.2;
    final nextLateral = 0.1;
    final headingChange = 0.3;
    final diagonalPositions = [for (i in 0...3) {
      final angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      final wheelDistance = -Math.sin(angle) * forwardDistance + Math.cos(angle) * nextLateral + 0.3 * headingChange;
      lateralPositions[i] + wheelDistance / 0.05;
    }];
    final diagonalPose = holonomicOdometry.update(omniSample(30, diagonalPositions));
    final expectedDiagonal = lateralPose.integrateDisplacement(forwardDistance, headingChange, nextLateral);
    check(Math.abs(diagonalPose.x - expectedDiagonal.x) < 1e-9 && Math.abs(diagonalPose.y - expectedDiagonal.y) < 1e-9
      && Math.abs(Pose2.wrapAngle(diagonalPose.yaw - expectedDiagonal.yaw)) < 1e-9,
      "holonomic odometry recovers diagonal translation and yaw");
  }
}
