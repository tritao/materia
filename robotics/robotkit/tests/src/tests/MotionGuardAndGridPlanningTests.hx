package tests;

import robotkit.autonomy.mobile.MobileBase;
import robotkit.core.SensorFrame;
import robotkit.localization.LocalizationState;
import robotkit.localization.PoseCovariance2;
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
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.navigation.Path;
import robotkit.perception.Detection;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.FreeSpaceView;
import robotkit.perception.LidarFreeSpace;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PerceptionSnapshot;
import robotkit.profile.RobotDriveConfiguration;
import robotkit.profile.RobotMobileConfiguration;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import spatialkit.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FixedLocalization;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.throws;

/** The motion guard against perceived obstacles, and planning over grids they update. */
class MotionGuardAndGridPlanningTests {
  public static function run():Void {
    testMotionGuard();
    testGridPlanning();
  }

  static function testMotionGuard():Void {
    var profile = new robotkit.profile.RobotProfile();
    var model = new RobotModel("motion-guard-sim");
    var baseLink = model.addLink(new Link("base", "base"));
    var leftLink = model.addLink(new Link("left wheel", "left-wheel"));
    var rightLink = model.addLink(new Link("right wheel", "right-wheel"));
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
}
