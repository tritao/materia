package tests;

import RobotKitRuntime;
import robotkit.autonomy.mobile.AckermannDrive;
import robotkit.autonomy.mobile.DifferentialDrive;
import robotkit.autonomy.mobile.DifferentialOdometry;
import robotkit.autonomy.mobile.HolonomicOdometry;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.autonomy.skill.GoTo;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.core.StopMode;
import robotkit.localization.LocalizationState;
import robotkit.localization.PoseCovariance2;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.mobile.Footprint;
import robotkit.mobile.FootprintPoint;
import robotkit.mobile.MotionLimits;
import robotkit.mobile.Twist2;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.GridCell2;
import robotkit.navigation.MotionGuard;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.NavigationStatus;
import robotkit.navigation.Navigator;
import robotkit.navigation.NavigatorStatus;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.navigation.Path;
import robotkit.navigation.PathSpeedLimit;
import robotkit.navigation.Trajectory;
import robotkit.navigation.TrajectorySample;
import robotkit.perception.Detection;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.FreeSpaceView;
import robotkit.perception.LidarFreeSpace;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.runtime.RobotRuntimeJointBlueprint;
import robotkit.simulation.DifferentialDrivePlant;
import robotkit.simulation.HolonomicDrivePlant;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationTruthLocalization;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import spatialkit.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.FixedLocalization;
import tests.RobotWorldTestSupport.QualityOverrideLocalization;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.requireLocalizationState;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

class MobileDriveAndNavigationTests {
  public static function run():Int {
    return runSuite(() -> {
      testMobileLayer();
      testNavigation();
      testMotionGuard();
      testGridPlanning();
      testNavigator();
      testGoToBlockedTimeout();
      testDifferentialDrivePlantKinematics();
      testHolonomicDrivePlantKinematics();
    });
  }

  static function testMobileLayer():Void {
    var origin = new Pose2(1.0, 2.0, Math.PI * 0.5);
    var composed = origin.compose(new Pose2(1.0, 0.0, 0.0));
    check(Math.abs(composed.x - 1.0) < 1e-9 && Math.abs(composed.y - 3.0) < 1e-9,
      "Pose2 composes local translation in the parent frame");
    var roundTrip = composed.relativeTo(origin);
    check(Math.abs(roundTrip.x - 1.0) < 1e-9 && Math.abs(roundTrip.y) < 1e-9, "Pose2 computes frame-relative poses");
    var straight = new Twist2(1.0, 0.0).integrate(new Pose2(), 2.0);
    check(Math.abs(straight.x - 2.0) < 1e-9 && Math.abs(straight.y) < 1e-9, "Pose2 integrates straight body motion");
    var curve = new Twist2(1.0, 1.0).integrate(new Pose2(), Math.PI * 0.5);
    check(Math.abs(curve.x - 1.0) < 1e-9 && Math.abs(curve.y - 1.0) < 1e-9,
      "Pose2 integrates constant-curvature motion");
    var bodyArc = new Twist2(1.0, 0.5, 0.25).integrate(new Pose2(2.0, -1.0, 0.4), 2.0);
    var expectedBodyArc = new Pose2(2.0, -1.0, 0.4).integrateDisplacement(2.0, 1.0, 0.5);
    check(Math.abs(bodyArc.x - expectedBodyArc.x) < 1e-9 && Math.abs(bodyArc.y - expectedBodyArc.y) < 1e-9
      && Math.abs(Pose2.wrapAngle(bodyArc.yaw - expectedBodyArc.yaw)) < 1e-9,
      "Pose2 integrates forward, lateral, and yaw motion as one constant body twist");

    var footprint = Footprint.rectangle(2.0, 1.0);
    equal(footprint.vertices().length, 4, "rectangular footprint exposes copied vertices");
    check(Math.abs(footprint.radius - 1.118033988749895) < 1e-9, "footprint radius encloses its corners");
    var vertices = footprint.vertices();
    vertices.pop();
    equal(footprint.vertices().length, 4, "footprint vertex list is immutable to callers");
    throws(() -> new Footprint([
      new FootprintPoint(0.0, 0.0),
      new FootprintPoint(1.0, 0.0),
      new FootprintPoint(2.0, 0.0)
    ]),
      "degenerate footprint polygons are rejected");

    var differentialRobot = new FakeRobot("diff-base");
    differentialRobot.positions = [0.0, 0.0];
    var differential = new MobileBase(differentialRobot,
      new DifferentialDrive(0, 1, 0.2, 0.6),
      new MotionLimits(1.0, 2.0, 0.5, 1.0),
      footprint);
    var bounded = differential.command(new Twist2(2.0, 4.0), 1.0);
    check(Math.abs(bounded.linear - 0.5) < 1e-9 && Math.abs(bounded.angular - 1.0) < 1e-9,
      "mobile command applies acceleration limits after speed limits");
    check(switch differentialRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].joint == 0 && targets[1].joint == 1 && targets[0].mode
          == robotkit.core.JointTargetMode.Velocity && targets[1].mode == robotkit.core.JointTargetMode.Velocity
          && Math.abs(targets[0].target - 1.0) < 1e-9 && Math.abs(targets[1].target - 4.0) < 1e-9;
      case _:
        false;
    }, "differential drive submits both wheel velocities as one atomic command");

    var mobileBlueprint = new RobotRuntimeBlueprint(1, 2, 3);
    mobileBlueprint.addJoint(new RobotRuntimeJointBlueprint(0,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      1,
      -100.0,
      100.0,
      100.0,
      50.0));
    mobileBlueprint.addJoint(new RobotRuntimeJointBlueprint(1,
      RobotKitRuntimeConstants.RK_RUNTIME_JOINT_REVOLUTE,
      0,
      2,
      -100.0,
      100.0,
      100.0,
      50.0));
    var mobileSimulationHarness = new SimulationHarness(0.01);

    var mobileSimulation = mobileSimulationHarness.simulation;
    var simulatedRobot = new SimulatedRobot("mobile-sim",
      mobileSimulation.addRobot(mobileBlueprint),
      "mobile simulation",
      ["base", "left-wheel", "right-wheel"],
      ["left-wheel-joint", "right-wheel-joint"]);
    var simulatedBase = new MobileBase(simulatedRobot,
      new DifferentialDrive(0, 1, 0.1, 0.5),
      new MotionLimits(1.0, 2.0));
    simulatedBase.command(new Twist2(0.2, 0.0));
    mobileSimulationHarness.step(Int64.ofInt(100));
    var simulatedState = simulatedRobot.snapshot();
    check(Math.abs(simulatedState.velocities.get(0) - 2.0) < 1e-9
      && Math.abs(simulatedState.velocities.get(1) - 2.0) < 1e-9,
      "mobile base drives both simulated wheels through the shared Simulation runtime");
    simulatedRobot.close();
    mobileSimulationHarness.dispose();

    var speedLimited = differential.command(new Twist2(10.0, 0.0));
    check(Math.abs(speedLimited.linear - 1.0) < 1e-9, "mobile command applies configured body speed limits");
    differential.stop();
    check(switch differentialRobot.lastStop {
      case Normal:
        true;
      case _:
        false;
    }, "mobile base forwards stop through the wrapped robot");

    var ackermannRobot = new FakeRobot("ackermann-base");
    ackermannRobot.positions = [0.0, 0.0];
    var ackermann = new MobileBase(ackermannRobot,
      new AckermannDrive(0, 1, 1.2, 0.25, 0.5), new MotionLimits(2.0, 2.0));
    var ackermannCommand = ackermann.command(new Twist2(1.0, 1.0));
    check(ackermannCommand.angular < 1.0 && ackermannCommand.angular > 0.0,
      "Ackermann drive limits yaw rate to the configured steering angle");
    check(switch ackermannRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].mode == robotkit.core.JointTargetMode.Position && targets[1].mode
          == robotkit.core.JointTargetMode.Velocity && Math.abs(targets[0].target) <= 0.5 && targets[1].target > 0.0;
      case _:
        false;
    }, "Ackermann drive submits steering position and wheel velocity together");
    throws(() -> ackermann.command(new Twist2(0.0, 1.0)), "Ackermann drive rejects a turn-in-place request");
    throws(() -> ackermann.command(new Twist2(1.0, 0.0, 0.1)), "Ackermann drive rejects a lateral command");
    ackermann.command(Twist2.zero());
    check(switch ackermannRobot.lastCommand {
      case JointTargets(targets, _):
        targets[0].target == 0.0 && targets[1].target == 0.0;
      case _:
        false;
    }, "Ackermann drive safely emits zero steering and wheel targets at rest");
    var wideAckermann = new AckermannDrive(0, 1, 1.2, 0.25, 1.2);
    var wideTargets = wideAckermann.targets(new Twist2(1.0, 2.0));
    check(wideTargets[0].target > 1.1 && wideTargets[0].target < 1.2,
      "Ackermann curvature mapping handles steering ratios above one");

    var holonomicRobot = new FakeRobot("holonomic-base");
    holonomicRobot.positions = [0.0, 0.0, 0.0];
    var holonomic = new MobileBase(holonomicRobot,
      new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3),
      new MotionLimits(1.0, 2.0));
    holonomic.command(new Twist2(0.4, 0.5));
    check(switch holonomicRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 3 && targets[0].joint == 0 && targets[1].joint == 1
          && targets[2].joint == 2 && targets[0].mode == robotkit.core.JointTargetMode.Velocity && targets[1].mode
          == robotkit.core.JointTargetMode.Velocity && targets[2].mode == robotkit.core.JointTargetMode.Velocity;
      case _:
        false;
    }, "holonomic drive submits all three wheel velocities as one atomic command");
    var straightTargets = new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05,
      0.3).targets(new Twist2(1.0, 0.0));
    var sumOfSpeeds = straightTargets[0].target + straightTargets[1].target + straightTargets[2].target;
    check(Math.abs(sumOfSpeeds) < 1e-9,
      "holonomic wheel speeds sum to zero for pure translation (three wheels at 120 degrees)");
    var lateralTargets = new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05,
      0.3).targets(new Twist2(0.0, 0.0, 1.0));
    for (i in 0...3) {
      var angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      check(Math.abs(lateralTargets[i].target - Math.cos(angle) / 0.05) < 1e-9,
        "holonomic drive maps body lateral velocity to each wheel's tangent");
    }
    var spinTargets = new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3).targets(new Twist2(0.0, 2.0));
    for (target in spinTargets) check(Math.abs(target.target - 0.3 * 2.0 / 0.05) < 1e-9,
      "holonomic in-place rotation drives every wheel at the same tangential rate");
    check(new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 2], 0.05, 0.3).supportsInPlaceRotation(),
      "holonomic drive supports in-place rotation");
    throws(() -> new robotkit.autonomy.mobile.HolonomicDrive([0, 1, 1], 0.05, 0.3),
      "holonomic drive rejects duplicate wheel joint indices");
    throws(() -> differential.command(new Twist2(0.0, 0.0, 0.1)), "differential drive rejects a lateral command");

    var reversedRobot = new FakeRobot("reversed-base");
    reversedRobot.positions = [0.0, 0.0];
    var reversed = new MobileBase(reversedRobot,
      new DifferentialDrive(0, 1, 0.2, 0.6, 1, -1),
      new MotionLimits(1.0, 2.0, 0.5, 1.0));
    reversed.command(new Twist2(2.0, 4.0), 1.0);
    check(switch reversedRobot.lastCommand {
      case JointTargets(targets, _):
        Math.abs(targets[0].target - 1.0) < 1e-9 && Math.abs(targets[1].target + 4.0) < 1e-9;
      case _:
        false;
    }, "a reversed wheel gets the negated rate for the same twist");
    throws(() -> new DifferentialDrive(0, 1, 0.2, 0.6, 1, 0), "wheel directions must be 1 or -1");
    var reversedOdometry = new DifferentialOdometry(0, 1, 0.1, 0.5, null, 1, -1);
    function reversedSample(time:Int, left:Float, right:Float):RobotSnapshot return new RobotSnapshot("odom",
      Int64.ofInt(time),
      Int64.ofInt(time),
      [left, right],
      [],
      [],
      1,
      0,
      null,
      [],
      "source-A",
      "host");
    reversedOdometry.update(reversedSample(10, 0.0, 0.0));
    var reversedForward = reversedOdometry.update(reversedSample(20, 1.0, -1.0));
    check(Math.abs(reversedForward.x - 0.1) < 1e-9 && Math.abs(reversedForward.yaw) < 1e-9,
      "wheel odometry reads a reversed wheel's opposite rotation as straight travel");

    var odometry = new DifferentialOdometry(0, 1, 0.1, 0.5);
    function sample(time:Int, left:Float, right:Float, clock:String):RobotSnapshot return new RobotSnapshot("odom",
      Int64.ofInt(time),
      Int64.ofInt(time),
      [left, right],
      [],
      [],
      1,
      0,
      null,
      [],
      clock,
      "host");
    var initial = odometry.update(sample(10, 0.0, 0.0, "source-A"));
    var forward = odometry.update(sample(20, 1.0, 1.0, "source-A"));
    check(Math.abs(initial.x) < 1e-9 && Math.abs(forward.x - 0.1) < 1e-9,
      "wheel odometry integrates straight wheel travel");
    var turning = odometry.update(sample(30, 1.0, 2.0, "source-A"));
    check(Math.abs(turning.yaw - 0.2) < 1e-9 && turning.y > forward.y,
      "wheel odometry integrates differential wheel displacement");
    odometry.update(sample(1, 4.0, 4.0, "source-B"));
    var afterClockReset = odometry.update(sample(2, 4.2, 4.2, "source-B"));
    check(Math.abs(afterClockReset.yaw - turning.yaw) < 1e-9 && Math.abs(afterClockReset.x - turning.x) < 0.03,
      "wheel odometry resets its encoder baseline when the source clock changes");
    odometry.update(sample(1, 20.0, 20.0, "source-B"));
    var afterStale = odometry.update(sample(3, 4.3, 4.3, "source-B"));
    check(Math.abs(afterStale.x - afterClockReset.x) < 0.03,
      "wheel odometry ignores stale timestamps without moving its baseline");

    var holonomicOdometry = new HolonomicOdometry([0, 1, 2], 0.05, 0.3);
    function omniSample(time:Int, positions:Array<Float>):RobotSnapshot return new RobotSnapshot("omni-odom",
      Int64.ofInt(time),
      Int64.ofInt(time),
      positions,
      [],
      [],
      1,
      0,
      null,
      [],
      "omni-clock",
      "host");
    holonomicOdometry.update(omniSample(10, [0.0, 0.0, 0.0]));
    var lateralDistance = 0.1;
    var lateralPositions = [for (i in 0...3) {
      var angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      Math.cos(angle) * lateralDistance / 0.05;
    }];
    var lateralPose = holonomicOdometry.update(omniSample(20, lateralPositions));
    check(Math.abs(lateralPose.x) < 1e-9 && Math.abs(lateralPose.y - lateralDistance) < 1e-9
      && Math.abs(holonomicOdometry.lastLateralDistance - lateralDistance) < 1e-9,
      "holonomic odometry recovers pure body lateral travel");
    var forwardDistance = 0.2, nextLateral = 0.1, headingChange = 0.3;
    var diagonalPositions = [for (i in 0...3) {
      var angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      var wheelDistance = -Math.sin(angle) * forwardDistance + Math.cos(angle) * nextLateral + 0.3 * headingChange;
      lateralPositions[i] + wheelDistance / 0.05;
    }];
    var diagonalPose = holonomicOdometry.update(omniSample(30, diagonalPositions));
    var expectedDiagonal = lateralPose.integrateDisplacement(forwardDistance, headingChange, nextLateral);
    check(Math.abs(diagonalPose.x - expectedDiagonal.x) < 1e-9 && Math.abs(diagonalPose.y - expectedDiagonal.y) < 1e-9
      && Math.abs(Pose2.wrapAngle(diagonalPose.yaw - expectedDiagonal.yaw)) < 1e-9,
      "holonomic odometry recovers diagonal translation and yaw");
  }

  static function testNavigation():Void {
    var points = [new Pose2(0.0, 0.0, 0.0), new Pose2(1.0, 0.0, 0.0)];
    var path = new Path(points, "odom");
    points[1] = new Pose2(9.0, 9.0, 1.0);
    check(Math.abs(path.length - 1.0) < 1e-9 && Math.abs(path.poseAt(0.5).x - 0.5) < 1e-9,
      "Path owns waypoints and interpolates by arc length");
    equal(path.count(), 2, "Path exposes a stable waypoint count");
    throws(() -> new Path([new Pose2(), new Pose2()], ""), "Path requires an explicit frame ID");

    var trajectory = new Trajectory([
      new TrajectorySample(0.0, new Pose2(), new Twist2()),
      new TrajectorySample(2.0, new Pose2(2.0, 0.0, 1.0), new Twist2(1.0, 0.5))
    ],
      "odom");
    var midway = trajectory.sampleAt(1.0);
    check(Math.abs(trajectory.durationSeconds - 2.0) < 1e-9 && Math.abs(midway.pose.x - 1.0) < 1e-9
      && Math.abs(midway.pose.yaw - 0.5) < 1e-9 && Math.abs(midway.twist.angular - 0.25) < 1e-9,
      "Trajectory interpolates pose and velocity samples");
    throws(() -> new Trajectory([
      new TrajectorySample(0.0, new Pose2(), Twist2.zero()),
      new TrajectorySample(0.0, new Pose2(), Twist2.zero())
    ]),
      "Trajectory requires strictly increasing sample times");

    var profileRobot = new FakeRobot("trajectory-profile");
    profileRobot.positions = [0.0, 0.0];
    var profileBase = new MobileBase(profileRobot,
      new DifferentialDrive(0, 1, 0.1, 0.5),
      new MotionLimits(1.0, 1.0, 0.8, 0.5));
    var profilePath = new Path([new Pose2(), new Pose2(2.0, 0.0, 0.0)], "odom");
    var profiled = Trajectory.fromPath(profilePath, profileBase, 1.0, 0.5, 0.1);
    var profiledSamples = profiled.samples();
    var respectsLimits = profiledSamples.length > 10 && profiledSamples[0].twist.linear == 0.0
      && profiledSamples[profiledSamples.length - 1].twist.linear == 0.0 && Math.abs(profiled.goal().x - 2.0) < 1e-9;
    for (index in 0...profiledSamples.length - 1) {
      var from = profiledSamples[index];
      var to = profiledSamples[index + 1];
      var interval = to.timeFromStartSeconds - from.timeFromStartSeconds;
      var acceleration = Math.abs(to.twist.linear - from.twist.linear) / interval;
      respectsLimits = respectsLimits && Math.abs(to.twist.linear) <= 1.0 + 1e-9 && acceleration <= 0.801;
    }
    check(respectsLimits,
      "Trajectory parameterization preserves the path and profiles speed under acceleration limits");
    var arcPoses:Array<Pose2> = [];
    for (index in 0...9) {
      var angle = index * 0.125;
      arcPoses.push(new Pose2(2.0 * Math.sin(angle), 2.0 * (1.0 - Math.cos(angle)), angle));
    }
    var arcTrajectory = Trajectory.fromPath(new Path(arcPoses, "odom"), profileBase, 1.0, 0.125, 0.1);
    var maxArcSpeed = 0.0;
    for (sample in arcTrajectory.samples()) maxArcSpeed = Math.max(maxArcSpeed, Math.abs(sample.twist.linear));
    check(maxArcSpeed <= 0.51 && maxArcSpeed > 0.0,
      "Trajectory speed obeys lateral acceleration through a curved path");
    var trajectoryLocalization = new WheelOdometryLocalization(profileBase);
    trajectoryLocalization.reset(new Pose2());
    var trajectoryNavigation = new Navigation(profileBase, trajectoryLocalization, 0.2, 1.0, 1.0);
    trajectoryNavigation.followTrajectory(profiled);
    var trajectoryStatus = trajectoryNavigation.updateObservation(new RobotSnapshot("trajectory-profile",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(2),
      [],
      "trajectory-clock",
      "host"),
      0.1);
    check(switch trajectoryStatus {
      case Following:
        true;
      case _:
        false;
    }
      && switch profileRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].target > 0.0 && targets[1].target > 0.0;
      case _:
        false;
    }, "Navigation tracks a time-parameterized trajectory through MobileBase");

    var reverseTrajectory = Trajectory.fromPath(new Path([new Pose2(), new Pose2(-1.0, 0.0, 0.0)], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    check(reverseTrajectory.sampleAt(reverseTrajectory.durationSeconds * 0.5).twist.linear < 0.0,
      "Trajectory parameterization preserves reverse body velocity");
    var reversingTrajectory = Trajectory.fromPath(new Path([
      new Pose2(),
      new Pose2(-0.4, 0.0, 0.0),
      new Pose2(0.2, 0.0, 0.0)
    ], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    var reversedBeforeCusp = false;
    var stoppedAtCusp = false;
    var forwardAfterCusp = false;
    var reversingSamples = reversingTrajectory.samples();
    for (sample in reversingSamples) {
      if (sample.pose.x < -0.05 && sample.pose.x > -0.4 && sample.twist.linear < 0.0) reversedBeforeCusp = true;
      if (Math.abs(sample.pose.x + 0.4) < 1e-9 && Math.abs(sample.twist.linear) < 1e-9) stoppedAtCusp = true;
      if (sample.pose.x > -0.35 && sample.twist.linear > 0.0) forwardAfterCusp = true;
    }
    check(reversedBeforeCusp && stoppedAtCusp && forwardAfterCusp,
      "Trajectory stops at a gear-change cusp and resumes with the new travel direction");
    var shortTrajectory = Trajectory.fromPath(new Path([new Pose2(), new Pose2(0.04, 0.0, 0.0)], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    check(shortTrajectory.count() >= 3 && shortTrajectory.durationSeconds > 0.0,
      "Trajectory profiles short paths with an interior acceleration sample");
    var ackermannProfileBase = new MobileBase(new FakeRobot("ackermann-profile"),
      new AckermannDrive(0, 1, 1.0, 0.1, 0.2),
      new MotionLimits(1.0, 1.0));
    throws(() -> Trajectory.fromPath(new Path([new Pose2(), new Pose2(1.0, 0.0, 1.0)], "odom"),
      ackermannProfileBase,
      0.5,
      0.5,
      0.1),
      "Trajectory rejects curvature beyond the authored Ackermann steering range");
    throws(() -> Trajectory.fromPath(new Path([new Pose2(), new Pose2(0.0, 0.0, 1.0), new Pose2(1.0, 0.0, 1.0)],
      "odom"),
      profileBase),
      "Trajectory rejects zero-distance pose changes that require an in-place rotation");

    var cornerPath = new Path([new Pose2(0.0, 0.0, 0.0), new Pose2(1.0, 0.0, 0.0), new Pose2(1.0, 1.0, Math.PI * 0.5)],
      "map");
    var firstProjection = cornerPath.project(new Pose2(0.6, 0.2, 0.0), 0.0);
    check(Math.abs(firstProjection.distanceAlongPath - 0.6) < 1e-9
      && Math.abs(firstProjection.crossTrackError - 0.2) < 1e-9
      && Math.abs(firstProjection.distanceToPath - 0.2) < 1e-9,
      "Path projection returns arc length and signed cross-track error");
    var forwardProjection = cornerPath.project(new Pose2(0.2, 0.3, 0.0), 1.2);
    check(forwardProjection.distanceAlongPath >= 1.2 && Math.abs(forwardProjection.crossTrackError - 0.8) < 1e-9,
      "Path projection stays monotonic and signs cross-track relative to the active segment");
    var loopPath = new Path([
      new Pose2(0.0, 0.0),
      new Pose2(1.0, 0.0),
      new Pose2(1.0, 1.0),
      new Pose2(0.0, 1.0),
      new Pose2(0.0, 0.05)
    ],
      "map");
    var nearLoopStart = new Pose2(0.0, 0.04, 0.0);
    var globalLoopProjection = loopPath.project(nearLoopStart, 0.0);
    check(globalLoopProjection.distanceAlongPath > 3.9,
      "unbounded path projection exposes a close future branch at a loop");
    var boundedLoopProjection = loopPath.project(nearLoopStart, 0.0, 0.2);
    check(boundedLoopProjection.distanceAlongPath <= 0.2 && boundedLoopProjection.segmentIndex == 0,
      "bounded path projection stays on the nearby current branch");
    throws(() -> loopPath.project(nearLoopStart, 0.5, 0.4),
      "bounded path projection rejects an upper bound before its minimum");

    var loopRobot = new FakeRobot("nav-loop");
    loopRobot.positions = [0.0, 0.0];
    var loopBase = new MobileBase(loopRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var loopLocalization = new WheelOdometryLocalization(loopBase);
    loopLocalization.reset(nearLoopStart);
    var loopNavigation = new Navigation(loopBase, loopLocalization);
    var loopGoal = new NavigationGoal(loopPath.goal(), "map", 0.001, 0.1);
    loopNavigation.follow(loopPath, loopGoal);
    loopNavigation.updateObservation(new RobotSnapshot("nav-loop",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(2),
      [],
      "loop-clock",
      "host"),
      0.1);
    check(loopNavigation.progressDistance <= 0.05,
      "Navigation does not jump to a later loop branch from a small localization offset");
    var resumedNavigation = new Navigation(loopBase, loopLocalization);
    resumedNavigation.follow(loopPath, loopGoal, null, 2.0);
    equal(resumedNavigation.progressDistance,
      2.0,
      "Navigation accepts an explicit path distance when resuming mid-route");
    throws(() -> resumedNavigation.follow(loopPath, loopGoal, null, loopPath.length + 0.1),
      "Navigation rejects a resume distance outside its path");

    var robot = new FakeRobot("nav-base");
    robot.positions = [0.0, 0.0];
    var base = new MobileBase(robot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var localization = new WheelOdometryLocalization(base);
    var navigation = new Navigation(base, localization, 0.25, 0.4, 0.8);
    var goal = new NavigationGoal(path.goal(), "odom", 0.15, 0.1);
    navigation.follow(path, goal);
    function navSnapshot(sequence:Int, time:Int, left:Float,
        right:Float):RobotSnapshot return new RobotSnapshot("nav-base",
      Int64.ofInt(sequence),
      Int64.ofInt(time),
      [left, right],
      [],
      [],
      1,
      0,
      Int64.ofInt(time + 5),
      [],
      "nav-boot",
      "host");
    var firstStatus = navigation.updateObservation(navSnapshot(1, 10, 0.0, 0.0), 0.1);
    check(switch firstStatus {
      case Following:
        true;
      case _:
        false;
    }, "Navigation starts and updates a path-following request");
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].mode == robotkit.core.JointTargetMode.Velocity && targets[1].mode
          == robotkit.core.JointTargetMode.Velocity && Math.abs(targets[0].target - targets[1].target) < 1e-9;
      case _:
        false;
    }, "path follower commands both differential wheels through MobileBase");
    var finalStatus = navigation.updateObservation(navSnapshot(2, 20, 9.0, 9.0), 0.1);
    check(switch finalStatus {
      case Succeeded:
        true;
      case _:
        false;
    }, "Navigation succeeds when localized pose enters the goal tolerances");
    check(switch robot.lastStop {
      case Normal:
        true;
      case _:
        false;
    }, "Navigation stops the robot on successful arrival");

    localization.reset(new Pose2(0.0, 0.1, 0.0));
    navigation.follow(path);
    var offPathStatus = navigation.updateObservation(navSnapshot(3, 30, 0.0, 0.0), 0.1);
    check(switch offPathStatus {
      case Following:
        true;
      case _:
        false;
    }
      && Math.abs(navigation.crossTrackError - 0.1) < 1e-9,
      "Navigation exposes left-positive cross-track error from localization");

    localization.reset(new Pose2(0.0, 0.0, 0.0));
    var reversePath = new Path([new Pose2(0.0, 0.0, 0.0), new Pose2(-1.0, 0.0, 0.0)], "odom");
    navigation.follow(reversePath);
    var reverseStatus = navigation.updateObservation(navSnapshot(4, 40, 0.0, 0.0), 0.1);
    check(switch reverseStatus {
      case Following:
        true;
      case _:
        false;
    }
      && switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].target < 0.0 && targets[1].target < 0.0;
      case _:
        false;
    }, "Navigation reverses along a path whose authored body heading faces opposite its tangent");

    var overshootRobot = new FakeRobot("nav-overshoot");
    overshootRobot.positions = [0.0, 0.0];
    var overshootBase = new MobileBase(overshootRobot,
      new DifferentialDrive(0, 1, 0.1, 0.5),
      new MotionLimits(1.0, 2.0));
    var overshootLocalization = new WheelOdometryLocalization(overshootBase);
    overshootLocalization.update(new RobotSnapshot("nav-overshoot",
      Int64.ofInt(1),
      Int64.ofInt(10),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(11),
      [],
      "overshoot-clock",
      "host"));
    var overshootNavigation = new Navigation(overshootBase, overshootLocalization, 0.2, 0.5, 1.0);
    var straightGoal = new NavigationGoal(new Pose2(1.0, 0.0, 0.0), "odom", 0.01, 0.1);
    overshootNavigation.follow(new Path([new Pose2(), straightGoal.pose], "odom"), straightGoal);
    overshootNavigation.updateObservation(new RobotSnapshot("nav-overshoot",
      Int64.ofInt(2),
      Int64.ofInt(20),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(21),
      [],
      "overshoot-clock",
      "host"),
      0.1);
    var overshootStatus = overshootNavigation.updateObservation(new RobotSnapshot("nav-overshoot",
      Int64.ofInt(3),
      Int64.ofInt(30),
      [12.0, 12.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(31),
      [],
      "overshoot-clock",
      "host"),
      0.1);
    check(switch overshootStatus {
      case Following:
        true;
      case _:
        false;
    }
      && switch overshootRobot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].target < 0.0 && targets[1].target < 0.0;
      case _:
        false;
    }, "Navigation reverses toward the goal if motion carries the robot past the path end");

    // A differential base turns in place toward a route behind it rather than sweeping an arc, and once
    // it has come within the goal's position tolerance it only turns to the goal heading, even if
    // braking carries it back out.
    function spinning(target:FakeRobot):Bool return switch target.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2
          && Math.abs(targets[0].target + targets[1].target) < 1e-9 && Math.abs(targets[0].target) > 1e-6;
      case _:
        false;
    };
    function wheelSample(name:String, tick:Int, wheel:Float):RobotSnapshot return new RobotSnapshot(name,
      Int64.ofInt(tick),
      Int64.ofInt(tick * 10),
      [wheel, wheel],
      [],
      [],
      1,
      0,
      Int64.ofInt(tick * 10 + 1),
      [],
      name + "-clock",
      "host");
    var turnRobot = new FakeRobot("nav-turn");
    turnRobot.positions = [0.0, 0.0];
    var turnBase = new MobileBase(turnRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var turnLocalization = new WheelOdometryLocalization(turnBase);
    turnLocalization.update(wheelSample("nav-turn", 1, 0.0));
    var turnNavigation = new Navigation(turnBase, turnLocalization, 0.2, 0.5, 1.0, false);
    var behind = new NavigationGoal(new Pose2(-1.0, 0.0, Math.PI), "odom", 0.05, 0.05);
    turnNavigation.follow(new Path([new Pose2(), new Pose2(-0.5, 0.0, Math.PI), behind.pose], "odom"), behind);
    turnNavigation.updateObservation(wheelSample("nav-turn", 2, 0.0), 0.1);
    check(spinning(turnRobot), "Navigation turns in place toward a route that starts behind the robot");
    var latchRobot = new FakeRobot("nav-latch");
    latchRobot.positions = [0.0, 0.0];
    var latchBase = new MobileBase(latchRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var latchLocalization = new WheelOdometryLocalization(latchBase);
    latchLocalization.update(wheelSample("nav-latch", 1, 0.0));
    var latchNavigation = new Navigation(latchBase, latchLocalization, 0.2, 0.5, 1.0, false);
    var sideways = new NavigationGoal(new Pose2(1.0, 0.0, Math.PI / 2), "odom", 0.05, 0.05);
    latchNavigation.follow(new Path([new Pose2(), sideways.pose], "odom"), sideways);
    latchNavigation.updateObservation(wheelSample("nav-latch", 2, 0.0), 0.1);
    // 2 cm short of the goal, inside its 5 cm tolerance: the goal is still ahead, so it closes in.
    latchNavigation.updateObservation(wheelSample("nav-latch", 3, 9.8), 0.1);
    check(switch latchRobot.lastCommand {
      case JointTargets(targets, _):
        targets[0].target > 0.0 && targets[1].target > 0.0;
      case _:
        false;
    }, "Navigation keeps closing in on a goal still ahead inside its tolerance");
    // Rolled 1 cm past it: latched, it turns in place to the goal heading.
    latchNavigation.updateObservation(wheelSample("nav-latch", 4, 10.1), 0.1);
    check(spinning(latchRobot), "Navigation turns to the goal heading once it has reached the goal");
    var latchStatus = latchNavigation.updateObservation(wheelSample("nav-latch", 5, 10.7), 0.1);
    check(switch latchStatus {
      case Following:
        true;
      case _:
        false;
    }
      && spinning(latchRobot), "Navigation keeps turning in place after rolling back out of the position tolerance");

    var noReverseNavigation = new Navigation(overshootBase, overshootLocalization, 0.2, 0.5, 1.0, false);
    noReverseNavigation.follow(new Path([new Pose2(), straightGoal.pose], "odom"), straightGoal);
    check(switch noReverseNavigation.update(0.1) {
      case Failed(message):
        message.indexOf("reverse motion is disabled") >= 0;
      case _:
        false;
    }, "Navigation reports an unrecoverable path-end overshoot when reverse is disabled");

    for (yaw in [0.0, 1.8]) {
      overshootLocalization.reset(new Pose2(1.2, 0.08, yaw));
      overshootLocalization.update(wheelSample("nav-overshoot", 6, 12.0));
      noReverseNavigation.follow(new Path([new Pose2(), straightGoal.pose], "odom"), straightGoal);
      check(switch noReverseNavigation.update(0.1) {
        case Following:
          spinning(overshootRobot);
        case _:
          false;
      }, "Forward-only navigation turns back toward an endpoint outside the final path corridor");
    }

    function commandedSpeedAt(x:Float, id:String):Float {
      var speedRobot = new FakeRobot(id);
      speedRobot.positions = [0.0, 0.0];
      var speedBase = new MobileBase(speedRobot,
        new DifferentialDrive(0, 1, 0.1, 0.5),
        new MotionLimits(1.0, 2.0, 2.0, 10.0));
      var speedLocalization = new WheelOdometryLocalization(speedBase);
      speedLocalization.reset(new Pose2(x, 0.0, 0.0));
      var speedNavigation = new Navigation(speedBase, speedLocalization, 0.2, 0.5, 1.0);
      speedNavigation.follow(path, new NavigationGoal(path.goal(), "odom", 0.005, 0.1));
      speedNavigation.updateObservation(new RobotSnapshot(id,
        Int64.ofInt(1),
        Int64.ofInt(1),
        [0.0, 0.0],
        [],
        [],
        1,
        0,
        Int64.ofInt(2),
        [],
        "speed-clock",
        "host"),
        1.0);
      return switch speedRobot.lastCommand {
        case JointTargets(targets, _):
          (targets[0].target + targets[1].target) * 0.05;
        case _:
          0.0;
      };
    }
    var farSpeed = commandedSpeedAt(0.0, "nav-speed-far");
    var nearSpeed = commandedSpeedAt(0.98, "nav-speed-near");
    check(farSpeed > nearSpeed && nearSpeed > 0.0,
      "Navigation profiles speed down using braking distance near the goal");

    var zoneRobot = new FakeRobot("nav-speed-zone");
    zoneRobot.positions = [0.0, 0.0];
    var zoneBase = new MobileBase(zoneRobot,
      new DifferentialDrive(0, 1, 0.1, 0.5),
      new MotionLimits(1.0, 2.0, 1.0, 10.0));
    zoneBase.command(new Twist2(0.6, 0.0));
    var zoneLocalization = new WheelOdometryLocalization(zoneBase);
    zoneLocalization.reset(new Pose2());
    var zoneNavigation = new Navigation(zoneBase, zoneLocalization, 0.2, 0.8, 1.0);
    var zonePath = new Path([new Pose2(), new Pose2(2.0, 0.0, 0.0)], "odom");
    zoneNavigation.follow(zonePath, null, [new PathSpeedLimit(0.01, 2.0, 0.05)]);
    zoneNavigation.updateObservation(new RobotSnapshot("nav-speed-zone",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(2),
      [],
      "speed-zone-clock",
      "host"),
      1.0);
    var zoneSpeed = switch zoneRobot.lastCommand {
      case JointTargets(targets, _):
        (targets[0].target + targets[1].target) * 0.05;
      case _:
        0.0;
    };
    check(zoneSpeed > 0.14 && zoneSpeed <= 0.151, "Navigation brakes before an upcoming lane speed limit");
    throws(() -> zoneNavigation.follow(zonePath, null, [new PathSpeedLimit(1.0, 2.1, 0.2)]),
      "Navigation rejects speed-limit intervals beyond the path");

    navigation.follow(path);
    navigation.cancel();
    check(switch navigation.status {
      case Cancelled:
        true;
      case _:
        false;
    }, "Navigation supports cancellation");
    navigation.follow(new Path([new Pose2(), new Pose2(1.0, 0.0, 0.0)], "map"));
    var mismatch = navigation.update(0.1);
    check(switch mismatch {
      case Failed(_):
        true;
      case _:
        false;
    }, "Navigation fails explicitly when path and localization frames differ");
  }

  static function testMotionGuard():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("motion-guard-sim");
    var baseLink = model.addLink(new Link("base", "base"));
    var leftLink = model.addLink(new Link("left wheel", "left-wheel"));
    var rightLink = model.addLink(new Link("right wheel", "right-wheel"));
    var left = new Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel");
    left.axis = [0.0, 1.0, 0.0];
    left.limits = new JointLimits(-100.0, 100.0, 20.0, 100.0);
    model.addJoint(left);
    var right = new Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel");
    right.axis = [0.0, 1.0, 0.0];
    right.limits = new JointLimits(-100.0, 100.0, 20.0, 100.0);
    model.addJoint(right);
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.6,
      1.0,
      2.0,
      4.0,
      0.6,
      0.4);
    var lidar = model.addSensor(new Sensor("front lidar", "lidar", 0.0, "sensor/front-lidar"));
    lidar.rayCount = 64;
    lidar.maxRange = 5.0;

    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.01);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("motion-guard-sim",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var localization = new FixedLocalization(new LocalizationState(Int64.ofInt(0),
      new Pose2(),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(0),
      Int64.ofInt(0),
      "sim-clock",
      "host-clock"));
    var lidarPerception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/front-lidar", 0.08, 0.05, 0.4);
    var framedPerception = new FrameAwarePerception(lidarPerception, localization);
    var navigation = new Navigation(base, localization, 0.2, 0.6, 1.0);
    var guard = new MotionGuard(navigation, null, 0.2, 2.0, 0.15, 0.5);
    var path = new Path([new Pose2(), new Pose2(5.0, 0.0, 0.0)], "map");
    navigation.follow(path);

    function observe(tick:Int):PerceptionSnapshot {
      simulationHarness.step(Int64.ofInt(tick));
      robot.snapshot();
      return framedPerception.observe(robot.streams().latestFrames());
    }
    var clear = observe(1);
    equal(clear.obstacles().length, 0, "simulated LiDAR reports a clear path initially");
    guard.update(clear, 1.0);
    check(switch guard.state {
      case Clear:
        true;
      case _:
        false;
    }
      && base.currentCommand().linear > 0.5, "MotionGuard leaves navigation speed unchanged when the path is clear");

    var objectId = simulationHarness.spawnBox([1.0, 0.0, 0.0], [0.1, 0.1, 0.1]);
    var detected = observe(2);
    check(detected.obstacles().length > 0, "simulated LiDAR perception detects an obstacle in the navigation corridor");
    guard.update(detected, 0.1);
    var approachSpeed = base.currentCommand().linear;
    check(switch guard.state {
      case Approaching(_, _, _):
        true;
      case _:
        false;
    }
      && approachSpeed > 0.0 && approachSpeed < 0.6,
      "MotionGuard reduces navigation speed inside the stopping envelope");

    simulationHarness.teleportObject(objectId, [0.55, 0.0, 0.0]);
    var blocked = observe(3);
    check(blocked.obstacles().length > 0, "simulated perception continues observing an obstacle near the footprint");
    guard.update(blocked, 0.1);
    guard.update(blocked, 0.1);
    check(switch guard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9,
      "MotionGuard commands a stop when obstacle clearance reaches its margin");

    simulationHarness.removeObject(objectId);
    var resumed = observe(4);
    equal(resumed.obstacles().length, 0, "simulated LiDAR clears the removed obstacle");
    guard.update(resumed, 0.1);
    check(switch guard.state {
      case Clear:
        true;
      case _:
        false;
    }
      && base.currentCommand().linear > 0.0, "MotionGuard lets navigation resume after the obstacle is removed");
    var unframedObstacle = new Obstacle(new Detection("unframed-obstacle",
      "obstacle",
      1.0,
      new Pose2(1.0, 0.0),
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(10),
      Int64.ofInt(10),
      "sim-clock",
      "host-clock"),
      0.1);
    guard.update(new PerceptionSnapshot([], [unframedObstacle]), 0.1);
    check(switch guard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }, "MotionGuard blocks when obstacle frame transforms are unavailable");
    guard.detach();

    // Stopped short of an obstacle ahead and to the side, the base may turn away from it: it is held
    // only by an obstacle within reach of its turning circle, not by the corridor it is not driving down.
    var corner = new Obstacle(new Detection("corner",
      "obstacle",
      1.0,
      new Pose2(0.5, 0.35),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(10),
      Int64.ofInt(10),
      "sim-clock",
      "host-clock"),
      0.1);
    var driving = new Navigation(base, localization, 0.2, 0.6, 1.0);
    var corridorGuard = new MotionGuard(driving, null, 0.2, 2.0, 0.1, 0.5);
    driving.follow(new Path([new Pose2(), new Pose2(5.0, 0.0, 0.0)], "map"));
    corridorGuard.update(new PerceptionSnapshot([], [corner]), 0.1);
    check(switch corridorGuard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9,
      "MotionGuard stops a base driving at an obstacle inside its margin");
    driving.cancel();
    driving.follow(new Path([new Pose2(0.0, 0.0, Math.PI * 0.75), new Pose2(-3.0, 3.0, Math.PI * 0.75)], "map"));
    corridorGuard.update(new PerceptionSnapshot([], [corner]), 0.1);
    check(switch corridorGuard.state {
      case Clear:
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9 && Math.abs(base.currentCommand().angular) > 0.1,
      'MotionGuard lets a stopped base turn away from an obstacle it cannot drive at (${corridorGuard.state}, ${base.currentCommand().linear}, ${base.currentCommand().angular})');
    // Held short of it but asked to curve away, it pivots instead of stopping dead.
    driving.cancel();
    driving.follow(new Path([new Pose2(0.0, 0.0, -0.46), new Pose2(3.0, -1.5, -0.46)], "map"));
    corridorGuard.update(new PerceptionSnapshot([], [corner]), 0.1);
    check(switch corridorGuard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9 && base.currentCommand().angular < -0.05,
      'MotionGuard lets a base held short of an obstacle pivot away along its route (${corridorGuard.state}, ${base.currentCommand().linear}, ${base.currentCommand().angular})');
    var touching = new Obstacle(new Detection("touching",
      "obstacle",
      1.0,
      new Pose2(0.4, 0.3),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(10),
      Int64.ofInt(10),
      "sim-clock",
      "host-clock"),
      0.1);
    corridorGuard.update(new PerceptionSnapshot([], [touching]), 0.1);
    check(switch corridorGuard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().angular) < 1e-9,
      "MotionGuard holds a stopped base whose turn would swing into an obstacle");
    corridorGuard.detach();

    // The guard judges the costmap's dynamic layer, so it holds for what the costmap remembers: an obstacle
    // seen and then out of view still slows the base until the memory times out or a scan sees through it.
    function at(x:Float, y:Float, yaw:Float = 0.0,
        half:Float = 0.0):Obstacle return new Obstacle(new Detection("remembered",
      "obstacle",
      1.0,
      new Pose2(x, y, yaw),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock"),
      0.1,
      half);
    var memoryMap = new Costmap2(new OccupancyGrid2(0.5, new Pose2(-5.0, -5.0), 20, 20, "map", OccupancyCell.Free),
      0.3,
      false,
      0.0,
      0.0,
      3.0);
    var remembering = new Navigation(base, localization, 0.2, 0.6, 1.0);
    var rememberingGuard = new MotionGuard(remembering, null, 0.2, 2.0, 0.1, 0.5, memoryMap);
    remembering.follow(new Path([new Pose2(), new Pose2(5.0, 0.0, 0.0)], "map"));
    function held():Bool return switch rememberingGuard.state {
      case Clear:
        false;
      case _:
        true;
    };
    memoryMap.senseObstacles([at(0.75, 0.0)], null, 0.1);
    rememberingGuard.update(new PerceptionSnapshot([], [at(0.75, 0.0)]), 0.1);
    check(held(), "MotionGuard slows for an obstacle in the costmap");
    memoryMap.senseObstacles([], null, 1.0);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard still holds for an obstacle the sensor has lost sight of");
    var blank = new SensorFrame("scan",
      "lidar",
      "base",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [for (_ in 0...72) 6.0],
      Int64.ofInt(1),
      "base",
      null,
      null,
      "sim-clock",
      "host-clock");
    memoryMap.senseObstacles([], new LidarFreeSpace(6.0).viewing(blank, new Pose2(-3.0, 0.0, 0.0)), 0.1);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(!held() && memoryMap.dynamicLayer().length == 0,
      "MotionGuard lets go once a scan sees through the obstacle's place");
    memoryMap.senseObstacles([at(0.75, 0.0)], null, 0.1);
    memoryMap.senseObstacles([], null, 2.9);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard holds until the memory runs out");
    memoryMap.senseObstacles([], null, 0.2);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(!held(), "MotionGuard releases when the memory runs out");
    // A long wall beside the route is a segment, not a disk as wide as the wall is long.
    memoryMap.senseObstacles([at(1.5, 0.6, 0.0, 1.5)], null, 0.1);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(!held(), "MotionGuard lets a base pass a long wall beside its corridor");
    memoryMap.senseObstacles([at(0.9, 0.0, Math.PI / 2, 0.6)], null, 0.1);
    rememberingGuard.update(new PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard holds for a wall across its corridor");
    rememberingGuard.detach();
    robot.close();
    simulationHarness.dispose();
  }

  static function testGridPlanning():Void {
    var rotated = new OccupancyGrid2(0.5,
      new Pose2(10.0, 20.0, Math.PI * 0.5), 4, 3, "rotated-map", OccupancyCell.Free);
    var worldCenter = rotated.cellCenter(2, 1);
    var roundTrip = rotated.worldToCell(worldCenter);
    check(roundTrip != null && roundTrip.x == 2 && roundTrip.y == 1,
      "occupancy grid maps cell centers through rotated origins");
    check(rotated.worldToCell(rotated.origin.compose(new Pose2(-0.01, 0.0))) == null,
      "occupancy grid rejects poses outside its lower-left boundary");

    var grid = new OccupancyGrid2(1.0, new Pose2(), 7, 7, "map", OccupancyCell.Free);
    for (y in 0...5) grid.setCell(3, y, OccupancyCell.Occupied);
    var costmap = new Costmap2(grid, 0.2, true, 0.5, 2.0);
    check(!costmap.isTraversable(2, 2), "costmap inflates static obstacles by the robot footprint");
    check(costmap.isTraversable(3, 6), "costmap preserves clearance beyond the inflated obstacle boundary");
    var planner = new AStarPlanner(costmap);
    var start = grid.cellCenter(0, 3);
    var goalCenter = grid.cellCenter(6, 3);
    var goal = new Pose2(goalCenter.x, goalCenter.y, 0.4);
    var path = planner.plan(start, goal);
    equal(path.frameId, "map", "grid planner frames its path in the map frame");
    equal(path.goal().yaw, goal.yaw, "grid planner preserves the requested final heading");
    var visitsGap = false;
    var pathSignature:Array<String> = [];
    for (point in path.poses()) {
      var mapped = grid.worldToCell(point);
      check(mapped != null, "A* path waypoints remain inside the occupancy grid");
      var cell:GridCell2 = mapped ?? throw new Exception("Missing cell");
      check(costmap.isTraversable(cell.x, cell.y), "A* path waypoints remain in traversable costmap cells");
      if (cell.y >= 5) visitsGap = true;
      pathSignature.push('${cell.x},${cell.y}');
    }
    check(visitsGap, "A* routes around a wall through its only open gap");
    var repeatedPath = planner.plan(start, goal);
    var repeatedSignature:Array<String> = [];
    for (point in repeatedPath.poses()) {
      var cell:GridCell2 = grid.worldToCell(point) ?? throw new Exception("Missing cell");
      repeatedSignature.push('${cell.x},${cell.y}');
    }
    equal(repeatedSignature.join(";"),
      pathSignature.join(";"), "A* uses deterministic tie-breaking for repeated plans");

    var unknownGrid = new OccupancyGrid2(1.0, new Pose2(), 5, 1, "map", OccupancyCell.Free);
    unknownGrid.setCell(2, 0, OccupancyCell.Unknown);
    var unknownCostmap = new Costmap2(unknownGrid, 0.0, true, 0.0, 0.0);
    var unknownPlanner = new AStarPlanner(unknownCostmap);
    throws(() -> unknownPlanner.plan(unknownGrid.cellCenter(0, 0), unknownGrid.cellCenter(4, 0)),
      "A* treats unknown cells as blocked by default");

    var dynamicGrid = new OccupancyGrid2(1.0, new Pose2(), 5, 5, "map", OccupancyCell.Free);
    var dynamicCostmap = new Costmap2(dynamicGrid, 0.0, false, 1.0, 2.0);
    var dynamicObstacle = new Obstacle(new Detection("dynamic-obstacle",
      "obstacle",
      1.0,
      new Pose2(2.5, 2.5),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock"),
      0.1);
    dynamicCostmap.setDynamicObstacles([dynamicObstacle]);
    check(!dynamicCostmap.isTraversable(2, 2), "costmap rasterizes dynamic perception obstacles");
    check(dynamicCostmap.isTraversable(3, 2) && dynamicCostmap.cellCost(3, 2) > 0.0,
      "costmap assigns soft costs around dynamic obstacles");
    dynamicCostmap.clearDynamicObstacles();
    check(dynamicCostmap.isTraversable(2, 2) && dynamicCostmap.cellCost(3, 2) == 0.0,
      "costmap clears removed dynamic obstacles");
    // The grid's own layer survives dynamic changes, and an unchanged set is not redrawn.
    dynamicGrid.setCell(0, 0, OccupancyCell.Occupied);
    dynamicCostmap.refresh();
    dynamicCostmap.setDynamicObstacles([dynamicObstacle]);
    var drawn = dynamicCostmap.revision;
    dynamicCostmap.setDynamicObstacles([dynamicObstacle]);
    check(dynamicCostmap.revision == drawn && dynamicCostmap.dynamicLayer().length == 1
      && !dynamicCostmap.isTraversable(0,
      0) && !dynamicCostmap.isTraversable(2,
      2),
      "costmap keeps an unchanged dynamic layer as it is");
    dynamicCostmap.clearDynamicObstacles();
    check(dynamicCostmap.revision == drawn + 1 && !dynamicCostmap.isTraversable(0, 0)
      && dynamicCostmap.isTraversable(2, 2),
      "costmap clearing the dynamic layer leaves the grid's obstacles");

    // Obstacles the sensor has lost sight of stay for the costmap's memory, unless a scan sees through their place.
    function sightingAt(x:Float, y:Float):Obstacle return new Obstacle(new Detection("sighting",
      "obstacle",
      1.0,
      new Pose2(x, y),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock"),
      0.3);
    function scanOf(ranges:Array<Float>):FreeSpaceView return new LidarFreeSpace(6.0).viewing(new SensorFrame("lidar",
      "lidar",
      "base",
      Int64.ofInt(1),
      Int64.ofInt(1),
      ranges,
      Int64.ofInt(1),
      "base",
      null,
      null,
      "sim-clock",
      "host-clock"),
      new Pose2(0.0, 5.0, 0.0));
    var memoryGrid = new OccupancyGrid2(0.5, new Pose2(), 20, 20, "map", OccupancyCell.Free);
    var memory = new Costmap2(memoryGrid, 0.0, false, 0.0, 0.0, 5.0);
    memory.senseObstacles([sightingAt(5.0, 5.0)], null, 0.1);
    check(!memory.isTraversable(10, 10), "a sensed obstacle blocks the costmap");
    memory.senseObstacles([], null, 1.0);
    check(!memory.isTraversable(10, 10) && memory.dynamicLayer().length == 1,
      "an obstacle out of view keeps blocking while the memory lasts");
    var remembered = memory.revision;
    memory.senseObstacles([], null, 0.0);
    check(memory.revision == remembered, "an unchanged remembered layer costs nothing");
    memory.senseObstacles([sightingAt(5.2, 5.0)], null, 1.0);
    check(memory.dynamicLayer().length == 1 && memory.dynamicLayer()[0].detection.pose.x == 5.2,
      "an obstacle seen again replaces its memory");
    memory.senseObstacles([], null, 4.5);
    check(!memory.isTraversable(10, 10), "a memory is counted from when the obstacle was last seen");
    memory.senseObstacles([], null, 1.0);
    check(memory.isTraversable(10, 10) && memory.dynamicLayer().length == 0,
      "an obstacle out of view is forgotten when the memory runs out");
    // The sensor at (0, 5) facing +x: 72 rays, one every five degrees, the first straight at the obstacle.
    memory.senseObstacles([sightingAt(5.0, 5.0)], null, 0.1);
    var nothing = [for (_ in 0...72) 6.0];
    var seesBox = nothing.copy();
    seesBox[0] = 4.8;
    var occluded = nothing.copy();
    occluded[0] = 3.0;
    memory.senseObstacles([], scanOf(seesBox), 0.1);
    check(!memory.isTraversable(10, 10), "a scan that still returns from the obstacle's place keeps it");
    memory.senseObstacles([], scanOf(occluded), 0.1);
    check(!memory.isTraversable(10, 10), "a scan that is blocked short of the obstacle's place says nothing of it");
    memory.senseObstacles([], scanOf(nothing), 0.1);
    check(memory.isTraversable(10, 10) && memory.dynamicLayer().length == 0,
      "a scan that sees through the obstacle's place clears it");
    var forgetful = new Costmap2(new OccupancyGrid2(0.5, new Pose2(), 20, 20, "map", OccupancyCell.Free),
      0.0,
      false,
      0.0,
      0.0);
    forgetful.senseObstacles([sightingAt(5.0, 5.0)], null, 0.1);
    forgetful.senseObstacles([], null, 0.1);
    check(forgetful.isTraversable(10, 10), "without a memory only the latest observation counts");

    // A 0.1 m obstacle and a 0.3 m robot: a cell is lethal within 0.4 m of the
    // obstacle and blocked within 0.4 m plus half a 0.2 m cell diagonal.
    var marginGrid = new OccupancyGrid2(0.2, new Pose2(), 25, 25, "map", OccupancyCell.Free);
    var marginCostmap = new Costmap2(marginGrid, 0.3, false, 0.3, 2.0);
    marginCostmap.setDynamicObstacles([new Obstacle(new Detection("margin-obstacle",
      "obstacle",
      1.0,
      new Pose2(2.0, 2.0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock"),
      0.1)]);
    check(!marginCostmap.isTraversable(12,
      10) && !marginCostmap.isLethal(12, 10) && marginCostmap.isLethal(10, 10) && marginCostmap.isLethal(
      -1,
      0),
      "costmap separates lethal cells from its blocked discretization margin");
    var marginPlanner = new AStarPlanner(marginCostmap);
    var marginGoal = new Pose2(4.3, 3.9);
    var escapePath = marginPlanner.plan(new Pose2(2.47, 2.0), marginGoal);
    var reachedFree = false;
    var escapeIsClean = true;
    var escapePoses = escapePath.poses();
    for (index in 1...escapePoses.length) {
      var cell:GridCell2 = marginGrid.worldToCell(escapePoses[index]) ?? throw new Exception("Missing cell");
      if (marginCostmap.isLethal(cell.x, cell.y)) escapeIsClean = false;
      if (marginCostmap.isTraversable(cell.x, cell.y)) reachedFree = true;
      else if (reachedFree) escapeIsClean = false;
    }
    check(reachedFree && escapeIsClean, "A* escapes a start in the blocked margin without lethal cells or re-entry");
    throws(() -> marginPlanner.plan(new Pose2(2.1, 2.0), marginGoal),
      "A* finds no route out of a start surrounded by lethal cells");
    throws(() -> marginPlanner.plan(marginGoal,
      new Pose2(2.47, 2.0)), "A* still rejects a goal in a blocked cell");
  }

  static function testNavigator():Void {
    var recoveryRobot = new FakeRobot("navigator-recovery");
    recoveryRobot.positions = [0.0, 0.0];
    var recoveryBase = new MobileBase(recoveryRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 1.0));
    var recoveryLocalization = new FixedLocalization(new LocalizationState(Int64.ofInt(0),
      new Pose2(0.5, 0.5),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(0),
      Int64.ofInt(0),
      "recovery-clock",
      "host-clock"));
    var recoveryNavigation = new Navigation(recoveryBase, recoveryLocalization);
    var recoveryGrid = new OccupancyGrid2(1.0, new Pose2(), 7, 1, "map", OccupancyCell.Free);
    var recoveryCostmap = new Costmap2(recoveryGrid, 0.0, false, 0.0, 0.0);
    var recoveryNavigator = new Navigator(recoveryNavigation, new AStarPlanner(recoveryCostmap), recoveryCostmap, 0.1);
    var recoveryGoal = new NavigationGoal(recoveryGrid.cellCenter(6, 0), "map");
    recoveryNavigator.navigateTo(recoveryGoal);
    var blockingObstacle = new Obstacle(new Detection("recovery-blocker",
      "obstacle",
      1.0,
      recoveryGrid.cellCenter(3, 0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "recovery-clock",
      "host-clock"),
      0.1);
    var blockedStatus = recoveryNavigator.update(new PerceptionSnapshot([], [blockingObstacle]), 0.1);
    check(switch blockedStatus {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    }
      && switch recoveryRobot.lastStop {
      case Normal:
        true;
      case _:
        false;
    }, "Navigator stops and reports blocked when no route exists");
    var recoveredStatus = recoveryNavigator.update(new PerceptionSnapshot(), 0.1);
    check((switch (recoveredStatus) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }) && recoveryNavigator.replanCount >= 2,
      "Navigator retries and resumes when a blocked route becomes clear");
    recoveryNavigator.cancel();

    // A robot that has cut into an obstacle's blocked margin, touching
    // nothing, keeps navigating out of it instead of deadlocking on its own
    // cell; the route ahead of the escape stays checked as usual.
    var marginRobot = new FakeRobot("navigator-margin");
    marginRobot.positions = [0.0, 0.0];
    var marginBase = new MobileBase(marginRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 1.0));
    var marginLocalization = new FixedLocalization(new LocalizationState(Int64.ofInt(0),
      new Pose2(2.47, 1.0),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(0),
      Int64.ofInt(0),
      "margin-clock",
      "host-clock"));
    var marginNavigation = new Navigation(marginBase, marginLocalization);
    var marginGrid = new OccupancyGrid2(0.2, new Pose2(), 30, 10, "map", OccupancyCell.Free);
    var marginCostmap = new Costmap2(marginGrid, 0.3, false, 0.0, 0.0);
    var marginObstacle = new Obstacle(new Detection("margin-obstacle",
      "obstacle",
      1.0,
      new Pose2(2.0, 1.0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "margin-clock",
      "host-clock"),
      0.1);
    marginCostmap.setDynamicObstacles([marginObstacle]);
    var marginNavigator = new Navigator(marginNavigation, new AStarPlanner(marginCostmap), marginCostmap, 0.1);
    var marginStatus = marginNavigator.navigateTo(new NavigationGoal(new Pose2(5.0, 1.0), "map"));
    for (_ in 0...5) marginStatus = marginNavigator.update(new PerceptionSnapshot([], [marginObstacle]), 0.1);
    check((switch (marginStatus) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }) && marginNavigator.replanCount == 0,
      'Navigator escapes a blocked margin without deadlocking or replanning ($marginStatus)');
    var wall = new Obstacle(new Detection("margin-wall",
      "obstacle",
      1.0,
      new Pose2(4.0, 1.0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "margin-clock",
      "host-clock"),
      0.9);
    marginStatus = marginNavigator.update(new PerceptionSnapshot([], [marginObstacle, wall]), 0.1);
    check(switch marginStatus {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    }
      && marginNavigator.replanCount == 1, "Navigator still replans when the route ahead of an escape becomes blocked");
    marginNavigator.cancel();

    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("navigator-sim");
    var baseLink = model.addLink(new Link("base", "link/base"));
    var leftLink = model.addLink(new Link("left wheel", "link/left-wheel"));
    var rightLink = model.addLink(new Link("right wheel", "link/right-wheel"));
    var left = new Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel");
    left.axis = [0.0, 1.0, 0.0];
    left.limits = new JointLimits(-100.0, 100.0, 20.0, 100.0);
    model.addJoint(left);
    var right = new Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel");
    right.axis = [0.0, 1.0, 0.0];
    right.limits = new JointLimits(-100.0, 100.0, 20.0, 100.0);
    model.addJoint(right);
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.8,
      1.5,
      1.5,
      2.0,
      0.6,
      0.4);
    var lidarFrame = model.addFrame(new Frame("lidar mount", baseLink, "frame/lidar"));
    lidarFrame.position = [0.3, 0.0, 0.2];
    var lidar = model.addSensor(new Sensor("front lidar", "lidar", 0.0, "sensor/front-lidar"));
    lidar.frame = lidarFrame;
    lidar.rayCount = 64;
    lidar.maxRange = 4.0;

    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("navigator-sim",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var localization = new SimulationTruthLocalization(simulation, 0, "map", baseLink.id);
    var scenarioLocalization = new QualityOverrideLocalization(localization);
    var lidarPerception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/front-lidar", 0.12, 0.05, 0.25, 0.4);
    var framedPerception = new FrameAwarePerception(lidarPerception, localization);
    var navigation = new Navigation(base, scenarioLocalization, 0.25, 0.55, 1.2);
    var grid = new OccupancyGrid2(0.2, new Pose2(-2.0, -2.5), 50, 25, "map", OccupancyCell.Free);
    var footprint = base.footprint;
    if (footprint == null) throw "Simulation scenario requires a robot footprint";
    var costmap = new Costmap2(grid, footprint.radius, true, 0.3, 1.5);
    var planner = new AStarPlanner(costmap);
    var guard = new MotionGuard(navigation, footprint, 0.2, 1.5, 0.1, 0.4);
    var navigator = new Navigator(navigation, planner, costmap, 0.2, guard);

    // The articulated physics backend does not model wheel traction, so an ideal
    // differential-drive plant couples commanded wheel rates to the chassis.
    var plant = new DifferentialDrivePlant(simulationHarness, 0, base);
    var lastPerception = new PerceptionSnapshot();
    function robotObservation(tick:Int):RobotSnapshot return plant.step(Int64.ofInt(tick));
    function perceive(snapshot:RobotSnapshot):PerceptionSnapshot {
      lastPerception = framedPerception.observeRobotSnapshot(snapshot,
        model,
        blueprint,
        baseLink.id,
        robot.streams().latestFrames());
      return lastPerception;
    }
    function observe(tick:Int):PerceptionSnapshot return perceive(robotObservation(tick));
    var initialPerception = observe(1);
    equal(initialPerception.obstacles().length, 0, "simulated navigation starts with a clear LiDAR observation");
    var initialState = requireLocalizationState(localization);
    var offPathGoalPose = new Pose2(initialState.pose.x + 1.0, initialState.pose.y, initialState.pose.yaw);
    var offPathGoal = new NavigationGoal(offPathGoalPose, "map", 0.12, 0.15);
    var goalRunner = new SkillRunner();
    var goalSkill = new GoTo(navigator, offPathGoal, perceive);
    check((switch (goalRunner.start(goalSkill)) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (navigator.status) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }),
      "GoTo plans and starts a goal through SkillRunner");

    plant.teleport(new Pose2(plant.pose.x, plant.pose.y + 0.6, plant.pose.yaw));
    var tick = 2;
    var goalStatus = goalRunner.update(robotObservation(tick++), 0.02);
    var status = navigator.status;
    var initialOffPathError = Math.abs(navigation.crossTrackError);
    while (tick < 1000 && (switch (goalStatus) {
      case SkillStatus.Running: true;
      default: false;
    })) {
      goalStatus = goalRunner.update(robotObservation(tick++), 0.02);
      status = navigator.status;
    }
    var offPathFinal = requireLocalizationState(localization);
    check(initialOffPathError >= 0.45 && (switch (goalStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && (switch (status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    })
      && goalRunner.result() != null && Math.abs(offPathFinal.pose.x - offPathGoalPose.x) <= 0.16
      && Math.abs(offPathFinal.pose.y - offPathGoalPose.y) <= 0.16,
      "SkillRunner GoTo reaches its goal after starting off the planned path");

    var goalPose = new Pose2(initialState.pose.x + 4.0, initialState.pose.y, initialState.pose.yaw);
    var goal = new NavigationGoal(goalPose, "map", 0.12, 0.15);
    var obstacleGoalSkill = new GoTo(navigator, goal, perceive);
    var obstacleGoalStatus = goalRunner.start(obstacleGoalSkill);
    check((switch (obstacleGoalStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (navigator.status) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }),
      "GoTo starts another simulated goal before an obstacle appears");
    for (_ in 0...40) {
      obstacleGoalStatus = goalRunner.update(robotObservation(tick++), 0.02);
      status = navigator.status;
    }
    var movingState = requireLocalizationState(localization);
    check(movingState.pose.x > offPathFinal.pose.x + 0.05,
      "Navigator advances the simulated robot before an obstacle appears");
    var obstaclePose = movingState.pose.compose(new Pose2(1.3, 0.0));
    simulationHarness.spawnBox([obstaclePose.x, obstaclePose.y, 0.2], [0.12, 0.12, 0.3]);

    var detectedObstacle = false;
    var pathDetoured = false;
    for (_ in 0...1200) {
      obstacleGoalStatus = goalRunner.update(robotObservation(tick++), 0.02);
      if (lastPerception.obstacles().length > 0) detectedObstacle = true;
      status = navigator.status;
      var currentPath:Null<Path> = navigator.activePath;
      if (navigator.replanCount > 0 && currentPath != null) {
        for (point in currentPath.poses()) if (Math.abs(point.y - goalPose.y) > 0.45) pathDetoured = true;
      }
      if ((switch (obstacleGoalStatus) {
        case SkillStatus.Succeeded: true;
        default: false;
      })) break;
    }
    check(detectedObstacle, "simulated LiDAR perception detects an obstacle during navigation");
    check(navigator.replanCount > 0 && pathDetoured, "Navigator replans onto a route around the detected obstacle");
    var finalState = requireLocalizationState(localization);
    var routeSummary:Array<String> = [];
    var finalPath:Null<Path> = navigator.activePath;
    if (finalPath != null) {
      var routePoints = finalPath.poses();
      for (index in 0...Math.min(12, routePoints.length).toInt()) {
        var point = routePoints[index];
        routeSummary.push('${point.x},${point.y},${point.yaw}');
      }
    }
    check((switch (obstacleGoalStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && (switch (status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    }),
      'GoTo reaches its goal through SkillRunner after replanning (state: ${status}, pose: ${finalState.pose.x},${finalState.pose.y},${finalState.pose.yaw}, goal: ${goalPose.x},${goalPose.y}, replans: ${navigator.replanCount}, guard: ${guard.state}, command: ${base.currentCommand().linear},${base.currentCommand().angular}, path: ${routeSummary.join(";")})');
    var finalDx = finalState.pose.x - goalPose.x;
    var finalDy = finalState.pose.y - goalPose.y;
    check(Math.sqrt(finalDx * finalDx + finalDy * finalDy) <= 0.16,
      "replanned simulated route ends inside the goal position tolerance");

    var resumeGoal = new NavigationGoal(new Pose2(finalState.pose.x + 0.8, finalState.pose.y, finalState.pose.yaw),
      "map",
      0.12,
      0.15);
    check(switch navigator.navigateTo(resumeGoal) {
      case NavigatorStatus.Navigating:
        true;
      case _:
        false;
    }, "Navigator accepts a follow-up goal before localization dropout");
    scenarioLocalization.setQualityOverride(Invalid);
    status = navigator.update(observe(tick++), 0.02);
    check(switch status {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9 && Math.abs(base.currentCommand().angular) < 1e-9,
      "simulated Navigator stops and blocks when localization becomes invalid");
    scenarioLocalization.setQualityOverride(Good);
    for (_ in 0...1000) {
      if ((switch (status) {
        case NavigatorStatus.Succeeded: true;
        default: false;
      })) break;
      status = navigator.update(observe(tick++), 0.02);
    }
    check((switch (status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    }) && navigator.replanCount > 0,
      "simulated Navigator replans and reaches its goal after localization recovers");

    navigator.cancel();
    var reverseStart = requireLocalizationState(localization);
    var reverseGoalPose = new Pose2(reverseStart.pose.x - 0.65, reverseStart.pose.y, reverseStart.pose.yaw);
    var reverseGoal = new NavigationGoal(reverseGoalPose, "map", 0.12, 0.2);
    navigation.follow(new Path([reverseStart.pose, reverseGoalPose], "map"), reverseGoal);
    var reverseStatus = navigation.update(0.02);
    var commandedReverse = base.currentCommand().linear < 0.0;
    for (_ in 0...500) {
      if ((switch (reverseStatus) {
        case NavigationStatus.Succeeded: true;
        default: false;
      })) break;
      observe(tick++);
      reverseStatus = navigation.update(0.02);
    }
    var reverseFinal = requireLocalizationState(localization);
    check(commandedReverse
      && (switch (reverseStatus) {
        case NavigationStatus.Succeeded: true;
        default: false;
      }) && Math.abs(reverseFinal.pose.x - reverseGoalPose.x) <= 0.16,
        "simulated path follower executes and completes a reverse section");

    var wallColumn = 36;
    for (y in 0...grid.height) if (y < 7 || y > 17) grid.setCell(wallColumn, y, OccupancyCell.Occupied);
    costmap.refresh();
    var narrowGoalPose = new Pose2(7.0, 0.0, 0.0);
    status = navigator.navigateTo(new NavigationGoal(narrowGoalPose, "map", 0.14, 0.2));
    check(switch status {
      case NavigatorStatus.Navigating:
        true;
      case _:
        false;
    }, "Navigator plans through a footprint-inflated narrow passage");
    var usedNarrowGap = false;
    var narrowPath = navigator.activePath;
    if (narrowPath != null) {
      for (point in narrowPath.poses()) {
        var cell = grid.worldToCell(point);
        if (cell != null && cell.x == wallColumn && cell.y >= 7 && cell.y <= 17) usedNarrowGap = true;
      }
    }
    for (_ in 0...1200) {
      if ((switch (status) {
        case NavigatorStatus.Succeeded: true;
        default: false;
      })) break;
      status = navigator.update(observe(tick++), 0.02);
    }
    var narrowFinal = requireLocalizationState(localization);
    check(usedNarrowGap && (switch (status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    }) && Math.abs(narrowFinal.pose.x - narrowGoalPose.x) <= 0.18,
      "simulated Navigator traverses the narrow passage and reaches its goal");
    navigator.cancel();
    robot.close();
    simulationHarness.dispose();
  }

  static function testGoToBlockedTimeout():Void {
    var robot = new FakeRobot("goto-blocked");
    robot.positions = [0.0, 0.0];
    var base = new MobileBase(robot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 1.0));
    var localization = new FixedLocalization(new LocalizationState(Int64.ofInt(0),
      new Pose2(0.5, 0.5),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(0),
      Int64.ofInt(0),
      "blocked-clock",
      "host-clock"));
    var navigation = new Navigation(base, localization);
    var grid = new OccupancyGrid2(1.0, new Pose2(), 7, 1, "map", OccupancyCell.Free);
    var costmap = new Costmap2(grid, 0.0, false, 0.0, 0.0);
    var navigator = new Navigator(navigation, new AStarPlanner(costmap), costmap, 0.1);
    var goal = new NavigationGoal(grid.cellCenter(6, 0), "map");
    var blocker = new Obstacle(new Detection("goto-blocker",
      "obstacle",
      1.0,
      grid.cellCenter(3, 0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "blocked-clock",
      "host-clock"),
      0.1);
    var blocked = new PerceptionSnapshot([], [blocker]);
    var clear = new PerceptionSnapshot();
    var perception = blocked;
    var observation = robot.snapshot();
    function isBlocked():Bool return switch navigator.status {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    };

    var sustained = new GoTo(navigator, goal, _ -> perception, 0.35);
    throws(() -> new GoTo(navigator, goal, _ -> perception, -1.0),
      "GoTo rejects a negative blocked timeout");
    sustained.start();
    for (_ in 0...3) sustained.update(observation, 0.1);
    check((switch (sustained.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && isBlocked() && navigator.replanCount >= 2,
      "GoTo keeps running while the Navigator retries within its blocked timeout");
    sustained.update(observation, 0.1);
    var sustainedMessage = switch sustained.status() {
      case Failed(message):
        message;
      case _:
        "";
    };
    check(sustainedMessage.indexOf("GoTo remained blocked beyond its timeout") == 0
      && sustainedMessage.length > "GoTo remained blocked beyond its timeout: ".length
      && (switch (navigator.status) {
        case NavigatorStatus.Cancelled: true;
        default: false;
      }) && switch robot.lastStop {
      case Normal:
        true;
      case _:
        false;
    }, 'GoTo fails with the blocked reason and stops the Navigator after sustained blocking ($sustainedMessage)');

    perception = blocked;
    var recovering = new GoTo(navigator, goal, _ -> perception, 0.35);
    recovering.start();
    recovering.update(observation, 0.1);
    recovering.update(observation, 0.1);
    check((switch (recovering.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && isBlocked(), "GoTo starts a second blocked interval");
    perception = clear;
    recovering.update(observation, 0.1);
    check((switch (recovering.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (navigator.status) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }),
      "GoTo resumes when the Navigator finds a clear route");
    perception = blocked;
    for (_ in 0...3) recovering.update(observation, 0.1);
    check((switch (recovering.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && isBlocked(),
      "GoTo restarts its blocked timeout after navigation resumes");
    recovering.cancel();
    check((switch (recovering.status()) {
      case SkillStatus.Cancelled: true;
      default: false;
    }) && (switch (navigator.status) {
      case NavigatorStatus.Cancelled: true;
      default: false;
    }),
      "GoTo cancels a blocked navigation cleanly");
  }

  static function testDifferentialDrivePlantKinematics():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("plant-kinematics");
    var baseLink = model.addLink(new Link("base", "link/base"));
    var leftLink = model.addLink(new Link("left wheel", "link/left-wheel"));
    var rightLink = model.addLink(new Link("right wheel", "link/right-wheel"));
    var left = new Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel");
    left.axis = [0.0, 1.0, 0.0];
    left.limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0);
    model.addJoint(left);
    var right = new Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel");
    right.axis = [0.0, 1.0, 0.0];
    right.limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0);
    model.addJoint(right);
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.8,
      1.5,
      100.0,
      100.0);
    var imu = model.addSensor(new Sensor("base imu", "imu", 0.0, "sensor/imu"));
    imu.frame = model.addFrame(new Frame("imu mount", baseLink, "frame/imu"));
    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var robot = new SimulatedRobot("plant-kinematics",
      simulation.addRobot(blueprint),
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var startYaw = 0.5;
    simulationHarness.teleportRobot(0, [1.0, 2.0, 0.3], [0.0, 0.0, Math.sin(startYaw * 0.5), Math.cos(startYaw * 0.5)]);
    var plant = new DifferentialDrivePlant(simulationHarness, 0, base);
    check(Math.abs(plant.pose.x - 1.0) < 1e-9 && Math.abs(plant.pose.y - 2.0) < 1e-9
      && Math.abs(plant.pose.yaw - startYaw) < 1e-9 && Math.abs(plant.baseHeight - 0.3) < 1e-9,
      "DifferentialDrivePlant starts from the simulated base pose and authored height");
    var tick = 1;
    function imuFrame(snapshot:RobotSnapshot):Null<SensorFrame> {
      for (index in 0...snapshot.sensors.length) if (snapshot.sensors.get(index).sensorId
        == "sensor/imu") return snapshot.sensors.get(index);
      return null; // Unpublished while the derivative is priming.
    }
    function imuSequence(snapshot:RobotSnapshot):Int64 {
      var frame = imuFrame(snapshot);
      return frame == null ? Int64.ofInt(0) : frame.sequence;
    }
    function imuValue(snapshot:RobotSnapshot, index:Int):Float {
      var frame = imuFrame(snapshot);
      if (frame == null) throw "IMU sample was not published";
      return frame.values.get(index);
    }
    // Straight line: 0.5 m/s is 5 rad/s on each 0.1 m wheel, so ten 0.02 s
    // ticks roll 0.1 m along the heading.
    base.command(new Twist2(0.5, 0.0));
    var firstImu = imuSequence(plant.step(Int64.ofInt(tick++)));
    var snapshot = plant.step(Int64.ofInt(tick++));
    for (_ in 0...8) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - (1.0 + 0.1 * Math.cos(startYaw))) < 1e-9
      && Math.abs(plant.pose.y - (2.0 + 0.1 * Math.sin(startYaw))) < 1e-9 && Math.abs(plant.pose.yaw - startYaw) < 1e-9,
      "DifferentialDrivePlant rolls equal wheel rates straight along the heading for v*dt per tick");
    var physics = simulation.robotPose(0);
    check(Math.abs(physics.position[0] - plant.pose.x) < 1e-6
      && Math.abs(physics.position[1] - plant.pose.y) < 1e-6 && Math.abs(physics.position[2] - 0.3) < 1e-6,
      "DifferentialDrivePlant drives the physics base and preserves its authored height");
    check(Int64.compare(imuSequence(snapshot), Int64.add(firstImu, Int64.ofInt(9))) == 0,
      "IMU keeps publishing every tick while the plant drives the base");
    check(Math.abs(imuValue(snapshot, 2)) < 1e-4 && Math.abs(imuValue(snapshot,
      3)) < 1e-2 && Math.abs(imuValue(snapshot, 4)) < 1e-2 && Math.abs(imuValue(snapshot,
      5) - 9.81) < 1e-6,
      "IMU measures a straight constant-speed run as no rotation and no acceleration");

    // Turn sign: a positive yaw rate spins the right wheel forward and turns
    // counter-clockwise at (vr - vl) / track.
    base.command(new Twist2(0.0, 1.0));
    var turnStart = plant.pose;
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(Pose2.wrapAngle(plant.pose.yaw - turnStart.yaw) - 0.2) < 1e-9
      && Math.abs(plant.pose.x - turnStart.x) < 1e-9 && Math.abs(plant.pose.y - turnStart.y) < 1e-9,
      "DifferentialDrivePlant turns in place counter-clockwise at (vr-vl)/track");
    check(Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3 && Math.abs(imuValue(snapshot, 0)) < 1e-4
      && Math.abs(imuValue(snapshot,
      1)) < 1e-4 && Math.abs(imuValue(snapshot,
      3)) < 1e-2 && Math.abs(imuValue(snapshot,
      4)) < 1e-2,
      "IMU gyro reads the in-place turn rate with no linear acceleration");

    // An arc at 0.5 m/s and 1 rad/s pulls the IMU 0.5 m/s^2 to the left.
    base.command(new Twist2(0.5, 1.0));
    for (_ in 0...5) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3 && Math.abs(imuValue(snapshot, 3)) < 2e-2
      && Math.abs(imuValue(snapshot,
      4) - 0.5) < 2e-2,
      "IMU measures the arc's yaw rate and centripetal acceleration");

    // Combined motion is scaled before submission, preserving curvature at the wheel ceiling.
    base.command(new Twist2(0.8, 1.5));
    var saturatedStart = plant.pose;
    plant.step(Int64.ofInt(tick++));
    var expectedSaturated = saturatedStart.integrateDisplacement((4.25 / 1.175 + 10.0) * 0.1 * 0.02 * 0.5,
      (10.0 - 4.25 / 1.175) * 0.1 * 0.02 / 0.5);
    check(Math.abs(plant.pose.x - expectedSaturated.x) < 1e-9
      && Math.abs(plant.pose.y - expectedSaturated.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedSaturated.yaw) < 1e-9
      && Math.abs(plant.appliedWheelRates().right - 10.0) < 1e-12,
      "DifferentialDrivePlant preserves curvature within the compiled wheel envelope");

    // Wheel targets submitted straight to the robot, bypassing MobileBase,
    // drive the chassis on the tick they are applied.
    base.stop();
    plant.step(Int64.ofInt(tick++));
    var directStart = plant.pose;
    robot.submit(RobotCommand.JointTargets([
      robotkit.core.JointTarget.velocity(0, 3.0),
      robotkit.core.JointTarget.velocity(1, 3.0)
    ],
      null));
    plant.step(Int64.ofInt(tick++));
    var directExpected = directStart.integrateDisplacement(3.0 * 0.1 * 0.02, 0.0);
    check(base.currentCommand().linear == 0.0
      && Math.abs(plant.pose.x - directExpected.x) < 1e-9 && Math.abs(plant.pose.y - directExpected.y) < 1e-9,
      "DifferentialDrivePlant moves with wheel targets submitted directly to the robot");

    // A stop issued directly on the robot halts the chassis on the tick the
    // runtime applies it, even though MobileBase still caches its last command.
    base.command(new Twist2(0.5, 0.0));
    plant.step(Int64.ofInt(tick++));
    robot.stop(StopMode.Emergency);
    var stopped = plant.pose;
    for (_ in 0...4) plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear > 0.0
      && Math.abs(plant.pose.x - stopped.x) < 1e-12 && Math.abs(plant.pose.y - stopped.y) < 1e-12,
      "DifferentialDrivePlant does not move a robot under a direct emergency stop");
    robot.resetSafety();
    for (_ in 0...3) plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - stopped.x) < 1e-12 && Math.abs(plant.pose.y - stopped.y) < 1e-12,
      "DifferentialDrivePlant ignores the stale cached command after a safety reset");
    base.command(new Twist2(0.5, 0.0));
    for (_ in 0...3) plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - stopped.x) > 1e-3, "DifferentialDrivePlant moves again after a new command");
    robot.stop(StopMode.Normal);
    var normalStopped = plant.pose;
    for (_ in 0...4) snapshot = plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear > 0.0 && Math.abs(plant.pose.x - normalStopped.x) < 1e-12
      && Math.abs(plant.pose.y
      - normalStopped.y) < 1e-12 && snapshot.velocities.get(0) == 0.0 && snapshot.velocities.get(1) == 0.0,
      "DifferentialDrivePlant and the wheels stop during a direct normal stop");

    // Driving and teleporting never replace the reset pose chosen at add time.
    simulationHarness.resetRobot(0);
    simulationHarness.step(Int64.ofInt(tick++));
    var reset = simulation.robotPose(0);
    check(Math.abs(reset.position[0]) < 1e-6 && Math.abs(reset.position[1]) < 1e-6
      && Math.abs(reset.position[2]) < 1e-6,
      "resetRobot restores the addRobot default pose after driving and teleporting");
    robot.close();
    simulationHarness.dispose();
  }

  static function testHolonomicDrivePlantKinematics():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("omni-plant-kinematics");
    var baseLink = model.addLink(new Link("base", "link/base"));
    var wheelRadius = 0.05, baseRadius = 0.3;
    var wheelIds:Array<String> = [];
    for (i in 0...3) {
      var wheel = model.addLink(new Link('wheel$i', 'link/wheel$i'));
      var joint = new Joint('wheel$i', JointType.Continuous, baseLink, wheel, 'joint/wheel$i');
      joint.limits = new JointLimits(-1000.0, 1000.0, 10.0, 100.0);
      model.addJoint(joint);
      wheelIds.push(joint.id);
    }
    profile.mobileBase = new RobotMobileConfiguration(RobotDriveConfiguration.Holonomic(wheelIds, wheelRadius,
      baseRadius),
      0.8,
      1.5,
      100.0,
      100.0);
    var imu = model.addSensor(new Sensor("base imu", "imu", 0.0, "sensor/imu"));
    imu.frame = model.addFrame(new Frame("imu mount", baseLink, "frame/imu"));
    var blueprint = RobotRuntimeCompiler.compile(model, profile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var robot = new SimulatedRobot("omni-plant-kinematics",
      simulation.addRobot(blueprint),
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var startYaw = 0.5;
    simulationHarness.teleportRobot(0, [1.0, 2.0, 0.3], [0.0, 0.0, Math.sin(startYaw * 0.5), Math.cos(startYaw * 0.5)]);
    var plant = new HolonomicDrivePlant(simulationHarness, 0, base);
    check(Math.abs(plant.pose.x - 1.0) < 1e-9 && Math.abs(plant.pose.y - 2.0) < 1e-9
      && Math.abs(plant.pose.yaw - startYaw) < 1e-9 && Math.abs(plant.baseHeight - 0.3) < 1e-9,
      "HolonomicDrivePlant starts from the simulated base pose and authored height");
    var tick = 1;
    function imuFrame(snapshot:RobotSnapshot):Null<SensorFrame> {
      for (index in 0...snapshot.sensors.length) if (snapshot.sensors.get(index).sensorId
        == "sensor/imu") return snapshot.sensors.get(index);
      return null;
    }
    function imuSequence(snapshot:RobotSnapshot):Int64 {
      var frame = imuFrame(snapshot);
      return frame == null ? Int64.ofInt(0) : frame.sequence;
    }
    function imuValue(snapshot:RobotSnapshot, index:Int):Float {
      var frame = imuFrame(snapshot);
      if (frame == null) throw "IMU sample was not published";
      return frame.values.get(index);
    }

    // Forward at 0.3 m/s: ten 0.02 s ticks move 0.06 m along the heading.
    base.command(new Twist2(0.3, 0.0));
    var firstImu = imuSequence(plant.step(Int64.ofInt(tick++)));
    var snapshot = plant.step(Int64.ofInt(tick++));
    for (_ in 0...8) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - (1.0 + 0.06 * Math.cos(startYaw))) < 1e-9 && Math.abs(plant.pose.y
      - (2.0 + 0.06 * Math.sin(startYaw))) < 1e-9 && Math.abs(plant.pose.yaw - startYaw) < 1e-9,
      "HolonomicDrivePlant drives a forward twist along the heading for v*dt per tick");
    var physics = simulation.robotPose(0);
    check(Math.abs(physics.position[0] - plant.pose.x) < 1e-6
      && Math.abs(physics.position[1] - plant.pose.y) < 1e-6 && Math.abs(physics.position[2] - 0.3) < 1e-6,
      "HolonomicDrivePlant drives the physics base and preserves its authored height");
    check(Int64.compare(imuSequence(snapshot), Int64.add(firstImu, Int64.ofInt(9))) == 0,
      "IMU keeps publishing every tick while the holonomic plant drives the base");

    // An arc at 0.3 m/s and 1 rad/s turns 0.02 rad per tick.
    base.command(new Twist2(0.3, 1.0));
    var arcStart = plant.pose;
    for (_ in 0...5) snapshot = plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.yaw - arcStart.yaw - 0.1) < 1e-9 && Math.abs(imuValue(snapshot, 2) - 1.0) < 1e-3,
      "HolonomicDrivePlant turns at the commanded yaw rate and the gyro reads it");

    // Wheels driven straight on the robot can strafe, which Twist2 cannot
    // express: 0.3 m/s along body +Y for ten ticks is 0.06 m to the left.
    base.stop();
    var strafeBaseline = plant.step(Int64.ofInt(tick++));
    var strafeStart = plant.pose;
    var strafeOdometry = new HolonomicOdometry([0, 1, 2], wheelRadius, baseRadius, strafeStart);
    strafeOdometry.update(strafeBaseline);
    base.command(new Twist2(0.0, 0.0, 0.3));
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    var expectedStrafe = new Twist2(0.0, 0.0, 0.3).integrate(strafeStart, 0.2);
    check(Math.abs(plant.pose.x - expectedStrafe.x) < 1e-9
      && Math.abs(plant.pose.y - expectedStrafe.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedStrafe.yaw) < 1e-9,
      "HolonomicDrivePlant drives a pure lateral twist along body +Y");
    strafeOdometry.update(snapshot);
    check(Math.abs(strafeOdometry.current().x - plant.pose.x) < 1e-9
      && Math.abs(strafeOdometry.current().y - plant.pose.y)
      < 1e-9 && Math.abs(strafeOdometry.current().yaw - plant.pose.yaw) < 1e-9,
      "Holonomic odometry agrees with the simulated pure lateral drive");
    base.command(new Twist2(0.2, 0.5, 0.15));
    var diagonalStart = plant.pose;
    for (_ in 0...10) snapshot = plant.step(Int64.ofInt(tick++));
    var expectedDiagonal = new Twist2(0.2, 0.5, 0.15).integrate(diagonalStart, 0.2);
    check(Math.abs(plant.pose.x - expectedDiagonal.x) < 1e-9
      && Math.abs(plant.pose.y - expectedDiagonal.y) < 1e-9 && Math.abs(plant.pose.yaw - expectedDiagonal.yaw) < 1e-9,
      "HolonomicDrivePlant integrates diagonal translation with yaw");
    base.stop();
    plant.step(Int64.ofInt(tick++));
    var wheelStart = plant.pose;
    var strafe = [for (i in 0...3) {
      var angle = Math.PI * 0.5 + i * Math.PI * 2.0 / 3.0;
      robotkit.core.JointTarget.velocity(i, Math.cos(angle) * 0.3 / wheelRadius);
    }];
    robot.submit(RobotCommand.JointTargets(strafe, null));
    for (_ in 0...10) plant.step(Int64.ofInt(tick++));
    check(base.currentCommand().linear == 0.0
      && Math.abs(plant.pose.x - (wheelStart.x - 0.06 * Math.sin(wheelStart.yaw)))
      < 1e-9 && Math.abs(plant.pose.y - (wheelStart.y + 0.06 * Math.cos(wheelStart.yaw))) < 1e-9
      && Math.abs(plant.pose.yaw - wheelStart.yaw) < 1e-9,
      "HolonomicDrivePlant strafes with wheel targets submitted directly to the robot");

    // A stop issued directly on the robot halts the chassis at once, even
    // though MobileBase still caches its last command.
    base.command(new Twist2(0.3, 0.0));
    plant.step(Int64.ofInt(tick++));
    robot.stop(StopMode.Emergency);
    var stopped = plant.pose;
    for (_ in 0...4) plant.step(Int64.ofInt(tick++));
    var rates = plant.appliedWheelRates();
    check(base.currentCommand().linear > 0.0 && Math.abs(plant.pose.x - stopped.x) < 1e-12
      && Math.abs(plant.pose.y - stopped.y) < 1e-12 && rates[0] == 0.0 && rates[1] == 0.0 && rates[2] == 0.0,
      "HolonomicDrivePlant does not move a robot under a direct emergency stop");

    // Teleport keeps the authored height.
    plant.teleport(new Pose2(3.0, 4.0, 0.0));
    plant.step(Int64.ofInt(tick++));
    check(Math.abs(plant.pose.x - 3.0) < 1e-9
      && Math.abs(plant.pose.y - 4.0) < 1e-9 && Math.abs(simulation.robotPose(0).position[2] - 0.3) < 1e-6,
      "HolonomicDrivePlant teleports to a planar pose at the authored height");
    robot.close();
    simulationHarness.dispose();
  }
}
