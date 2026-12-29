package materia.process.session;

import materia.process.session.MissionPlayer.FloorObstacle;
import materia.process.session.MissionPlayer.MissionOverlay;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.robot.core.RobotSnapshot;
import materia.robot.localization.Localization;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.MotionGuard;
import materia.robot.navigation.MotionGuardState;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.Navigator;
import materia.robot.perception.FrameAwarePerception;
import materia.robot.perception.LidarFreeSpace;
import materia.robot.perception.LidarMapFilter;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.simulation.Simulation;
import materia.robot.spatial.SpatialOps;
import materia.spatial.Pose2;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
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
  public private(set) var sensed:PerceptionSnapshot = PerceptionSnapshot();
  public final navigator:Null<Navigator>;
  /** The lidar's perception, in the map frame, and the sensor it reads. */
  final scanning:Null<FrameAwarePerception>;
  final scanner:Null<String>;
  /** Sequence of the scan `sensed` was made from, to read each scan once. */
  var scanned:Null<Int64> = null;
  /** The robot's wheel odometry, run beside the truth for comparison; seeded from the truth when the mission starts. */
  public final wheels:Null<WheelOdometryLocalization>;
  var wheelsSeeded:Bool = false;
  final idle = PerceptionSnapshot();

  /** `obstacles` are the boxes the robot collides with, and `sensors` the project's, of which it reads one lidar. */
  public function new(steps:Array<SceneArtifactMissionStep>,
      final robot:AssemblyRobot,
      simulation:Simulation,
      robotIndex:Int,
      obstacles:Array<FloorObstacle>,
      sensors:Array<SceneArtifactRobotSensor>,
      final localization:Localization) {
    final drives = [for (step in steps) if (step.kind == "goTo") step];
    final base = robot.mobile;
    if (drives.length == 0) {
      costmap = null;
      navigator = null;
      guard = null;
      scanning = null;
      scanner = null;
      wheels = null;
    } else {
      if (base == null) throw "A mission that drives needs the project's wheeled assembly";
      final footprint = base.footprint;
      if (footprint == null) throw "A mission that drives needs the robot's footprint";
      final poses = [for (step in drives) MissionPlayer.floorPose(step)];
      final initial = simulation.linkPose(robotIndex, 0);
      poses.push(SpatialOps.toPose2(Transform3.from(Vec3(initial.position[0], initial.position[1],
        initial.position[2]),
        Quat(initial.rotation[0], initial.rotation[1], initial.rotation[2], initial.rotation[3]).normalized())));
      final margin = materia.robot.navigation.FloorMap.navigationMargin(footprint.radius, 0.3,
        MissionPlayer.RESOLUTION);
      final map = Costmap2(MissionPlayer.floorPlan(obstacles, poses, margin), footprint.radius, true, 0.3, 1.5,
        MissionPlayer.MEMORY_SECONDS);
      costmap = map;
      final lidars = [for (sensor in sensors) if (sensor.kind == "lidar") sensor];
      if (lidars.length > 1) throw 'A mission reads one lidar, the robot has ${lidars.length}';
      // SceneArtifact lidar sensors scan the full circle. That coverage permits a guarded
      // reverse correction at a path end; without it the mission remains forward-only.
      final navigation = Navigation(base, localization, 0.35, 0.5, 1.2, lidars.length == 1);
      if (lidars.length == 0) {
        scanner = null;
        scanning = null;
        guard = null;
      } else {
        final sensor = robot.blueprint.sensorById(lidars[0].id);
        if (sensor == null) throw 'The robot has no sensor "${lidars[0].id}"';
        scanner = sensor.id;
        scanning = FrameAwarePerception(LidarObstaclePerception.fromSensor(sensor, MissionPlayer.SCAN_RADIUS),
          localization,
          null,
          LidarMapFilter.fromSensor(map.grid, sensor, MissionPlayer.MAP_TOLERANCE),
          LidarFreeSpace.fromSensor(sensor));
        guard = MotionGuard(navigation,
          footprint,
          MissionPlayer.GUARD_REACTION,
          base.motionLimits.maxLinearAcceleration,
          MissionPlayer.GUARD_MARGIN,
          MissionPlayer.GUARD_SLOWDOWN,
          map);
      }
      navigator = Navigator(navigation, AStarPlanner(map), map, 0.5, guard);
      wheels = WheelOdometryLocalization(base, MissionPlayer.FRAME, robot.rootLink);
    }
  }

  /** Forgets what the lidar saw and where the odometry stood; the map stays. */
  public function reset():Void {
    wheelsSeeded = false;
    scanned = null;
    sensed = PerceptionSnapshot();
  }

  /** Where synchronized wheel odometry puts the robot's root at `snapshot`, or null when it has no estimate for it. */
  public function rootEstimate(snapshot:RobotSnapshot):Null<Transform3> {
    final estimate = wheels?.state();
    if (estimate == null || estimate.sourceTimestampNs != snapshot.sourceTimestampNs
      || estimate.sourceClockId != snapshot.sourceClockId) {
      return null;
    }
    return SpatialOps.fromPose2(estimate.pose);
  }

  /**
   * What the lidar sees beyond the map, in the map frame, read once per scan: a scan's obstacles stay where
   * they were seen until the next one, however far the robot moves meanwhile.
   */
  public function observe(snapshot:RobotSnapshot):PerceptionSnapshot {
    final reading = scanning;
    final name = scanner;
    if (reading == null || name == null) return idle;
    var sequence:Null<Int64> = null;
    for (frame in snapshot.streamSequences) {
      if (frame.streamId == name) sequence = frame.sequence;
    }
    if (sequence == null) return idle;
    final latest:Int64 = sequence;
    final before = scanned;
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
    final odometry = wheels;
    final truth = localization.state();
    if (odometry == null || truth == null) return;
    if (!wheelsSeeded) {
      odometry.reset(truth.pose);
      wheelsSeeded = true;
    }
    odometry.update(snapshot);
  }

  /** The route, map, sensed obstacles, odometry and guard as a view draws them; null when the mission does not drive. */
  public function overlay():Null<MissionOverlay> {
    final map = costmap;
    final driver = navigator;
    final base = robot.mobile;
    final footprint = base?.footprint;
    if (map == null || driver == null || base == null || footprint == null) return null;
    final path = driver.activePath;
    final estimate = wheels?.state();
    var outline:Array<Pose2> = [];
    if (estimate != null) {
      outline = [for (corner in footprint.vertices()) estimate.pose.compose(Pose2(corner.x, corner.y))];
    }
    return {
      route: path?.poses() ?? [],
      costmap: map,
      obstacles: map.dynamicLayer(),
      odometry: estimate?.pose,
      outline: outline,
      guard: guard?.state ?? MotionGuardState.Clear
    };
  }
}
