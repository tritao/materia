package tests;

import materia.robot.autonomy.mobile.AckermannDrive;
import materia.robot.autonomy.mobile.DifferentialDrive;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.mobile.MotionLimits;
import materia.robot.mobile.Twist2;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Path;
import materia.robot.navigation.PathSpeedLimit;
import materia.robot.navigation.Trajectory;
import materia.robot.navigation.TrajectorySample;
import materia.spatial.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.throws;

/** Grids, costmaps, planned paths, trajectories and navigation toward a goal. */
class NavigationTests {
  public static function run():Void {
    testNavigation();
  }

  static function testNavigation():Void {
    final points = [Pose2(0.0, 0.0, 0.0), Pose2(1.0, 0.0, 0.0)];
    final path = Path(points, "odom");
    points[1] = Pose2(9.0, 9.0, 1.0);
    check(Math.abs(path.length - 1.0) < 1e-9 && Math.abs(path.poseAt(0.5).x - 0.5) < 1e-9,
      "Path owns waypoints and interpolates by arc length");
    equal(path.count(), 2, "Path exposes a stable waypoint count");
    throws(() -> Path([Pose2(), Pose2()], ""), "Path requires an explicit frame ID");

    final trajectory = Trajectory([
      TrajectorySample(0.0, Pose2(), Twist2()),
      TrajectorySample(2.0, Pose2(2.0, 0.0, 1.0), Twist2(1.0, 0.5))
    ],
      "odom");
    final midway = trajectory.sampleAt(1.0);
    check(Math.abs(trajectory.durationSeconds - 2.0) < 1e-9 && Math.abs(midway.pose.x - 1.0) < 1e-9
      && Math.abs(midway.pose.yaw - 0.5) < 1e-9 && Math.abs(midway.twist.angular - 0.25) < 1e-9,
      "Trajectory interpolates pose and velocity samples");
    throws(() -> Trajectory([
      TrajectorySample(0.0, Pose2(), Twist2.zero()),
      TrajectorySample(0.0, Pose2(), Twist2.zero())
    ]),
      "Trajectory requires strictly increasing sample times");

    final profileRobot = FakeRobot("trajectory-profile");
    profileRobot.positions = [0.0, 0.0];
    final profileBase = MobileBase(profileRobot,
      DifferentialDrive(0, 1, 0.1, 0.5),
      MotionLimits(1.0, 1.0, 0.8, 0.5));
    final profilePath = Path([Pose2(), Pose2(2.0, 0.0, 0.0)], "odom");
    final profiled = Trajectory.fromPath(profilePath, profileBase, 1.0, 0.5, 0.1);
    final profiledSamples = profiled.samples();
    var respectsLimits = profiledSamples.length > 10 && profiledSamples[0].twist.linear == 0.0
      && profiledSamples[profiledSamples.length - 1].twist.linear == 0.0 && Math.abs(profiled.goal().x - 2.0) < 1e-9;
    for (index in 0...profiledSamples.length - 1) {
      final from = profiledSamples[index];
      final to = profiledSamples[index + 1];
      final interval = to.timeFromStartSeconds - from.timeFromStartSeconds;
      final acceleration = Math.abs(to.twist.linear - from.twist.linear) / interval;
      respectsLimits = respectsLimits && Math.abs(to.twist.linear) <= 1.0 + 1e-9 && acceleration <= 0.801;
    }
    check(respectsLimits,
      "Trajectory parameterization preserves the path and profiles speed under acceleration limits");
    final arcPoses:Array<Pose2> = [];
    for (index in 0...9) {
      final angle = index * 0.125;
      arcPoses.push(Pose2(2.0 * Math.sin(angle), 2.0 * (1.0 - Math.cos(angle)), angle));
    }
    final arcTrajectory = Trajectory.fromPath(Path(arcPoses, "odom"), profileBase, 1.0, 0.125, 0.1);
    var maxArcSpeed = 0.0;
    for (sample in arcTrajectory.samples()) maxArcSpeed = Math.max(maxArcSpeed, Math.abs(sample.twist.linear));
    check(maxArcSpeed <= 0.51 && maxArcSpeed > 0.0,
      "Trajectory speed obeys lateral acceleration through a curved path");
    final trajectoryLocalization = WheelOdometryLocalization(profileBase);
    trajectoryLocalization.reset(Pose2());
    final trajectoryNavigation = Navigation(profileBase, trajectoryLocalization, 0.2, 1.0, 1.0);
    trajectoryNavigation.followTrajectory(profiled);
    final trajectoryStatus = trajectoryNavigation.updateObservation(RobotSnapshot("trajectory-profile", Int64.ofInt(1),
      Int64.ofInt(1), {
        positions: [0.0, 0.0],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(2),
        sensors: [],
        sourceClockId: "trajectory-clock",
        receivedClockId: "host"
      }),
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

    final reverseTrajectory = Trajectory.fromPath(Path([Pose2(), Pose2(-1.0, 0.0, 0.0)], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    check(reverseTrajectory.sampleAt(reverseTrajectory.durationSeconds * 0.5).twist.linear < 0.0,
      "Trajectory parameterization preserves reverse body velocity");
    final reversingTrajectory = Trajectory.fromPath(Path([
      Pose2(),
      Pose2(-0.4, 0.0, 0.0),
      Pose2(0.2, 0.0, 0.0)
    ], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    var reversedBeforeCusp = false;
    var stoppedAtCusp = false;
    var forwardAfterCusp = false;
    final reversingSamples = reversingTrajectory.samples();
    for (sample in reversingSamples) {
      if (sample.pose.x < -0.05 && sample.pose.x > -0.4 && sample.twist.linear < 0.0) reversedBeforeCusp = true;
      if (Math.abs(sample.pose.x + 0.4) < 1e-9 && Math.abs(sample.twist.linear) < 1e-9) stoppedAtCusp = true;
      if (sample.pose.x > -0.35 && sample.twist.linear > 0.0) forwardAfterCusp = true;
    }
    check(reversedBeforeCusp && stoppedAtCusp && forwardAfterCusp,
      "Trajectory stops at a gear-change cusp and resumes with the new travel direction");
    final shortTrajectory = Trajectory.fromPath(Path([Pose2(), Pose2(0.04, 0.0, 0.0)], "odom"),
      profileBase,
      0.5,
      0.5,
      0.1);
    check(shortTrajectory.count() >= 3 && shortTrajectory.durationSeconds > 0.0,
      "Trajectory profiles short paths with an interior acceleration sample");
    final ackermannProfileBase = MobileBase(FakeRobot("ackermann-profile"),
      AckermannDrive(0, 1, 1.0, 0.1, 0.2),
      MotionLimits(1.0, 1.0));
    throws(() -> Trajectory.fromPath(Path([Pose2(), Pose2(1.0, 0.0, 1.0)], "odom"),
      ackermannProfileBase,
      0.5,
      0.5,
      0.1),
      "Trajectory rejects curvature beyond the authored Ackermann steering range");
    throws(() -> Trajectory.fromPath(Path([Pose2(), Pose2(0.0, 0.0, 1.0), Pose2(1.0, 0.0, 1.0)],
      "odom"),
      profileBase),
      "Trajectory rejects zero-distance pose changes that require an in-place rotation");

    final cornerPath = Path([Pose2(0.0, 0.0, 0.0), Pose2(1.0, 0.0, 0.0), Pose2(1.0, 1.0, Math.PI * 0.5)],
      "map");
    final firstProjection = cornerPath.project(Pose2(0.6, 0.2, 0.0), 0.0);
    check(Math.abs(firstProjection.distanceAlongPath - 0.6) < 1e-9
      && Math.abs(firstProjection.crossTrackError - 0.2) < 1e-9
      && Math.abs(firstProjection.distanceToPath - 0.2) < 1e-9,
      "Path projection returns arc length and signed cross-track error");
    final forwardProjection = cornerPath.project(Pose2(0.2, 0.3, 0.0), 1.2);
    check(forwardProjection.distanceAlongPath >= 1.2 && Math.abs(forwardProjection.crossTrackError - 0.8) < 1e-9,
      "Path projection stays monotonic and signs cross-track relative to the active segment");
    final loopPath = Path([
      Pose2(0.0, 0.0),
      Pose2(1.0, 0.0),
      Pose2(1.0, 1.0),
      Pose2(0.0, 1.0),
      Pose2(0.0, 0.05)
    ],
      "map");
    final nearLoopStart = Pose2(0.0, 0.04, 0.0);
    final globalLoopProjection = loopPath.project(nearLoopStart, 0.0);
    check(globalLoopProjection.distanceAlongPath > 3.9,
      "unbounded path projection exposes a close future branch at a loop");
    final boundedLoopProjection = loopPath.project(nearLoopStart, 0.0, 0.2);
    check(boundedLoopProjection.distanceAlongPath <= 0.2 && boundedLoopProjection.segmentIndex == 0,
      "bounded path projection stays on the nearby current branch");
    throws(() -> loopPath.project(nearLoopStart, 0.5, 0.4),
      "bounded path projection rejects an upper bound before its minimum");

    final loopRobot = FakeRobot("nav-loop");
    loopRobot.positions = [0.0, 0.0];
    final loopBase = MobileBase(loopRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final loopLocalization = WheelOdometryLocalization(loopBase);
    loopLocalization.reset(nearLoopStart);
    final loopNavigation = Navigation(loopBase, loopLocalization);
    final loopGoal = NavigationGoal(loopPath.goal(), "map", 0.001, 0.1);
    loopNavigation.follow(loopPath, loopGoal);
    loopNavigation.updateObservation(RobotSnapshot("nav-loop", Int64.ofInt(1), Int64.ofInt(1), {
      positions: [0.0, 0.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(2),
      sensors: [],
      sourceClockId: "loop-clock",
      receivedClockId: "host"
    }),
      0.1);
    check(loopNavigation.progressDistance <= 0.05,
      "Navigation does not jump to a later loop branch from a small localization offset");
    final resumedNavigation = Navigation(loopBase, loopLocalization);
    resumedNavigation.follow(loopPath, loopGoal, null, 2.0);
    equal(resumedNavigation.progressDistance,
      2.0,
      "Navigation accepts an explicit path distance when resuming mid-route");
    throws(() -> resumedNavigation.follow(loopPath, loopGoal, null, loopPath.length + 0.1),
      "Navigation rejects a resume distance outside its path");

    final robot = FakeRobot("nav-base");
    robot.positions = [0.0, 0.0];
    final base = MobileBase(robot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final localization = WheelOdometryLocalization(base);
    final navigation = Navigation(base, localization, 0.25, 0.4, 0.8);
    final goal = NavigationGoal(path.goal(), "odom", 0.15, 0.1);
    navigation.follow(path, goal);
    function navSnapshot(sequence:Int, time:Int, left:Float,
        right:Float):RobotSnapshot return RobotSnapshot("nav-base", Int64.ofInt(sequence), Int64.ofInt(time), {
          positions: [left, right],
          velocities: [],
          efforts: []
        }, 1, 0, {
          receivedTimestampNs: Int64.ofInt(time + 5),
          sensors: [],
          sourceClockId: "nav-boot",
          receivedClockId: "host"
        });
    final firstStatus = navigation.updateObservation(navSnapshot(1, 10, 0.0, 0.0), 0.1);
    check(switch firstStatus {
      case Following:
        true;
      case _:
        false;
    }, "Navigation starts and updates a path-following request");
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 2 && targets[0].mode == materia.robot.core.JointTargetMode.Velocity && targets[1].mode
          == materia.robot.core.JointTargetMode.Velocity && Math.abs(targets[0].target - targets[1].target) < 1e-9;
      case _:
        false;
    }, "path follower commands both differential wheels through MobileBase");
    final finalStatus = navigation.updateObservation(navSnapshot(2, 20, 9.0, 9.0), 0.1);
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

    localization.reset(Pose2(0.0, 0.1, 0.0));
    navigation.follow(path);
    final offPathStatus = navigation.updateObservation(navSnapshot(3, 30, 0.0, 0.0), 0.1);
    check(switch offPathStatus {
      case Following:
        true;
      case _:
        false;
    }
      && Math.abs(navigation.crossTrackError - 0.1) < 1e-9,
      "Navigation exposes left-positive cross-track error from localization");

    localization.reset(Pose2(0.0, 0.0, 0.0));
    final reversePath = Path([Pose2(0.0, 0.0, 0.0), Pose2(-1.0, 0.0, 0.0)], "odom");
    navigation.follow(reversePath);
    final reverseStatus = navigation.updateObservation(navSnapshot(4, 40, 0.0, 0.0), 0.1);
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

    final overshootRobot = FakeRobot("nav-overshoot");
    overshootRobot.positions = [0.0, 0.0];
    final overshootBase = MobileBase(overshootRobot,
      DifferentialDrive(0, 1, 0.1, 0.5),
      MotionLimits(1.0, 2.0));
    final overshootLocalization = WheelOdometryLocalization(overshootBase);
    overshootLocalization.update(RobotSnapshot("nav-overshoot", Int64.ofInt(1), Int64.ofInt(10), {
      positions: [0.0, 0.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(11),
      sensors: [],
      sourceClockId: "overshoot-clock",
      receivedClockId: "host"
    }));
    final overshootNavigation = Navigation(overshootBase, overshootLocalization, 0.2, 0.5, 1.0);
    final straightGoal = NavigationGoal(Pose2(1.0, 0.0, 0.0), "odom", 0.01, 0.1);
    overshootNavigation.follow(Path([Pose2(), straightGoal.pose], "odom"), straightGoal);
    overshootNavigation.updateObservation(RobotSnapshot("nav-overshoot", Int64.ofInt(2), Int64.ofInt(20), {
      positions: [0.0, 0.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(21),
      sensors: [],
      sourceClockId: "overshoot-clock",
      receivedClockId: "host"
    }),
      0.1);
    final overshootStatus = overshootNavigation.updateObservation(RobotSnapshot("nav-overshoot", Int64.ofInt(3),
      Int64.ofInt(30), {
        positions: [12.0, 12.0],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(31),
        sensors: [],
        sourceClockId: "overshoot-clock",
        receivedClockId: "host"
      }),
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
    function wheelSample(name:String, tick:Int, wheel:Float):RobotSnapshot return RobotSnapshot(name, Int64.ofInt(tick),
      Int64.ofInt(tick * 10), {
        positions: [wheel, wheel],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(tick * 10 + 1),
        sensors: [],
        sourceClockId: name + "-clock",
        receivedClockId: "host"
      });
    final turnRobot = FakeRobot("nav-turn");
    turnRobot.positions = [0.0, 0.0];
    final turnBase = MobileBase(turnRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final turnLocalization = WheelOdometryLocalization(turnBase);
    turnLocalization.update(wheelSample("nav-turn", 1, 0.0));
    final turnNavigation = Navigation(turnBase, turnLocalization, 0.2, 0.5, 1.0, false);
    final behind = NavigationGoal(Pose2(-1.0, 0.0, Math.PI), "odom", 0.05, 0.05);
    turnNavigation.follow(Path([Pose2(), Pose2(-0.5, 0.0, Math.PI), behind.pose], "odom"), behind);
    turnNavigation.updateObservation(wheelSample("nav-turn", 2, 0.0), 0.1);
    check(spinning(turnRobot), "Navigation turns in place toward a route that starts behind the robot");
    final latchRobot = FakeRobot("nav-latch");
    latchRobot.positions = [0.0, 0.0];
    final latchBase = MobileBase(latchRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final latchLocalization = WheelOdometryLocalization(latchBase);
    latchLocalization.update(wheelSample("nav-latch", 1, 0.0));
    final latchNavigation = Navigation(latchBase, latchLocalization, 0.2, 0.5, 1.0, false);
    final sideways = NavigationGoal(Pose2(1.0, 0.0, Math.PI / 2), "odom", 0.05, 0.05);
    latchNavigation.follow(Path([Pose2(), sideways.pose], "odom"), sideways);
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
    final latchStatus = latchNavigation.updateObservation(wheelSample("nav-latch", 5, 10.7), 0.1);
    check(switch latchStatus {
      case Following:
        true;
      case _:
        false;
    }
      && spinning(latchRobot), "Navigation keeps turning in place after rolling back out of the position tolerance");

    final noReverseNavigation = Navigation(overshootBase, overshootLocalization, 0.2, 0.5, 1.0, false);
    noReverseNavigation.follow(Path([Pose2(), straightGoal.pose], "odom"), straightGoal);
    check(switch noReverseNavigation.update(0.1) {
      case Failed(message):
        message.contains("reverse motion is disabled");
      case _:
        false;
    }, "Navigation reports an unrecoverable path-end overshoot when reverse is disabled");

    for (yaw in [0.0, 1.8]) {
      overshootLocalization.reset(Pose2(1.2, 0.08, yaw));
      overshootLocalization.update(wheelSample("nav-overshoot", 6, 12.0));
      noReverseNavigation.follow(Path([Pose2(), straightGoal.pose], "odom"), straightGoal);
      check(switch noReverseNavigation.update(0.1) {
        case Following:
          spinning(overshootRobot);
        case _:
          false;
      }, "Forward-only navigation turns back toward an endpoint outside the final path corridor");
    }

    function commandedSpeedAt(x:Float, id:String):Float {
      final speedRobot = FakeRobot(id);
      speedRobot.positions = [0.0, 0.0];
      final speedBase = MobileBase(speedRobot,
        DifferentialDrive(0, 1, 0.1, 0.5),
        MotionLimits(1.0, 2.0, 2.0, 10.0));
      final speedLocalization = WheelOdometryLocalization(speedBase);
      speedLocalization.reset(Pose2(x, 0.0, 0.0));
      final speedNavigation = Navigation(speedBase, speedLocalization, 0.2, 0.5, 1.0);
      speedNavigation.follow(path, NavigationGoal(path.goal(), "odom", 0.005, 0.1));
      speedNavigation.updateObservation(RobotSnapshot(id, Int64.ofInt(1), Int64.ofInt(1), {
        positions: [0.0, 0.0],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(2),
        sensors: [],
        sourceClockId: "speed-clock",
        receivedClockId: "host"
      }),
        1.0);
      return switch speedRobot.lastCommand {
        case JointTargets(targets, _):
          (targets[0].target + targets[1].target) * 0.05;
        case _:
          0.0;
      };
    }
    final farSpeed = commandedSpeedAt(0.0, "nav-speed-far");
    final nearSpeed = commandedSpeedAt(0.98, "nav-speed-near");
    check(farSpeed > nearSpeed && nearSpeed > 0.0,
      "Navigation profiles speed down using braking distance near the goal");

    final zoneRobot = FakeRobot("nav-speed-zone");
    zoneRobot.positions = [0.0, 0.0];
    final zoneBase = MobileBase(zoneRobot,
      DifferentialDrive(0, 1, 0.1, 0.5),
      MotionLimits(1.0, 2.0, 1.0, 10.0));
    zoneBase.command(Twist2(0.6, 0.0));
    final zoneLocalization = WheelOdometryLocalization(zoneBase);
    zoneLocalization.reset(Pose2());
    final zoneNavigation = Navigation(zoneBase, zoneLocalization, 0.2, 0.8, 1.0);
    final zonePath = Path([Pose2(), Pose2(2.0, 0.0, 0.0)], "odom");
    zoneNavigation.follow(zonePath, null, [PathSpeedLimit(0.01, 2.0, 0.05)]);
    zoneNavigation.updateObservation(RobotSnapshot("nav-speed-zone", Int64.ofInt(1), Int64.ofInt(1), {
      positions: [0.0, 0.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(2),
      sensors: [],
      sourceClockId: "speed-zone-clock",
      receivedClockId: "host"
    }),
      1.0);
    final zoneSpeed = switch zoneRobot.lastCommand {
      case JointTargets(targets, _):
        (targets[0].target + targets[1].target) * 0.05;
      case _:
        0.0;
    };
    check(zoneSpeed > 0.14 && zoneSpeed <= 0.151, "Navigation brakes before an upcoming lane speed limit");
    throws(() -> zoneNavigation.follow(zonePath, null, [PathSpeedLimit(1.0, 2.1, 0.2)]),
      "Navigation rejects speed-limit intervals beyond the path");

    navigation.follow(path);
    navigation.cancel();
    check(switch navigation.status {
      case Cancelled:
        true;
      case _:
        false;
    }, "Navigation supports cancellation");
    navigation.follow(Path([Pose2(), Pose2(1.0, 0.0, 0.0)], "map"));
    final mismatch = navigation.update(0.1);
    check(switch mismatch {
      case Failed(_):
        true;
      case _:
        false;
    }, "Navigation fails explicitly when path and localization frames differ");
  }
}
