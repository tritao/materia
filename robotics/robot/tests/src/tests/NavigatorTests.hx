package tests;

import materia.robot.autonomy.mobile.DifferentialDrive;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.mobile.MotionLimits;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.MotionGuard;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.NavigationStatus;
import materia.robot.navigation.Navigator;
import materia.robot.navigation.NavigatorStatus;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.navigation.Path;
import materia.robot.perception.Detection;
import materia.robot.perception.FrameAwarePerception;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.perception.Obstacle;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.DifferentialDrivePlant;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationTruthLocalization;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.spatial.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.FixedLocalization;
import tests.RobotWorldTestSupport.QualityOverrideLocalization;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.requireLocalizationState;
import tests.RobotWorldTestSupport.throws;

/** The navigator replanning around obstacles, and `GoTo` giving up when it stays blocked. */
class NavigatorTests {
  public static function run():Void {
    testNavigator();
    testGoToBlockedTimeout();
  }

  static function testNavigator():Void {
    final recoveryRobot = FakeRobot("navigator-recovery");
    recoveryRobot.positions = [0.0, 0.0];
    final recoveryBase = MobileBase(recoveryRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 1.0));
    final recoveryLocalization = FixedLocalization(LocalizationState(Int64.ofInt(0), Pose2(0.5, 0.5), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(0),
        receivedTimestampNs: Int64.ofInt(0),
        sourceClockId: "recovery-clock",
        receivedClockId: "host-clock"
      }));
    final recoveryNavigation = Navigation(recoveryBase, recoveryLocalization);
    final recoveryGrid = OccupancyGrid2(1.0, Pose2(), 7, 1, "map", OccupancyCell.Free);
    final recoveryCostmap = Costmap2(recoveryGrid, 0.0, false, 0.0, 0.0);
    final recoveryNavigator = Navigator(recoveryNavigation, AStarPlanner(recoveryCostmap), recoveryCostmap, 0.1);
    final recoveryGoal = NavigationGoal(recoveryGrid.cellCenter(6, 0), "map");
    recoveryNavigator.navigateTo(recoveryGoal);
    final blockingObstacle = Obstacle(Detection("recovery-blocker", "obstacle", 1.0, recoveryGrid.cellCenter(3, 0),
      "map", {
        sourceSequence: Int64.ofInt(1),
        sourceTimestampNs: Int64.ofInt(1),
        receivedTimestampNs: Int64.ofInt(1),
        sourceClockId: "recovery-clock",
        receivedClockId: "host-clock"
      }),
      0.1);
    final blockedStatus = recoveryNavigator.update(PerceptionSnapshot([], [blockingObstacle]), 0.1);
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
    final recoveredStatus = recoveryNavigator.update(PerceptionSnapshot(), 0.1);
    check((switch (recoveredStatus) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }) && recoveryNavigator.replanCount >= 2,
      "Navigator retries and resumes when a blocked route becomes clear");
    recoveryNavigator.cancel();

    // A robot that has cut into an obstacle's blocked margin, touching
    // nothing, keeps navigating out of it instead of deadlocking on its own
    // cell; the route ahead of the escape stays checked as usual.
    final marginRobot = FakeRobot("navigator-margin");
    marginRobot.positions = [0.0, 0.0];
    final marginBase = MobileBase(marginRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 1.0));
    final marginLocalization = FixedLocalization(LocalizationState(Int64.ofInt(0), Pose2(2.47, 1.0), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(0),
        receivedTimestampNs: Int64.ofInt(0),
        sourceClockId: "margin-clock",
        receivedClockId: "host-clock"
      }));
    final marginNavigation = Navigation(marginBase, marginLocalization);
    final marginGrid = OccupancyGrid2(0.2, Pose2(), 30, 10, "map", OccupancyCell.Free);
    final marginCostmap = Costmap2(marginGrid, 0.3, false, 0.0, 0.0);
    final marginObstacle = Obstacle(Detection("margin-obstacle", "obstacle", 1.0, Pose2(2.0, 1.0), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "margin-clock",
      receivedClockId: "host-clock"
    }),
      0.1);
    marginCostmap.setDynamicObstacles([marginObstacle]);
    final marginNavigator = Navigator(marginNavigation, AStarPlanner(marginCostmap), marginCostmap, 0.1);
    var marginStatus = marginNavigator.navigateTo(NavigationGoal(Pose2(5.0, 1.0), "map"));
    for (_ in 0...5) marginStatus = marginNavigator.update(PerceptionSnapshot([], [marginObstacle]), 0.1);
    check((switch (marginStatus) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }) && marginNavigator.replanCount == 0,
      'Navigator escapes a blocked margin without deadlocking or replanning ($marginStatus)');
    final wall = Obstacle(Detection("margin-wall", "obstacle", 1.0, Pose2(4.0, 1.0), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "margin-clock",
      receivedClockId: "host-clock"
    }),
      0.9);
    marginStatus = marginNavigator.update(PerceptionSnapshot([], [marginObstacle, wall]), 0.1);
    check(switch marginStatus {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    }
      && marginNavigator.replanCount == 1, "Navigator still replans when the route ahead of an escape becomes blocked");
    marginNavigator.cancel();

    final profile = materia.robot.profile.RobotProfile();
    final model = RobotModel("navigator-sim");
    final baseLink = model.addLink(Link("base", "link/base"));
    final leftLink = model.addLink(Link("left wheel", "link/left-wheel"));
    final rightLink = model.addLink(Link("right wheel", "link/right-wheel"));
    final left = Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = JointLimits(-100.0, 100.0, 20.0, 100.0)
    };
    model.addJoint(left);
    final right = Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = JointLimits(-100.0, 100.0, 20.0, 100.0)
    };
    model.addJoint(right);
    profile.mobileBase = RobotMobileConfiguration(RobotDriveConfiguration.Differential("joint/left-wheel",
      "joint/right-wheel", 0.1, 0.5),
      0.8,
      1.5,
      1.5,
      2.0,
      0.6,
      0.4);
    final lidarFrame = model.addFrame(Frame("lidar mount", baseLink, "frame/lidar"));
    lidarFrame.position = [0.3, 0.0, 0.2];
    final lidar = model.addSensor(Sensor("front lidar", "lidar", 0.0, "sensor/front-lidar"));
    lidar.frame = lidarFrame;
    lidar.rayCount = 64;
    lidar.maxRange = 4.0;

    final blueprint = RobotRuntimeCompiler.compile(model, profile);
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("navigator-sim",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final base = MobileBase.fromBlueprint(robot, blueprint);
    final localization = SimulationTruthLocalization(simulation, 0, "map", baseLink.id);
    final scenarioLocalization = QualityOverrideLocalization(localization);
    final lidarPerception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/front-lidar", 0.12, 0.05, 0.25,
      0.4);
    final framedPerception = FrameAwarePerception(lidarPerception, localization);
    final navigation = Navigation(base, scenarioLocalization, 0.25, 0.55, 1.2);
    final grid = OccupancyGrid2(0.2, Pose2(-2.0, -2.5), 50, 25, "map", OccupancyCell.Free);
    final footprint = base.footprint;
    if (footprint == null) throw "Simulation scenario requires a robot footprint";
    final costmap = Costmap2(grid, footprint.radius, true, 0.3, 1.5);
    final planner = AStarPlanner(costmap);
    final guard = MotionGuard(navigation, footprint, 0.2, 1.5, 0.1, 0.4);
    final navigator = Navigator(navigation, planner, costmap, 0.2, guard);

    // The articulated physics backend does not model wheel traction, so an ideal
    // differential-drive plant couples commanded wheel rates to the chassis.
    final plant = DifferentialDrivePlant(simulationHarness, 0, base);
    var lastPerception = PerceptionSnapshot();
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
    final initialPerception = observe(1);
    equal(initialPerception.obstacles().length, 0, "simulated navigation starts with a clear LiDAR observation");
    final initialState = requireLocalizationState(localization);
    final offPathGoalPose = Pose2(initialState.pose.x + 1.0, initialState.pose.y, initialState.pose.yaw);
    final offPathGoal = NavigationGoal(offPathGoalPose, "map", 0.12, 0.15);
    final goalRunner = SkillRunner();
    final goalSkill = GoTo(navigator, offPathGoal, perceive);
    check((switch (goalRunner.start(goalSkill)) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (navigator.status) {
      case NavigatorStatus.Navigating: true;
      default: false;
    }),
      "GoTo plans and starts a goal through SkillRunner");

    plant.teleport(Pose2(plant.pose.x, plant.pose.y + 0.6, plant.pose.yaw));
    var tick = 2;
    var goalStatus = goalRunner.update(robotObservation(tick++), 0.02);
    var status = navigator.status;
    final initialOffPathError = Math.abs(navigation.crossTrackError);
    while (tick < 1000 && (switch (goalStatus) {
      case SkillStatus.Running: true;
      default: false;
    })) {
      goalStatus = goalRunner.update(robotObservation(tick++), 0.02);
      status = navigator.status;
    }
    final offPathFinal = requireLocalizationState(localization);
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

    final goalPose = Pose2(initialState.pose.x + 4.0, initialState.pose.y, initialState.pose.yaw);
    final goal = NavigationGoal(goalPose, "map", 0.12, 0.15);
    final obstacleGoalSkill = GoTo(navigator, goal, perceive);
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
    final movingState = requireLocalizationState(localization);
    check(movingState.pose.x > offPathFinal.pose.x + 0.05,
      "Navigator advances the simulated robot before an obstacle appears");
    final obstaclePose = movingState.pose.compose(Pose2(1.3, 0.0));
    simulationHarness.spawnBox([obstaclePose.x, obstaclePose.y, 0.2], [0.12, 0.12, 0.3]);

    var detectedObstacle = false;
    var pathDetoured = false;
    for (_ in 0...1200) {
      obstacleGoalStatus = goalRunner.update(robotObservation(tick++), 0.02);
      if (lastPerception.obstacles().length > 0) detectedObstacle = true;
      status = navigator.status;
      final currentPath:Null<Path> = navigator.activePath;
      if (navigator.replanCount > 0 && currentPath != null) {
        for (point in currentPath.poses()) {
          if (Math.abs(point.y - goalPose.y) > 0.45) pathDetoured = true;
        }
      }
      if ((switch (obstacleGoalStatus) {
        case SkillStatus.Succeeded: true;
        default: false;
      })) {
        break;
      }
    }
    check(detectedObstacle, "simulated LiDAR perception detects an obstacle during navigation");
    check(navigator.replanCount > 0 && pathDetoured, "Navigator replans onto a route around the detected obstacle");
    final finalState = requireLocalizationState(localization);
    final routeSummary:Array<String> = [];
    final finalPath:Null<Path> = navigator.activePath;
    if (finalPath != null) {
      final routePoints = finalPath.poses();
      for (index in 0...Math.min(12, routePoints.length).toInt()) {
        final point = routePoints[index];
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
    final finalDx = finalState.pose.x - goalPose.x;
    final finalDy = finalState.pose.y - goalPose.y;
    check(Math.sqrt(finalDx * finalDx + finalDy * finalDy) <= 0.16,
      "replanned simulated route ends inside the goal position tolerance");

    final resumeGoal = NavigationGoal(Pose2(finalState.pose.x + 0.8, finalState.pose.y, finalState.pose.yaw),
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
      })) {
        break;
      }
      status = navigator.update(observe(tick++), 0.02);
    }
    check((switch (status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    }) && navigator.replanCount > 0,
      "simulated Navigator replans and reaches its goal after localization recovers");

    navigator.cancel();
    final reverseStart = requireLocalizationState(localization);
    final reverseGoalPose = Pose2(reverseStart.pose.x - 0.65, reverseStart.pose.y, reverseStart.pose.yaw);
    final reverseGoal = NavigationGoal(reverseGoalPose, "map", 0.12, 0.2);
    navigation.follow(Path([reverseStart.pose, reverseGoalPose], "map"), reverseGoal);
    var reverseStatus = navigation.update(0.02);
    final commandedReverse = base.currentCommand().linear < 0.0;
    for (_ in 0...500) {
      if ((switch (reverseStatus) {
        case NavigationStatus.Succeeded: true;
        default: false;
      })) {
        break;
      }
      observe(tick++);
      reverseStatus = navigation.update(0.02);
    }
    final reverseFinal = requireLocalizationState(localization);
    check(commandedReverse
      && (switch (reverseStatus) {
        case NavigationStatus.Succeeded: true;
        default: false;
      }) && Math.abs(reverseFinal.pose.x - reverseGoalPose.x) <= 0.16,
        "simulated path follower executes and completes a reverse section");

    final wallColumn = 36;
    for (y in 0...grid.height) {
      if (y < 7 || y > 17) grid.setCell(wallColumn, y, OccupancyCell.Occupied);
    }
    costmap.refresh();
    final narrowGoalPose = Pose2(7.0, 0.0, 0.0);
    status = navigator.navigateTo(NavigationGoal(narrowGoalPose, "map", 0.14, 0.2));
    check(switch status {
      case NavigatorStatus.Navigating:
        true;
      case _:
        false;
    }, "Navigator plans through a footprint-inflated narrow passage");
    var usedNarrowGap = false;
    final narrowPath = navigator.activePath;
    if (narrowPath != null) {
      for (point in narrowPath.poses()) {
        final cell = grid.worldToCell(point);
        if (cell != null && cell.x == wallColumn && cell.y >= 7 && cell.y <= 17) usedNarrowGap = true;
      }
    }
    for (_ in 0...1200) {
      if ((switch (status) {
        case NavigatorStatus.Succeeded: true;
        default: false;
      })) {
        break;
      }
      status = navigator.update(observe(tick++), 0.02);
    }
    final narrowFinal = requireLocalizationState(localization);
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
    final robot = FakeRobot("goto-blocked");
    robot.positions = [0.0, 0.0];
    final base = MobileBase(robot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 1.0));
    final localization = FixedLocalization(LocalizationState(Int64.ofInt(0), Pose2(0.5, 0.5), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(0),
        receivedTimestampNs: Int64.ofInt(0),
        sourceClockId: "blocked-clock",
        receivedClockId: "host-clock"
      }));
    final navigation = Navigation(base, localization);
    final grid = OccupancyGrid2(1.0, Pose2(), 7, 1, "map", OccupancyCell.Free);
    final costmap = Costmap2(grid, 0.0, false, 0.0, 0.0);
    final navigator = Navigator(navigation, AStarPlanner(costmap), costmap, 0.1);
    final goal = NavigationGoal(grid.cellCenter(6, 0), "map");
    final blocker = Obstacle(Detection("goto-blocker", "obstacle", 1.0, grid.cellCenter(3, 0), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "blocked-clock",
      receivedClockId: "host-clock"
    }),
      0.1);
    final blocked = PerceptionSnapshot([], [blocker]);
    final clear = PerceptionSnapshot();
    var perception = blocked;
    final observation = robot.snapshot();
    function isBlocked():Bool return switch navigator.status {
      case NavigatorStatus.Blocked(_):
        true;
      case _:
        false;
    };

    final sustained = GoTo(navigator, goal, _ -> perception, 0.35);
    throws(() -> GoTo(navigator, goal, _ -> perception, -1.0),
      "GoTo rejects a negative blocked timeout");
    sustained.start();
    for (_ in 0...3) sustained.update(observation, 0.1);
    check((switch (sustained.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && isBlocked() && navigator.replanCount >= 2,
      "GoTo keeps running while the Navigator retries within its blocked timeout");
    sustained.update(observation, 0.1);
    final sustainedMessage = switch sustained.status() {
      case Failed(message):
        message;
      case _:
        "";
    };
    check(sustainedMessage.startsWith("GoTo remained blocked beyond its timeout")
      && sustainedMessage.codePointCount() > "GoTo remained blocked beyond its timeout: ".codePointCount()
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
    final recovering = GoTo(navigator, goal, _ -> perception, 0.35);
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
}
