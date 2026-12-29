package tests;

import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.SensorFrame;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.GridCell2;
import materia.robot.navigation.MotionGuard;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.navigation.Path;
import materia.robot.perception.Detection;
import materia.robot.perception.FrameAwarePerception;
import materia.robot.perception.FreeSpaceView;
import materia.robot.perception.LidarFreeSpace;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.perception.Obstacle;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.profile.RobotDriveConfiguration;
import materia.robot.profile.RobotMobileConfiguration;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.spatial.Pose2;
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
    final profile = materia.robot.profile.RobotProfile();
    final model = RobotModel("motion-guard-sim");
    final baseLink = model.addLink(Link("base", "base"));
    final leftLink = model.addLink(Link("left wheel", "left-wheel"));
    final rightLink = model.addLink(Link("right wheel", "right-wheel"));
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
      0.6,
      1.0,
      2.0,
      4.0,
      0.6,
      0.4);
    final lidar = model.addSensor(Sensor("front lidar", "lidar", 0.0, "sensor/front-lidar"));
    lidar.rayCount = 64;
    lidar.maxRange = 5.0;

    final blueprint = RobotRuntimeCompiler.compile(model, profile);
    final simulationHarness = SimulationHarness(0.01);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("motion-guard-sim",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final base = MobileBase.fromBlueprint(robot, blueprint);
    final localization = FixedLocalization(LocalizationState(Int64.ofInt(0), Pose2(), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(0),
        receivedTimestampNs: Int64.ofInt(0),
        sourceClockId: "sim-clock",
        receivedClockId: "host-clock"
      }));
    final lidarPerception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/front-lidar", 0.08, 0.05, 0.4);
    final framedPerception = FrameAwarePerception(lidarPerception, localization);
    final navigation = Navigation(base, localization, 0.2, 0.6, 1.0);
    final guard = MotionGuard(navigation, null, 0.2, 2.0, 0.15, 0.5);
    final path = Path([Pose2(), Pose2(5.0, 0.0, 0.0)], "map");
    navigation.follow(path);

    function observe(tick:Int):PerceptionSnapshot {
      simulationHarness.step(Int64.ofInt(tick));
      robot.snapshot();
      return framedPerception.observe(robot.streams().latestFrames());
    }
    final clear = observe(1);
    equal(clear.obstacles().length, 0, "simulated LiDAR reports a clear path initially");
    guard.update(clear, 1.0);
    check(switch guard.state {
      case Clear:
        true;
      case _:
        false;
    }
      && base.currentCommand().linear > 0.5, "MotionGuard leaves navigation speed unchanged when the path is clear");

    final objectId = simulationHarness.spawnBox([1.0, 0.0, 0.0], [0.1, 0.1, 0.1]);
    final detected = observe(2);
    check(detected.obstacles().length > 0, "simulated LiDAR perception detects an obstacle in the navigation corridor");
    guard.update(detected, 0.1);
    final approachSpeed = base.currentCommand().linear;
    check(switch guard.state {
      case Approaching(_, _, _):
        true;
      case _:
        false;
    }
      && approachSpeed > 0.0 && approachSpeed < 0.6,
      "MotionGuard reduces navigation speed inside the stopping envelope");

    simulationHarness.teleportObject(objectId, [0.55, 0.0, 0.0]);
    final blocked = observe(3);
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
    final resumed = observe(4);
    equal(resumed.obstacles().length, 0, "simulated LiDAR clears the removed obstacle");
    guard.update(resumed, 0.1);
    check(switch guard.state {
      case Clear:
        true;
      case _:
        false;
    }
      && base.currentCommand().linear > 0.0, "MotionGuard lets navigation resume after the obstacle is removed");
    final unframedObstacle = Obstacle(Detection("unframed-obstacle", "obstacle", 1.0, Pose2(1.0, 0.0), "camera-frame", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(10),
      receivedTimestampNs: Int64.ofInt(10),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
      0.1);
    guard.update(PerceptionSnapshot([], [unframedObstacle]), 0.1);
    check(switch guard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }, "MotionGuard blocks when obstacle frame transforms are unavailable");
    guard.detach();

    // Stopped short of an obstacle ahead and to the side, the base may turn away from it: it is held
    // only by an obstacle within reach of its turning circle, not by the corridor it is not driving down.
    final corner = Obstacle(Detection("corner", "obstacle", 1.0, Pose2(0.5, 0.35), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(10),
      receivedTimestampNs: Int64.ofInt(10),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
      0.1);
    final driving = Navigation(base, localization, 0.2, 0.6, 1.0);
    final corridorGuard = MotionGuard(driving, null, 0.2, 2.0, 0.1, 0.5);
    driving.follow(Path([Pose2(), Pose2(5.0, 0.0, 0.0)], "map"));
    corridorGuard.update(PerceptionSnapshot([], [corner]), 0.1);
    check(switch corridorGuard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9,
      "MotionGuard stops a base driving at an obstacle inside its margin");
    driving.cancel();
    driving.follow(Path([Pose2(0.0, 0.0, Math.PI * 0.75), Pose2(-3.0, 3.0, Math.PI * 0.75)], "map"));
    corridorGuard.update(PerceptionSnapshot([], [corner]), 0.1);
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
    driving.follow(Path([Pose2(0.0, 0.0, -0.46), Pose2(3.0, -1.5, -0.46)], "map"));
    corridorGuard.update(PerceptionSnapshot([], [corner]), 0.1);
    check(switch corridorGuard.state {
      case Blocked(_):
        true;
      case _:
        false;
    }
      && Math.abs(base.currentCommand().linear) < 1e-9 && base.currentCommand().angular < -0.05,
      'MotionGuard lets a base held short of an obstacle pivot away along its route (${corridorGuard.state}, ${base.currentCommand().linear}, ${base.currentCommand().angular})');
    final touching = Obstacle(Detection("touching", "obstacle", 1.0, Pose2(0.4, 0.3), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(10),
      receivedTimestampNs: Int64.ofInt(10),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
      0.1);
    corridorGuard.update(PerceptionSnapshot([], [touching]), 0.1);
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
        half:Float = 0.0):Obstacle return Obstacle(Detection("remembered", "obstacle", 1.0, Pose2(x, y, yaw), "map", {
          sourceSequence: Int64.ofInt(1),
          sourceTimestampNs: Int64.ofInt(1),
          receivedTimestampNs: Int64.ofInt(1),
          sourceClockId: "sim-clock",
          receivedClockId: "host-clock"
        }),
      0.1,
      half);
    final memoryMap = Costmap2(OccupancyGrid2(0.5, Pose2(-5.0, -5.0), 20, 20, "map", OccupancyCell.Free),
      0.3,
      false,
      0.0,
      0.0,
      3.0);
    final remembering = Navigation(base, localization, 0.2, 0.6, 1.0);
    final rememberingGuard = MotionGuard(remembering, null, 0.2, 2.0, 0.1, 0.5, memoryMap);
    remembering.follow(Path([Pose2(), Pose2(5.0, 0.0, 0.0)], "map"));
    function held():Bool return switch rememberingGuard.state {
      case Clear:
        false;
      case _:
        true;
    };
    memoryMap.senseObstacles([at(0.75, 0.0)], null, 0.1);
    rememberingGuard.update(PerceptionSnapshot([], [at(0.75, 0.0)]), 0.1);
    check(held(), "MotionGuard slows for an obstacle in the costmap");
    memoryMap.senseObstacles([], null, 1.0);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard still holds for an obstacle the sensor has lost sight of");
    final blank = SensorFrame("scan", "lidar", "base", Int64.ofInt(1), Int64.ofInt(1), [for (_ in 0...72) 6.0], {
      receivedTimestampNs: Int64.ofInt(1),
      linkId: "base",
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    });
    memoryMap.senseObstacles([], LidarFreeSpace(6.0).viewing(blank, Pose2(-3.0, 0.0, 0.0)), 0.1);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(!held() && memoryMap.dynamicLayer().length == 0,
      "MotionGuard lets go once a scan sees through the obstacle's place");
    memoryMap.senseObstacles([at(0.75, 0.0)], null, 0.1);
    memoryMap.senseObstacles([], null, 2.9);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard holds until the memory runs out");
    memoryMap.senseObstacles([], null, 0.2);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(!held(), "MotionGuard releases when the memory runs out");
    // A long wall beside the route is a segment, not a disk as wide as the wall is long.
    memoryMap.senseObstacles([at(1.5, 0.6, 0.0, 1.5)], null, 0.1);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(!held(), "MotionGuard lets a base pass a long wall beside its corridor");
    memoryMap.senseObstacles([at(0.9, 0.0, Math.PI / 2, 0.6)], null, 0.1);
    rememberingGuard.update(PerceptionSnapshot(), 0.1);
    check(held(), "MotionGuard holds for a wall across its corridor");
    rememberingGuard.detach();
    robot.close();
    simulationHarness.dispose();
  }

  static function testGridPlanning():Void {
    final rotated = OccupancyGrid2(0.5,
      Pose2(10.0, 20.0, Math.PI * 0.5), 4, 3, "rotated-map", OccupancyCell.Free);
    final worldCenter = rotated.cellCenter(2, 1);
    final roundTrip = rotated.worldToCell(worldCenter);
    check(roundTrip != null && roundTrip.x == 2 && roundTrip.y == 1,
      "occupancy grid maps cell centers through rotated origins");
    check(rotated.worldToCell(rotated.origin.compose(Pose2(-0.01, 0.0))) == null,
      "occupancy grid rejects poses outside its lower-left boundary");

    final grid = OccupancyGrid2(1.0, Pose2(), 7, 7, "map", OccupancyCell.Free);
    for (y in 0...5) grid.setCell(3, y, OccupancyCell.Occupied);
    final costmap = Costmap2(grid, 0.2, true, 0.5, 2.0);
    check(!costmap.isTraversable(2, 2), "costmap inflates static obstacles by the robot footprint");
    check(costmap.isTraversable(3, 6), "costmap preserves clearance beyond the inflated obstacle boundary");
    final planner = AStarPlanner(costmap);
    final start = grid.cellCenter(0, 3);
    final goalCenter = grid.cellCenter(6, 3);
    final goal = Pose2(goalCenter.x, goalCenter.y, 0.4);
    final path = planner.plan(start, goal);
    equal(path.frameId, "map", "grid planner frames its path in the map frame");
    equal(path.goal().yaw, goal.yaw, "grid planner preserves the requested final heading");
    var visitsGap = false;
    final pathSignature:Array<String> = [];
    for (point in path.poses()) {
      final mapped = grid.worldToCell(point);
      check(mapped != null, "A* path waypoints remain inside the occupancy grid");
      final cell:GridCell2 = mapped ?? throw Exception("Missing cell");
      check(costmap.isTraversable(cell.x, cell.y), "A* path waypoints remain in traversable costmap cells");
      if (cell.y >= 5) visitsGap = true;
      pathSignature.push('${cell.x},${cell.y}');
    }
    check(visitsGap, "A* routes around a wall through its only open gap");
    final repeatedPath = planner.plan(start, goal);
    final repeatedSignature:Array<String> = [];
    for (point in repeatedPath.poses()) {
      final cell:GridCell2 = grid.worldToCell(point) ?? throw Exception("Missing cell");
      repeatedSignature.push('${cell.x},${cell.y}');
    }
    equal(repeatedSignature.join(";"),
      pathSignature.join(";"), "A* uses deterministic tie-breaking for repeated plans");

    final unknownGrid = OccupancyGrid2(1.0, Pose2(), 5, 1, "map", OccupancyCell.Free);
    unknownGrid.setCell(2, 0, OccupancyCell.Unknown);
    final unknownCostmap = Costmap2(unknownGrid, 0.0, true, 0.0, 0.0);
    final unknownPlanner = AStarPlanner(unknownCostmap);
    throws(() -> unknownPlanner.plan(unknownGrid.cellCenter(0, 0), unknownGrid.cellCenter(4, 0)),
      "A* treats unknown cells as blocked by default");

    final dynamicGrid = OccupancyGrid2(1.0, Pose2(), 5, 5, "map", OccupancyCell.Free);
    final dynamicCostmap = Costmap2(dynamicGrid, 0.0, false, 1.0, 2.0);
    final dynamicObstacle = Obstacle(Detection("dynamic-obstacle", "obstacle", 1.0, Pose2(2.5, 2.5), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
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
    final drawn = dynamicCostmap.revision;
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
    function sightingAt(x:Float,
        y:Float):Obstacle return Obstacle(Detection("sighting", "obstacle", 1.0, Pose2(x, y), "map", {
          sourceSequence: Int64.ofInt(1),
          sourceTimestampNs: Int64.ofInt(1),
          receivedTimestampNs: Int64.ofInt(1),
          sourceClockId: "sim-clock",
          receivedClockId: "host-clock"
        }),
      0.3);
    function scanOf(ranges:Array<Float>):FreeSpaceView return LidarFreeSpace(6.0).viewing(SensorFrame("lidar", "lidar",
      "base", Int64.ofInt(1), Int64.ofInt(1), ranges, {
        receivedTimestampNs: Int64.ofInt(1),
        linkId: "base",
        sourceClockId: "sim-clock",
        receivedClockId: "host-clock"
      }),
      Pose2(0.0, 5.0, 0.0));
    final memoryGrid = OccupancyGrid2(0.5, Pose2(), 20, 20, "map", OccupancyCell.Free);
    final memory = Costmap2(memoryGrid, 0.0, false, 0.0, 0.0, 5.0);
    memory.senseObstacles([sightingAt(5.0, 5.0)], null, 0.1);
    check(!memory.isTraversable(10, 10), "a sensed obstacle blocks the costmap");
    memory.senseObstacles([], null, 1.0);
    check(!memory.isTraversable(10, 10) && memory.dynamicLayer().length == 1,
      "an obstacle out of view keeps blocking while the memory lasts");
    final remembered = memory.revision;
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
    final nothing = [for (_ in 0...72) 6.0];
    final seesBox = nothing.copy();
    seesBox[0] = 4.8;
    final occluded = nothing.copy();
    occluded[0] = 3.0;
    memory.senseObstacles([], scanOf(seesBox), 0.1);
    check(!memory.isTraversable(10, 10), "a scan that still returns from the obstacle's place keeps it");
    memory.senseObstacles([], scanOf(occluded), 0.1);
    check(!memory.isTraversable(10, 10), "a scan that is blocked short of the obstacle's place says nothing of it");
    memory.senseObstacles([], scanOf(nothing), 0.1);
    check(memory.isTraversable(10, 10) && memory.dynamicLayer().length == 0,
      "a scan that sees through the obstacle's place clears it");
    final forgetful = Costmap2(OccupancyGrid2(0.5, Pose2(), 20, 20, "map", OccupancyCell.Free),
      0.0,
      false,
      0.0,
      0.0);
    forgetful.senseObstacles([sightingAt(5.0, 5.0)], null, 0.1);
    forgetful.senseObstacles([], null, 0.1);
    check(forgetful.isTraversable(10, 10), "without a memory only the latest observation counts");

    // A 0.1 m obstacle and a 0.3 m robot: a cell is lethal within 0.4 m of the
    // obstacle and blocked within 0.4 m plus half a 0.2 m cell diagonal.
    final marginGrid = OccupancyGrid2(0.2, Pose2(), 25, 25, "map", OccupancyCell.Free);
    final marginCostmap = Costmap2(marginGrid, 0.3, false, 0.3, 2.0);
    marginCostmap.setDynamicObstacles([Obstacle(Detection("margin-obstacle", "obstacle", 1.0, Pose2(2.0, 2.0), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
      0.1)]);
    check(!marginCostmap.isTraversable(12,
      10) && !marginCostmap.isLethal(12, 10) && marginCostmap.isLethal(10, 10) && marginCostmap.isLethal(
      -1,
      0),
      "costmap separates lethal cells from its blocked discretization margin");
    final marginPlanner = AStarPlanner(marginCostmap);
    final marginGoal = Pose2(4.3, 3.9);
    final escapePath = marginPlanner.plan(Pose2(2.47, 2.0), marginGoal);
    var reachedFree = false;
    var escapeIsClean = true;
    final escapePoses = escapePath.poses();
    for (index in 1...escapePoses.length) {
      final cell:GridCell2 = marginGrid.worldToCell(escapePoses[index]) ?? throw Exception("Missing cell");
      if (marginCostmap.isLethal(cell.x, cell.y)) escapeIsClean = false;
      if (marginCostmap.isTraversable(cell.x, cell.y)) reachedFree = true;
      else if (reachedFree) escapeIsClean = false;
    }
    check(reachedFree && escapeIsClean, "A* escapes a start in the blocked margin without lethal cells or re-entry");
    throws(() -> marginPlanner.plan(Pose2(2.1, 2.0), marginGoal),
      "A* finds no route out of a start surrounded by lethal cells");
    throws(() -> marginPlanner.plan(marginGoal,
      Pose2(2.47, 2.0)), "A* still rejects a goal in a blocked cell");
  }
}
