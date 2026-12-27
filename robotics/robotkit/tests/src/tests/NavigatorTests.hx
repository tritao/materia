package tests;

import robotkit.autonomy.mobile.DifferentialDrive;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.autonomy.skill.GoTo;
import robotkit.core.RobotSnapshot;
import robotkit.localization.LocalizationState;
import robotkit.localization.PoseCovariance2;
import robotkit.mobile.MotionLimits;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.MotionGuard;
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.NavigationStatus;
import robotkit.navigation.Navigator;
import robotkit.navigation.NavigatorStatus;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.navigation.Path;
import robotkit.perception.Detection;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.DifferentialDrivePlant;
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
import tests.RobotWorldTestSupport.throws;

/** The navigator replanning around obstacles, and `GoTo` giving up when it stays blocked. */
class NavigatorTests {
  public static function run():Void {
    testNavigator();
    testGoToBlockedTimeout();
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
    var left = new Joint("left wheel", JointType.Continuous, baseLink, leftLink, "joint/left-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = new JointLimits(-100.0, 100.0, 20.0, 100.0)
    };
    model.addJoint(left);
    var right = new Joint("right wheel", JointType.Continuous, baseLink, rightLink, "joint/right-wheel") {
      axis = [0.0, 1.0, 0.0],
      limits = new JointLimits(-100.0, 100.0, 20.0, 100.0)
    };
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
      })) {
        break;
      }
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
    for (y in 0...grid.height) {
      if (y < 7 || y > 17) grid.setCell(wallColumn, y, OccupancyCell.Occupied);
    }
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
      })) {
        break;
      }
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
}
