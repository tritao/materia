package processkit.session;

import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import processkit.session.MissionPlayer.FloorObstacle;
import processkit.session.MissionPlayer.MissionOverlay;
import robotkit.core.RobotSnapshot;
import robotkit.localization.Localization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.navigation.AStarPlanner;
import robotkit.navigation.Costmap2;
import robotkit.navigation.MotionGuard;
import robotkit.navigation.MotionGuardState;
import robotkit.navigation.Navigation;
import robotkit.navigation.Navigator;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.LidarFreeSpace;
import robotkit.perception.LidarMapFilter;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.PerceptionSnapshot;
import robotkit.simulation.Simulation;
import robotkit.spatial.SpatialOps;
import spatialkit.Pose2;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/**
 * How a mission robot drives and what it knows of the floor: the costmap drawn from its surroundings, the navigator and
 * safety guard that follow it, the obstacles its lidar adds, and the wheel odometry run beside the truth. All of it is
 * null when the mission does not drive.
 */
internal class MissionNavigation {
  /** The navigation map, when the mission drives. */
  public final costmap:Null<Costmap2>;
  /** The software guard that slows and stops the base for what the lidar sees, when the robot has a lidar. */
  public final guard:Null<MotionGuard>;
  /** What the lidar found beyond the map in its latest scan, in the map frame. */
  public var sensed(default, null):PerceptionSnapshot = new PerceptionSnapshot();
  public final navigator:Null<Navigator>;
  /** The lidar's perception, in the map frame, and the sensor it reads. */
  final scanning:Null<FrameAwarePerception>;
  final scanner:Null<String>;
  /** Sequence of the scan `sensed` was made from, to read each scan once. */
  var scanned:Null<Int64> = null;
  /** The robot's wheel odometry, run beside the truth for comparison; seeded from the truth when the mission starts. */
  public final wheels:Null<WheelOdometryLocalization>;
  var wheelsSeeded:Bool = false;
  final idle = new PerceptionSnapshot();
  final robot:AssemblyRobot;
  final localization:Localization;

  /** `obstacles` are the boxes the robot collides with, and `sensors` the project's, of which it reads one lidar. */
  public function new(steps:Array<SceneArtifactMissionStep>,
      robot:AssemblyRobot,
      simulation:Simulation,
      robotIndex:Int,
      obstacles:Array<FloorObstacle>,
      sensors:Array<SceneArtifactRobotSensor>,
      localization:Localization) {
    this.robot = robot;
    this.localization = localization;
    var drives = [for (step in steps) if (step.kind == "goTo") step];
    var base = robot.mobile;
    if (drives.length == 0) {
      costmap = null;
      navigator = null;
      guard = null;
      scanning = null;
      scanner = null;
      wheels = null;
    } else {
      if (base == null) throw "A mission that drives needs the project's wheeled assembly";
      var footprint = base.footprint;
      if (footprint == null) throw "A mission that drives needs the robot's footprint";
      var poses = [for (step in drives) MissionPlayer.floorPose(step)];
      var initial = simulation.linkPose(robotIndex, 0);
      poses.push(SpatialOps.toPose2(Transform3.from(new Vec3(initial.position[0], initial.position[1],
        initial.position[2]),
        new Quat(initial.rotation[0], initial.rotation[1], initial.rotation[2], initial.rotation[3]).normalized())));
      var margin = robotkit.navigation.FloorMap.navigationMargin(footprint.radius, 0.3, MissionPlayer.RESOLUTION);
      var map = new Costmap2(MissionPlayer.floorPlan(obstacles, poses, margin), footprint.radius, true, 0.3, 1.5,
        MissionPlayer.MEMORY_SECONDS);
      costmap = map;
      var lidars = [for (sensor in sensors) if (sensor.kind == "lidar") sensor];
      if (lidars.length > 1) throw 'A mission reads one lidar, the robot has ${lidars.length}';
      // SceneArtifact lidar sensors scan the full circle. That coverage permits a guarded
      // reverse correction at a path end; without it the mission remains forward-only.
      var navigation = new Navigation(base, localization, 0.35, 0.5, 1.2, lidars.length == 1);
      if (lidars.length == 0) {
        scanner = null;
        scanning = null;
        guard = null;
      } else {
        var sensor = robot.blueprint.sensorById(lidars[0].id);
        if (sensor == null) throw 'The robot has no sensor "${lidars[0].id}"';
        scanner = sensor.id;
        scanning = new FrameAwarePerception(LidarObstaclePerception.fromSensor(sensor, MissionPlayer.SCAN_RADIUS),
          localization,
          null,
          LidarMapFilter.fromSensor(map.grid, sensor, MissionPlayer.MAP_TOLERANCE),
          LidarFreeSpace.fromSensor(sensor));
        guard = new MotionGuard(navigation,
          footprint,
          MissionPlayer.GUARD_REACTION,
          base.motionLimits.maxLinearAcceleration,
          MissionPlayer.GUARD_MARGIN,
          MissionPlayer.GUARD_SLOWDOWN,
          map);
      }
      navigator = new Navigator(navigation, new AStarPlanner(map), map, 0.5, guard);
      wheels = new WheelOdometryLocalization(base, MissionPlayer.FRAME, robot.rootLink);
    }
  }

  /** Forgets what the lidar saw and where the odometry stood; the map stays. */
  public function reset():Void {
    wheelsSeeded = false;
    scanned = null;
    sensed = new PerceptionSnapshot();
  }

  /** Where synchronized wheel odometry puts the robot's root at `snapshot`, or null when it has no estimate for it. */
  public function rootEstimate(snapshot:RobotSnapshot):Null<Transform3> {
    var estimate = wheels == null ? null : wheels.state();
    if (estimate == null || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
      || estimate.sourceClockId != snapshot.sourceClockId) return null;
    return SpatialOps.fromPose2(estimate.pose);
  }

  /**
   * What the lidar sees beyond the map, in the map frame, read once per scan: a scan's obstacles stay where
   * they were seen until the next one, however far the robot moves meanwhile.
   */
  public function observe(snapshot:RobotSnapshot):PerceptionSnapshot {
    var reading = scanning;
    var name = scanner;
    if (reading == null || name == null) return idle;
    var sequence:Null<Int64> = null;
    for (frame in snapshot.streamSequences) if (frame.streamId == name) sequence = frame.sequence;
    if (sequence == null) return idle;
    var latest:Int64 = sequence;
    var before = scanned;
    if (before != null && Int64.compare(before, latest) == 0) return sensed;
    scanned = latest;
    sensed = reading.observeRobotSnapshot(snapshot,
      robot.model,
      robot.blueprint,
      robot.rootLink,
      robot.robot.streams().latestFrames());
    return sensed;
  }

  /** Runs wheel odometry beside the truth, starting from where the truth stands. */
  public function trackWheels(snapshot:RobotSnapshot):Void {
    var odometry = wheels;
    var truth = localization.state();
    if (odometry == null || truth == null) return;
    if (!wheelsSeeded) {
      odometry.reset(truth.pose);
      wheelsSeeded = true;
    }
    odometry.update(snapshot);
  }

  /** The route, map, sensed obstacles, odometry and guard as a view draws them; null when the mission does not drive. */
  public function overlay():Null<MissionOverlay> {
    var map = costmap;
    var driver = navigator;
    var base = robot.mobile;
    var footprint = base == null ? null : base.footprint;
    if (map == null || driver == null || base == null || footprint == null) return null;
    var path = driver.activePath;
    var estimate = wheels == null ? null : wheels.state();
    var outline:Array<Pose2> = [];
    if (estimate != null) {
      outline = [for (corner in footprint.vertices()) estimate.pose.compose(new Pose2(corner.x, corner.y))];
    }
    return {
      route: path == null ? [] : path.poses(),
      costmap: map,
      obstacles: map.dynamicLayer(),
      odometry: estimate == null ? null : estimate.pose,
      outline: outline,
      guard: guard == null ? MotionGuardState.Clear : guard.state
    };
  }
}
