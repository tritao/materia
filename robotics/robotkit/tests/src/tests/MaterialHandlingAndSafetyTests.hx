package tests;

import robotkit.autonomy.mobile.DifferentialDrive;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.autonomy.safety.LoadSafetyPolicy;
import robotkit.autonomy.skill.Charge;
import robotkit.autonomy.skill.Dock;
import robotkit.autonomy.skill.FollowPath;
import robotkit.autonomy.skill.GoTo;
import robotkit.autonomy.skill.PickPallet;
import robotkit.autonomy.skill.PlacePallet;
import robotkit.core.RobotCapabilities;
import robotkit.core.RobotDescription;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.localization.FrameTree2;
import robotkit.localization.LocalizationState;
import robotkit.localization.PoseCovariance2;
import robotkit.localization.RobotFrameTree2;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.material.ForkAxisConfig;
import robotkit.material.ForkConfig;
import robotkit.material.Forks;
import robotkit.material.LoadLimits;
import robotkit.material.LoadState;
import robotkit.material.Payload;
import robotkit.mobile.Footprint;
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
import robotkit.navigation.Navigation;
import robotkit.navigation.NavigationGoal;
import robotkit.navigation.Navigator;
import robotkit.navigation.NavigatorStatus;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.navigation.Path;
import robotkit.perception.Detection;
import robotkit.perception.DockingTarget;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.GroundTruthPerception;
import robotkit.perception.LidarMapFilter;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Pallet;
import robotkit.perception.PerceptionSnapshot;
import robotkit.power.BatteryState;
import robotkit.recording.McapRecordingReader;
import robotkit.recording.McapRobotRecording;
import robotkit.recording.RecordingRobot;
import robotkit.recording.ReplayRobot;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.safety.LoadSafetyConfiguration;
import robotkit.safety.SafetyPhase;
import robotkit.safety.SafetyRestriction;
import robotkit.safety.SafetyState;
import robotkit.safety.StoppingEnvelope;
import robotkit.simulation.DifferentialDrivePlant;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationTruthLocalization;
import robotkit.skill.Skill;
import robotkit.skill.SkillRunner;
import robotkit.skill.SkillStatus;
import spatialkit.Pose2;
import std.Int64;
import tests.RobotWorldTestSupport.FakePower;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.FixedLocalization;
import tests.RobotWorldTestSupport.advanceReplaySample;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.commandSummary;
import tests.RobotWorldTestSupport.configuredForkliftModel;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

class MaterialHandlingAndSafetyTests {
  public static function run():Int {
    return runSuite(() -> {
      testForkMechanisms();
      testPerceptionSafetyPower();
      testLoadSafetyPolicy();
      testSimulatedMaterialHandlingScenario();
      testForkliftSkillsOnSimulationAndReplay();
    });
  }

  static function testForkMechanisms():Void {
    var robot = new FakeRobot("fork-test") {
      jointNames = ["mast-lift", "fork-tilt", "fork-spread"],
      positions = [0.5, 0.1, 0.3],
      velocities = [0.0, -0.02, 0.0],
      efforts = [2.0, 0.5, 0.25]
    };
    var config = new ForkConfig(new ForkAxisConfig("mast-lift", 0.0, 2.0),
      new LoadLimits(1000.0, 600.0, 1.8),
      new ForkAxisConfig("fork-tilt", -0.5, 0.7),
      new ForkAxisConfig("fork-spread", 0.0, 0.8));
    var forks = new Forks(robot, config);
    var state = forks.state();
    var stateTilt = state.tilt;
    var stateSpread = state.spread;
    check(Math.abs(state.lift.position - 0.5) < 1e-9 && stateTilt != null && Math.abs(stateTilt.velocity + 0.02) < 1e-9
      && stateSpread != null && Math.abs(stateSpread.effort - 0.25) < 1e-9,
      "ForkState maps named axes to robot snapshot position, velocity, and effort");
    equal(state.sourceClockId, "unspecified", "ForkState retains source clock identity");

    var payload = new Payload(500.0, 1.0, 0.8, 0.7, 0.6, 0.0, 0.35);
    forks.setLoadState(LoadState.carried(payload));
    forks.command(1.5, 0.2, 0.4);
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 3 && targets[0].joint == 0
          && targets[1].joint == 1 && targets[2].joint == 2 && targets[0].target == 1.5 && targets[1].target == 0.2
          && targets[2].target == 0.4 && targets[0].mode == robotkit.core.JointTargetMode.Position && targets[1].mode
          == robotkit.core.JointTargetMode.Position && targets[2].mode == robotkit.core.JointTargetMode.Position;
      case _:
        false;
    }, "Forks sends lift, tilt, and spread targets as one atomic batch");

    forks.setLoadState(LoadState.carried(new Payload(1200.0, 1.0, 0.8, 0.7, 0.4)));
    throws(() -> forks.raise(1.0), "Forks rejects payloads above the configured mass envelope");
    forks.setLoadState(LoadState.carried(payload));
    throws(() -> forks.raise(2.0), "Forks enforces the configured maximum lift height");
    throws(() -> forks.spreadTo(1.0), "Forks enforces configured axis position limits");
    throws(() -> new Forks(robot,
      new ForkConfig(new ForkAxisConfig("missing-lift", 0.0, 1.0), new LoadLimits(100.0, 100.0, 1.0))),
      "Forks requires configured joint names to exist in the robot description");
    throws(() -> new LoadState(null, true, true), "secured load state requires a payload value");
    check(!LoadState.unknown().observed && LoadState.empty().observed,
      "load state distinguishes unknown from confirmed empty");
  }

  static function testPerceptionSafetyPower():Void {
    var lidar = new SensorFrame("front-lidar",
      "lidar",
      "base",
      Int64.ofInt(8),
      Int64.ofInt(100),
      [1.0, 10.0, 0.5, 0.0],
      Int64.ofInt(120),
      "base-link",
      null,
      null,
      "robot-boot",
      "host-clock");
    var imu = new SensorFrame("imu",
      "imu",
      "base",
      Int64.ofInt(2),
      Int64.ofInt(100),
      [0.0, 0.0, 0.0],
      Int64.ofInt(120),
      "base-link",
      null,
      null,
      "robot-boot",
      "host-clock");
    var perception = new LidarObstaclePerception(10.0, 0.2, 0.05, 0.85);
    var observed = perception.observe([lidar, imu]);
    var obstacles = observed.obstacles();
    equal(obstacles.length, 2, "LiDAR perception emits hits and ignores max-range and zero rays");
    check(Math.abs(obstacles[0].detection.pose.x - 1.0) < 1e-9
      && Math.abs(obstacles[1].detection.pose.x + 0.5) < 1e-9 && obstacles[1].detection.frameId == "base",
      "LiDAR obstacle values retain planar coordinates and source frame");
    equal(obstacles[0].detection.sourceClockId, "robot-boot", "semantic obstacle preserves source clock identity");
    var mapEstimate = new LocalizationState(Int64.ofInt(4),
      new Pose2(5.0, 2.0, Math.PI * 0.5),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(140),
      Int64.ofInt(150),
      "robot-boot",
      "host-clock");
    var perceptionModel = new RobotModel("framed-perception");
    var perceptionBase = perceptionModel.addLink(new Link("base", "base"));
    var mast = perceptionModel.addLink(new Link("mast", "mast"));
    var mastLift = perceptionModel.addJoint(new Joint("mast-lift", JointType.Prismatic, perceptionBase, mast));
    mastLift.limits = new JointLimits(0.0, 1.5, 0.5, 100.0);
    var laserMount = perceptionModel.addFrame(new Frame("laser mount", perceptionBase, "laser"));
    laserMount.position = [0.2, 0.0, 0.3];
    laserMount.rotation = [0.0, 0.0, Math.sin(Math.PI * 0.25), Math.cos(Math.PI * 0.25)];
    var mountedLidar = perceptionModel.addSensor(new Sensor("front-lidar", "lidar"));
    mountedLidar.frame = laserMount;
    var mastCameraMount = perceptionModel.addFrame(new Frame("mast camera mount", mast, "mast-camera"));
    mastCameraMount.position = [0.4, 0.0, 0.2];
    var perceptionFrames = FrameTree2.fromRobotModel(perceptionModel, "base");
    var authoredMount = perceptionFrames.lookup("base", "laser");
    check(Math.abs(authoredMount.x - 0.2) < 1e-9 && Math.abs(authoredMount.yaw - Math.PI * 0.5) < 1e-9,
      "planar frame tree compiles body sensor mounts from the robot model");
    throws(() -> perceptionFrames.lookup("base", "mast-camera"),
      "model frame helper omits articulated-link mounts that need joint-state transforms");
    var articulatedBlueprint = RobotRuntimeCompiler.compile(perceptionModel, new robotkit.profile.RobotProfile());
    var articulatedTree = RobotFrameTree2.fromSnapshot(perceptionModel,
      articulatedBlueprint,
      new RobotSnapshot("mast", Int64.ofInt(1), Int64.ofInt(100), [0.75], [0.0], [0.0], 1, 0),
      "base");
    var mastCamera = articulatedTree.lookup("base", "mast-camera");
    check(Math.abs(mastCamera.x - 0.4) < 1e-9 && Math.abs(mastCamera.y) < 1e-9,
      "snapshot frame tree resolves an elevated sensor through its current lift joint");

    var rotatingModel = new RobotModel("rotating-frame");
    var rotatingBase = rotatingModel.addLink(new Link("base", "base"));
    var turret = rotatingModel.addLink(new Link("turret", "turret"));
    var turretJoint = rotatingModel.addJoint(new Joint("turret-yaw", JointType.Revolute, rotatingBase, turret));
    turretJoint.limits = new JointLimits(-Math.PI, Math.PI, 2.0, 100.0);
    var turretFrame = rotatingModel.addFrame(new Frame("turret sensor", turret, "turret-sensor"));
    turretFrame.position = [1.0, 0.0, 0.0];
    var rotatingBlueprint = RobotRuntimeCompiler.compile(rotatingModel, new robotkit.profile.RobotProfile());
    var rotatingTree = RobotFrameTree2.fromSnapshot(rotatingModel,
      rotatingBlueprint,
      new RobotSnapshot("turret", Int64.ofInt(1), Int64.ofInt(100), [Math.PI * 0.5], [0.0], [0.0], 1, 0),
      "base");
    var turretSensor = rotatingTree.lookup("base", "turret-sensor");
    check(Math.abs(turretSensor.x) < 1e-9
      && Math.abs(turretSensor.y - 1.0) < 1e-9 && Math.abs(turretSensor.yaw - Math.PI * 0.5) < 1e-9,
      "snapshot frame tree composes revolute joint motion with an authored sensor mount");
    var fixedLocalization = new FixedLocalization(mapEstimate);
    var framed = new FrameAwarePerception(perception, fixedLocalization);
    var framedSensor = new SensorFrame("front-lidar",
      "lidar",
      "laser",
      Int64.ofInt(9),
      Int64.ofInt(140),
      [1.0, 10.0, 10.0, 10.0],
      Int64.ofInt(150),
      "base",
      [0.2, 0.0, 0.3],
      laserMount.rotation,
      "robot-boot",
      "host-clock");
    var framedLidar = framed.observeRobotSnapshot(new RobotSnapshot("framed-lidar",
      Int64.ofInt(9),
      Int64.ofInt(140),
      [0.75],
      [0.0],
      [0.0],
      1,
      0,
      Int64.ofInt(150),
      [framedSensor],
      "robot-boot",
      "host-clock"),
      perceptionModel,
      articulatedBlueprint,
      "base",
      [framedSensor]);
    var framedObstacle = framedLidar.obstacles()[0];
    check(framedObstacle.detection.frameId == "map" && Math.abs(framedObstacle.detection.pose.x - 4.0) < 1e-9
      && Math.abs(framedObstacle.detection.pose.y - 2.2) < 1e-9
      && Math.abs(Pose2.wrapAngle(framedObstacle.detection.pose.yaw - Math.PI)) < 1e-9,
      "frame-aware perception composes localization and sensor mount transforms");
    equal(fixedLocalization.updateCount, 1, "robot-snapshot perception updates localization from the same observation");
    equal(framedObstacle.radiusMeters, obstacles[0].radiusMeters, "frame-aware perception retains obstacle geometry");
    equal(lidar.frameId, "base", "frame-aware perception does not mutate input sensor frames");

    // A map explains the returns that land on it: a wall at the first ray's hit point goes, the
    // return on free floor stays.
    var knownMap = new OccupancyGrid2(0.1, new Pose2(), 100, 50, "map", OccupancyCell.Free);
    knownMap.setCell(40, 22, OccupancyCell.Occupied);
    var mappedFrame = new SensorFrame("front-lidar",
      "lidar",
      "laser",
      Int64.ofInt(10),
      Int64.ofInt(140),
      [1.0, 10.0, 2.0, 10.0],
      Int64.ofInt(150),
      "base",
      [0.2, 0.0, 0.3],
      laserMount.rotation,
      "robot-boot",
      "host-clock");
    var mappedSnapshot = new RobotSnapshot("framed-lidar",
      Int64.ofInt(10),
      Int64.ofInt(140),
      [0.75],
      [0.0],
      [0.0],
      1,
      0,
      Int64.ofInt(150),
      [mappedFrame],
      "robot-boot",
      "host-clock");
    var unmapped = new FrameAwarePerception(perception,
      new FixedLocalization(mapEstimate)).observeRobotSnapshot(mappedSnapshot,
      perceptionModel,
      articulatedBlueprint,
      "base",
      [mappedFrame]);
    equal(unmapped.obstacles().length, 2, "without a map both returns are obstacles");
    var mappedPerception = new FrameAwarePerception(perception,
      new FixedLocalization(mapEstimate),
      null,
      new LidarMapFilter(knownMap, 0.1, 10.0));
    var leftOver = mappedPerception.observeRobotSnapshot(mappedSnapshot,
      perceptionModel,
      articulatedBlueprint,
      "base",
      [mappedFrame]).obstacles();
    check(leftOver.length == 1
      && Math.abs(leftOver[0].detection.pose.x - 7.0) < 1e-9 && Math.abs(leftOver[0].detection.pose.y - 2.2) < 1e-9,
      "a LiDAR map filter drops the returns the map explains and keeps the rest");
    equal(mappedFrame.values.get(0), 1.0, "the map filter does not change the frame it was given");

    var scanRanges = [for (_ in 0...64) 10.0];
    scanRanges[0] = 2.0;
    scanRanges[63] = 2.0;
    scanRanges[10] = 1.0;
    scanRanges[11] = 1.0;
    var clustered = perception.observe([new SensorFrame("dense-lidar",
      "lidar",
      "laser",
      Int64.ofInt(9),
      Int64.ofInt(130),
      scanRanges,
      Int64.ofInt(135),
      "base-link",
      null,
      null,
      "robot-boot",
      "host-clock")]);
    var clusteredObstacles = clustered.obstacles();
    check(clusteredObstacles.length == 2 && clusteredObstacles[0].detection.confidence > perception.minConfidence
      && clusteredObstacles[0].detection.pose.x > 1.9
      && Math.abs(clusteredObstacles[0].detection.pose.y) < 0.11 && clusteredObstacles[0].halfLengthMeters > 0.0,
      "LiDAR clustering merges nearby returns across the circular scan seam");
    var partialScan = new LidarObstaclePerception(10.0,
      0.1, 0.05, 0.5, 0.1, -Math.PI * 0.5, Math.PI).observe([new SensorFrame("front-scan",
      "lidar",
      "laser",
      Int64.ofInt(10),
      Int64.ofInt(140),
      [1.0, 10.0, 10.0],
      Int64.ofInt(145),
      "base-link",
      null,
      null,
      "robot-boot",
      "host-clock")]);
    check(Math.abs(partialScan.obstacles()[0].detection.pose.x) < 1e-9
      && Math.abs(partialScan.obstacles()[0].detection.pose.y + 1.0) < 1e-9,
      "LiDAR perception respects configured start angle and partial field of view");
    equal(observed.detections().length, 2, "a perception snapshot keeps its detections across later scans");

    var palletDetection = new Detection("pallet-1",
      "pallet",
      0.95,
      new Pose2(2.0, 1.0, 0.2),
      "laser",
      Int64.ofInt(1),
      Int64.ofInt(200),
      Int64.ofInt(220),
      "camera-boot",
      "host-clock");
    var pallet = new Pallet(palletDetection, 1.2, 0.8, 0.15);
    var dock = new DockingTarget(new Detection("dock-1",
      "dock",
      0.9,
      new Pose2(4.0, 0.0, 0.0),
      "laser",
      Int64.ofInt(2),
      Int64.ofInt(210),
      Int64.ofInt(230),
      "camera-boot",
      "host-clock"),
      new Pose2(3.0, 0.0, 0.0));
    var semantic = new PerceptionSnapshot([palletDetection], [], [pallet], [dock]);
    check(semantic.pallets()[0].lengthMeters == 1.2 && semantic.dockingTargets()[0].approachPose.x == 3.0,
      "perception values represent pallet and docking targets");
    var sceneTruth:PerceptionSnapshot = semantic;
    var truthPerception = new GroundTruthPerception(() -> sceneTruth);
    var truthObservation = truthPerception.observe([]);
    check(truthObservation.pallets()[0].detection.id == "pallet-1"
      && truthObservation.dockingTargets()[0].detection.id == "dock-1",
      "ground-truth perception supplies semantic scene values through the perception API");
    var framedTruth = new FrameAwarePerception(truthPerception,
      new FixedLocalization(mapEstimate), perceptionFrames).observe([]);
    var framedPallet = framedTruth.pallets()[0];
    var framedDock = framedTruth.dockingTargets()[0];
    check(framedPallet.detection.frameId == "map"
      && Math.abs(framedPallet.detection.pose.x - 3.0) < 1e-9 && framedDock.detection.frameId == "map"
      && Math.abs(framedDock.approachPose.x - 2.0) < 1e-9 && Math.abs(framedDock.approachPose.y - 2.2) < 1e-9,
      "frame-aware perception transforms pallet poses and docking approach poses");
    var invalidEstimate = new FixedLocalization(new LocalizationState(Int64.ofInt(5),
      new Pose2(),
      "map",
      "base",
      PoseCovariance2.zero(),
      Invalid,
      Int64.ofInt(150),
      Int64.ofInt(160),
      "robot-boot",
      "host-clock"));
    throws(() -> new FrameAwarePerception(perception, invalidEstimate, perceptionFrames).observe([lidar]),
      "frame-aware perception refuses to project detections from invalid localization");
    throws(() -> new FrameAwarePerception(perception,
      new FixedLocalization(mapEstimate), new FrameTree2()).observe([new SensorFrame("unframed-lidar",
      "lidar",
      "unconnected-laser",
      Int64.ofInt(10),
      Int64.ofInt(160),
      [1.0],
      Int64.ofInt(170),
      "base-link",
      null,
      null,
      "robot-boot",
      "host-clock")]),
      "frame-aware perception refuses disconnected sensor frames");
    var tiltedModel = new RobotModel("tilted-sensor");
    var tiltedBase = tiltedModel.addLink(new Link("base", "base"));
    var tiltedMount = tiltedModel.addFrame(new Frame("tilted laser", tiltedBase, "tilted-laser"));
    tiltedMount.rotation = [Math.sin(0.1), 0.0, 0.0, Math.cos(0.1)];
    throws(() -> FrameTree2.fromRobotModel(tiltedModel, "base"),
      "planar frame tree rejects authored sensor mounts with roll or pitch");
    sceneTruth = new PerceptionSnapshot([], [obstacles[0]], [], []);
    check(truthPerception.observe([lidar]).obstacles()[0].detection.id == obstacles[0].detection.id
      && truthPerception.observe([]).pallets().length == 0,
      "ground-truth perception reads current scene truth independently of sensor frames");

    var envelope = new StoppingEnvelope(2.0, 0.5, 2.0);
    check(Math.abs(envelope.distanceMeters - 2.0) < 1e-9,
      "stopping envelope includes reaction distance and braking distance");
    var restrictions:Array<SafetyRestriction> = [SpeedLimited(0.4), StopRequired("aisle blocked")];
    var safety = new SafetyState(SafetyPhase.Restricted,
      0.4,
      envelope,
      restrictions,
      Int64.ofInt(300),
      Int64.ofInt(320),
      "robot-boot",
      "host-clock");
    restrictions.pop();
    equal(safety.restrictions().length, 2, "safety state owns active restrictions");
    check(safety.speedLimitMetersPerSecond == 0.4 && safety.stoppingEnvelope.distanceMeters == 2.0,
      "safety state exposes current speed limit and stopping envelope");
    throws(() -> new StoppingEnvelope(1.0, 0.0, 0.0), "stopping envelope requires positive deceleration");

    var battery = new BatteryState("traction-pack",
      0.75,
      48.0,
      12.0,
      31.0,
      Int64.ofInt(400),
      Int64.ofInt(420),
      "battery-boot",
      "host-clock",
      720.0);
    check(battery.chargeFraction == 0.75 && battery.currentAmps > 0.0 && battery.remainingEnergyWattHours == 720.0,
      "battery state exposes charge, electrical state, and remaining energy");
    throws(() -> new BatteryState("bad-pack", 1.1, 48.0, 0.0, 20.0, Int64.ofInt(0), Int64.ofInt(0), "battery",
      "host"),
      "battery state rejects invalid charge fractions");
  }

  static function testLoadSafetyPolicy():Void {
    var robot = new FakeRobot("load-safety") {
      jointNames = ["left-wheel", "right-wheel", "lift"],
      positions = [0.0, 0.0, 0.0],
      velocities = [0.0, 0.0, 0.0],
      efforts = [0.0, 0.0, 0.0]
    };
    var base = new MobileBase(robot,
      new DifferentialDrive(0, 1, 0.1, 0.5),
      new MotionLimits(1.0, 2.0, 2.0, 3.0),
      Footprint.rectangle(0.8, 0.6));
    var forks = new Forks(robot,
      new ForkConfig(new ForkAxisConfig("lift", 0.0, 2.0), new LoadLimits(1000.0, 600.0, 2.0)));
    var policy = new LoadSafetyPolicy(base, forks, new LoadSafetyConfiguration());
    var unknown = policy.state();
    check(unknown.phase == SafetyPhase.Restricted && base.motionLimits.maxLinearSpeed
      < base.nominalMotionLimits.maxLinearSpeed && switch unknown.restrictions()[0] {
        case LoadStateUnknown:
          true;
        case _:
          false;
      }, "Load safety applies conservative motion limits when load state is unknown");
    var unknownFootprint:Footprint = unknown.footprint ?? throw new Exception("Missing unknown footprint");
    var baseFootprint:Footprint = base.footprint ?? throw new Exception("Missing base footprint");
    check(unknownFootprint.radius > baseFootprint.radius,
      "Unknown load state expands the reported footprint by its configured margin");

    forks.setLoadState(LoadState.empty());
    var empty = policy.refresh();
    var emptyLimits:MotionLimits = empty.effectiveMotionLimits ?? throw new Exception("Missing empty limits");
    check(empty.phase == SafetyPhase.Normal
      && base.motionLimits.maxLinearSpeed == base.nominalMotionLimits.maxLinearSpeed,
      "Confirmed empty forks restore nominal mobile limits");
    base.command(new Twist2(0.8, 0.0), 1.0);
    empty = policy.refresh();

    var payload = new Payload(500.0, 1.2, 0.8, 0.8, 0.6, 0.0, 0.4);
    forks.setLoadState(LoadState.carried(payload));
    var loaded = policy.refresh();
    var loadedLimits:MotionLimits = loaded.effectiveMotionLimits ?? throw new Exception("Missing loaded limits");
    var loadedFootprint:Footprint = loaded.footprint ?? throw new Exception("Missing loaded footprint");
    var vertices = loadedFootprint.vertices();
    var maxX = vertices[0].x;
    for (point in vertices) maxX = Math.max(maxX, point.x);
    check(loaded.phase == SafetyPhase.Restricted && loadedLimits.maxLinearSpeed < emptyLimits.maxLinearSpeed
      && loadedLimits.maxLinearAcceleration < emptyLimits.maxLinearAcceleration
      && loaded.stoppingEnvelope.distanceMeters > empty.stoppingEnvelope.distanceMeters && maxX >= 1.19,
      "Payload mass reduces driving limits and stopping margin while expanding the footprint");

    robot.positions[2] = 1.5;
    var raised = policy.refresh();
    var raisedLimits:MotionLimits = raised.effectiveMotionLimits ?? throw new Exception("Missing raised limits");
    var hasHeightRestriction = false;
    for (restriction in raised.restrictions()) {
      if (switch restriction {
        case ForkHeightLimited(_):
          true;
        case _:
          false;
      }) {
        hasHeightRestriction = true;
      }
    }
    check(raisedLimits.maxAngularSpeed < loadedLimits.maxAngularSpeed && hasHeightRestriction,
      "Raised forks further reduce turning speed and report the height restriction");

    robot.positions[2] = 0.0;
    forks.setLoadState(LoadState.carried(new Payload(1200.0, 1.0, 0.8, 0.8, 0.4)));
    var invalid = policy.refresh();
    check(invalid.phase == SafetyPhase.ProtectiveStop
      && base.safetyStopRequired && invalid.speedLimitMetersPerSecond == 0.0,
      "Load envelope violations latch a protective stop in the mobile view");
    throws(() -> base.command(new Twist2(0.1, 0.0), 0.1),
      "MobileBase blocks new motion commands while its load policy requires a stop");
    forks.setLoadState(LoadState.empty());
    var recovered = policy.refresh();
    check(recovered.phase == SafetyPhase.Normal && !base.safetyStopRequired,
      "A valid refreshed load state clears the policy stop and restores nominal limits");
    base.command(new Twist2(0.1, 0.0), 0.1);
  }

  static function testSimulatedMaterialHandlingScenario():Void {
    var modelDefinition = configuredForkliftModel();
    var model = modelDefinition.model;
    var modelProfile = modelDefinition.profile;
    var blueprint = RobotRuntimeCompiler.compile(model, modelProfile);
    var simulationHarness = new SimulationHarness(0.02);

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("material-handling",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    var base = MobileBase.fromBlueprint(robot, blueprint);
    var forks = Forks.fromBlueprint(robot, blueprint);
    forks.setLoadState(LoadState.empty());
    var loadSafety = new LoadSafetyPolicy(base, forks);
    var localization = new SimulationTruthLocalization(simulation, 0, "map", "link/base");
    var navigation = new Navigation(base, localization, 0.3, 0.45, 1.0);
    var plant = new DifferentialDrivePlant(simulationHarness, 0, base);
    var runner = new SkillRunner();
    var tick = 0;
    var timestep = 0.02;
    var latestSnapshot:RobotSnapshot = plant.step(Int64.ofInt(tick++));
    localization.update(latestSnapshot);
    loadSafety.refresh();
    var unloadedLimits = base.motionLimits;
    var grid = new OccupancyGrid2(0.2, new Pose2(-1.0, -2.0), 40, 20, "map", OccupancyCell.Free);
    var baseFootprint = base.footprint;
    if (baseFootprint == null) throw "Forklift model did not provide a base footprint";
    var unloadedCostmap = new Costmap2(grid, baseFootprint.radius, true, 0.3, 1.5);
    var unloadedNavigator = new Navigator(navigation, new AStarPlanner(unloadedCostmap), unloadedCostmap);

    var dockApproach = new Pose2(0.4, 0.0, 0.0);
    var palletPose = new Pose2(1.4, 0.0, 0.0);
    var pickApproach = new Pose2(0.9, 0.0, 0.0);
    var placeApproach = new Pose2(2.7, 0.0, 0.0);
    var chargerPose = new Pose2(3.4, 0.0, 0.0);
    var chargerApproach = new Pose2(3.0, 0.0, 0.0);
    function detection(id:String, kind:String, pose:Pose2):Detection {
      return new Detection(id,
        kind,
        0.98,
        pose,
        "map",
        latestSnapshot.sourceSequence,
        latestSnapshot.sourceTimestampNs,
        latestSnapshot.receivedTimestampNs,
        latestSnapshot.sourceClockId,
        latestSnapshot.receivedClockId);
    }
    // Scene truth and a deterministic load sensor make pallet interaction
    // repeatable; chassis and fork actuation still advance through SimKit.
    var groundTruth = new GroundTruthPerception(() -> {
      var palletDetection = detection("pallet-17", "pallet", palletPose);
      var dockDetection = detection("pallet-staging", "dock", palletPose);
      var chargerDetection = detection("charger-1", "charger", chargerPose);
      return new PerceptionSnapshot([],
        [],
        [new Pallet(palletDetection, 1.2, 0.8, 0.15)],
        [new DockingTarget(dockDetection, dockApproach), new DockingTarget(chargerDetection, chargerApproach)]);
    });
    var scene = groundTruth.observe(latestSnapshot.sensors.toArray());
    check(scene.dockingTargets().length == 2 && scene.pallets().length == 1,
      "simulated scene supplies pallet and charger detections");
    var observeNavigation:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      latestSnapshot = snapshot;
      localization.update(snapshot);
      return groundTruth.observe(snapshot.sensors.toArray());
    };

    var observationHook:(RobotSnapshot) -> Void = _ -> {};
    var controlHook:() -> Void = () -> {};
    function runSkill(skill:Skill):SkillStatus {
      var status = runner.start(skill);
      var steps = 0;
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && steps < 1500) {
        var snapshot = plant.step(Int64.ofInt(tick++));
        latestSnapshot = snapshot;
        observationHook(snapshot);
        loadSafety.refresh();
        status = runner.update(snapshot, timestep);
        controlHook();
        steps++;
      }
      return status;
    }

    var dock = new Dock(unloadedNavigator, scene.dockingTargets()[0], observeNavigation);
    check((switch (runSkill(dock)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null,
      "SkillRunner docks at the pallet staging pose in simulation");

    var payload = new Payload(500.0, 1.2, 0.8, 0.15, 0.6, 0.0, 0.35);
    var pickScene = groundTruth.observe(latestSnapshot.sensors.toArray());
    var pallet = pickScene.pallets()[0];
    var pick = new PickPallet(unloadedNavigator,
      observeNavigation,
      forks,
      pallet,
      payload,
      pickApproach,
      0.5,
      0.1,
      0.45,
      0.06,
      0.1);
    observationHook = _ -> {
      if (runner.activeSkill() == pick && forks.loadState.payload == payload && !forks.loadState.secured
        && forks.state().lift.position >= 0.49) {
        forks.setLoadState(LoadState.carried(payload));
      }
    };
    var pickStatus = runSkill(pick);
    observationHook = _ -> {};
    check((switch (pickStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null && forks.loadState.secured
      && forks.loadState.payload == payload && Math.abs(forks.state().lift.position - 0.5) < 1e-6,
      "SkillRunner picks and secures the pallet after simulated fork actuation");

    var loadedState = loadSafety.refresh();
    var loadedLimits = base.motionLimits;
    var loadedFootprint = loadedState.footprint;
    if (loadedFootprint == null) throw "Forklift load policy did not provide both robot footprints";
    check(loadedState.phase == SafetyPhase.Restricted && loadedLimits.maxLinearSpeed < unloadedLimits.maxLinearSpeed
      && loadedLimits.maxLinearAcceleration < unloadedLimits.maxLinearAcceleration
      && loadedFootprint.radius > baseFootprint.radius,
      "confirmed pallet load lowers driving limits and expands the planning footprint");

    var costmap = new Costmap2(grid, loadedFootprint.radius, true, 0.3, 1.5);
    var planner = new AStarPlanner(costmap);
    var loadedNavigator = new Navigator(navigation, planner, costmap);
    var loadedGoalPose = new Pose2(2.4, 0.0, 0.0);
    var loadedGoal = new GoTo(loadedNavigator,
      new NavigationGoal(loadedGoalPose, "map", 0.12, 0.12), observeNavigation);
    var maxLoadedCommand = 0.0;
    controlHook = () -> {
      maxLoadedCommand = Math.max(maxLoadedCommand, Math.abs(base.currentCommand().linear));
    };
    var loadedStatus = runSkill(loadedGoal);
    controlHook = () -> {};
    var loadedEstimate = localization.state();
    check((switch (loadedStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    })
      && runner.result() != null && maxLoadedCommand > 0.05 && maxLoadedCommand <= loadedLimits.maxLinearSpeed + 1e-9
      && loadedEstimate != null && Math.abs(loadedEstimate.pose.x - loadedGoalPose.x) <= 0.14,
      "goal-level GoTo reaches the delivery area within load-reduced speed limits");

    var place = new PlacePallet(loadedNavigator,
      observeNavigation,
      forks,
      payload,
      placeApproach,
      0.0,
      0.0,
      0.45,
      0.06,
      0.1);
    observationHook = _ -> {
      if (runner.activeSkill() == place
        && forks.loadState.secured && forks.state().lift.position <= 0.01) {
        forks.setLoadState(LoadState.empty());
      }
    };
    var placeStatus = runSkill(place);
    check((switch (placeStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null
      && forks.loadState.observed && !forks.loadState.secured && forks.loadState.payload == null,
      "SkillRunner places the pallet after simulated release confirmation");
    loadSafety.refresh();
    check(base.motionLimits.maxLinearSpeed == unloadedLimits.maxLinearSpeed && !base.safetyStopRequired,
      "confirmed pallet release restores the unloaded motion limits");

    var chargingScene = groundTruth.observe(latestSnapshot.sensors.toArray());
    var chargerTarget = chargingScene.dockingTargets()[1];
    var power = new FakePower();
    power.battery = new BatteryState("traction-pack",
      0.3,
      48.0,
      10.0,
      25.0,
      latestSnapshot.sourceTimestampNs,
      latestSnapshot.receivedTimestampNs,
      latestSnapshot.sourceClockId,
      latestSnapshot.receivedClockId);
    var charge = new Charge(loadedNavigator, chargerTarget, power, 0.8, observeNavigation);
    var chargeStatus = runner.start(charge);
    var chargeTicks = 0;
    while ((switch (chargeStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (charge.dock.status()) {
      case SkillStatus.Running: true;
      default: false;
    }) && chargeTicks < 1500) {
      latestSnapshot = plant.step(Int64.ofInt(tick++));
      loadSafety.refresh();
      chargeStatus = runner.update(latestSnapshot, timestep);
      chargeTicks++;
    }
    check((switch (chargeStatus) {
      case SkillStatus.Running: true;
      default: false;
    })
      && (switch (charge.dock.status()) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.activeSkill() == charge,
      "Charge docks at the detected charger and waits while the battery is low");
    power.battery = new BatteryState("traction-pack",
      0.85,
      48.0,
      -4.0,
      25.0,
      latestSnapshot.sourceTimestampNs,
      latestSnapshot.receivedTimestampNs,
      latestSnapshot.sourceClockId,
      latestSnapshot.receivedClockId);
    chargeStatus = runner.update(latestSnapshot, timestep);
    check((switch (chargeStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null && runner.activeSkill() == null,
      "Charge completes through SkillRunner when the battery reaches its target");

    robot.close();
    simulationHarness.dispose();
  }

  static function testForkliftSkillsOnSimulationAndReplay():Void {
    var modelDefinition = configuredForkliftModel();
    var model = modelDefinition.model;
    var modelProfile = modelDefinition.profile;
    var blueprint = RobotRuntimeCompiler.compile(model, modelProfile);
    var linkNames = [for (link in model.links) link.name];
    var jointNames = [for (joint in model.joints) joint.name];
    var simulationHarness = new SimulationHarness(0.01);

    var simulation = simulationHarness.simulation;
    var recordingPath = '/tmp/robotkit-${std.process.Environment.id()}-forklift-skills.mcap';
    var writer = new McapRobotRecording(recordingPath, 4 * 1024 * 1024);
    var sourceRobot = new SimulatedRobot("forklift",
      simulation.addRobot(blueprint),
      "simulated forklift",
      linkNames,
      jointNames);
    var simulatedRobot = new RecordingRobot(sourceRobot, writer);
    var base = MobileBase.fromRobot(simulatedRobot, model, modelProfile);
    var localization = new WheelOdometryLocalization(base);
    var navigation = new Navigation(base, localization, 0.2, 0.2, 0.8);
    var liveFootprint = base.footprint;
    if (liveFootprint == null) throw "Forklift model did not provide a footprint";
    var liveGrid = new OccupancyGrid2(0.1, new Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    var liveCostmap = new Costmap2(liveGrid, liveFootprint.radius);
    var liveNavigator = new Navigator(navigation, new AStarPlanner(liveCostmap), liveCostmap);
    var observeLive:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      localization.update(snapshot);
      return new PerceptionSnapshot();
    };
    var forks = Forks.fromRobot(simulatedRobot, model, modelProfile);
    simulationHarness.step(Int64.ofInt(1));
    var configuredScan = new robotkit.core.ImmutableSensorArray(sourceRobot.streams().latestFrames());
    check(configuredScan.length == 1
      && configuredScan.get(0).sensorId == "sensor/front-lidar" && configuredScan.get(0).frameId == "frame/front-lidar"
      && configuredScan.get(0).linkId == "link/base" && configuredScan.get(0).mountPosition.get(0) == 0.35,
      "authored sensor frame and mount reach the simulated forklift observation");
    var path = new Path([new Pose2(0.0, 0.0, 0.0), new Pose2(0.18, 0.0, 0.0)], "odom");
    var pathSkill = new FollowPath(navigation, path, new NavigationGoal(path.goal(), "odom", 0.02, 0.1));
    var skillRunner = new SkillRunner();
    var liveStatus = skillRunner.start(pathSkill);
    check((switch (liveStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && skillRunner.activeSkill() == pathSkill,
      "SkillRunner starts one robot-local skill and exposes it as active");
    var conflictingSkill = new FollowPath(navigation, path);
    throws(() -> skillRunner.start(conflictingSkill), "SkillRunner rejects a second skill while one is running");
    var ticks = 0;
    while (switch liveStatus {
      case Running:
        true;
      case _:
        false;
    }
      && ticks < 300) {
      var observation = simulatedRobot.snapshot();
      liveStatus = skillRunner.update(observation, 0.01);
      if (switch liveStatus {
        case Running:
          true;
        case _:
          false;
      }) {
        simulationHarness.step(Int64.ofInt((ticks + 1) * 10000000));
      }
      ticks++;
    }
    check(switch liveStatus {
      case Succeeded:
        true;
      case _:
        false;
    }
      && ticks < 300 && skillRunner.activeSkill() == null && skillRunner.result() != null,
      "SkillRunner completes FollowPath and retains its terminal result");
    var liveSnapshot = simulatedRobot.snapshot();
    var liveEstimate = localization.state();
    var liveEstimateValue:LocalizationState = liveEstimate
      ?? throw new Exception("Missing live estimate");
    var cancelPose = new Pose2(liveEstimateValue.pose.x + 1.0, liveEstimateValue.pose.y, liveEstimateValue.pose.yaw);
    var cancelPath = new Path([liveEstimateValue.pose, cancelPose], "odom");
    var cancelledSkill = new FollowPath(navigation, cancelPath);
    skillRunner.start(cancelledSkill);
    skillRunner.cancel();
    check((switch (skillRunner.status()) {
      case SkillStatus.Cancelled: true;
      default: false;
    })
      && skillRunner.activeSkill() == null && skillRunner.result() != null,
      "SkillRunner cancels its active skill and records a terminal result");

    // Every approach below is far outside its goal tolerance, so each skill must
    // plan and drive the forklift before it can complete.
    var liveTick = ticks + 1;
    function nextLiveTimestamp():Int64 return Int64.fromFloat((liveTick++) * 10000000.0);
    function liveApproachReached():Bool return (switch (liveNavigator.status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    });
    function runLive(initial:SkillStatus, update:(RobotSnapshot) -> SkillStatus, until:() -> Bool):SkillStatus {
      var status = initial;
      var count = 0;
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && !until() && count < 3000) {
        status = update(simulatedRobot.snapshot());
        if ((switch (status) {
          case SkillStatus.Running: true;
          default: false;
        }) && !until()) {
          simulationHarness.step(nextLiveTimestamp());
        }
        count++;
      }
      return status;
    }
    function livePose():Pose2 {
      var estimate:LocalizationState = localization.state()
        ?? throw new Exception("Missing estimate");
      return estimate.pose;
    }
    function distance(a:Pose2, b:Pose2):Float return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

    var dockStart = livePose();
    var dockPose = new Pose2(dockStart.x + 0.3, dockStart.y, dockStart.yaw);
    var dockDetection = new Detection("charger-dock",
      "dock",
      0.95,
      dockPose,
      "odom",
      liveSnapshot.sourceSequence,
      liveSnapshot.sourceTimestampNs,
      liveSnapshot.receivedTimestampNs,
      liveSnapshot.sourceClockId,
      liveSnapshot.receivedClockId);
    var dock = new Dock(liveNavigator, new DockingTarget(dockDetection, dockPose), observeLive);
    var dockStatus = runLive(skillRunner.start(dock),
      snapshot -> skillRunner.update(snapshot, 0.01),
      () -> false);
    var dockEnd = livePose();
    check((switch (dockStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && skillRunner.activeSkill() == null && distance(dockEnd,
      dockStart) > 0.2 && distance(dockEnd,
      dockPose) <= 0.06,
      'SkillRunner runs Dock and drives the forklift to its approach (status ${dockStatus}, pose ${dockEnd.x},${dockEnd.y})');

    var pickStart = livePose();
    var pickPose = new Pose2(pickStart.x + 0.3, pickStart.y, pickStart.yaw);
    liveSnapshot = simulatedRobot.snapshot();
    var palletDetection = new Detection("pallet-17",
      "pallet",
      0.98,
      new Pose2(pickPose.x + 0.5, pickPose.y, pickPose.yaw),
      "odom",
      liveSnapshot.sourceSequence,
      liveSnapshot.sourceTimestampNs,
      liveSnapshot.receivedTimestampNs,
      liveSnapshot.sourceClockId,
      liveSnapshot.receivedClockId);
    var pallet = new Pallet(palletDetection, 1.2, 0.8, 0.15);
    var payload = new Payload(500.0, 1.2, 0.8, 0.15, 0.6, 0.0, 0.35);
    var pick = new PickPallet(liveNavigator, observeLive, forks, pallet, payload, pickPose, 0.5, 0.1, 0.45, 0.05, 0.1);
    pick.start();
    var pickStatus = runLive(pick.status(), snapshot -> pick.update(snapshot, 0.01), liveApproachReached);
    var pickEnd = livePose();
    check((switch (pickStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && forks.loadState.payload == payload && !forks.loadState.secured && distance(pickEnd,
      pickStart) > 0.2 && distance(pickEnd,
      pickPose) <= 0.06,
      "PickPallet drives to its approach and then commands its simulated fork mechanism");
    simulationHarness.step(nextLiveTimestamp());
    var forkObservation = forks.state();
    var observedTilt = forkObservation.tilt;
    check(Math.abs(forkObservation.lift.position - 0.5) < 1e-9 && observedTilt != null
      && Math.abs(observedTilt.position - 0.1) < 1e-9,
      "simulated runtime applies the fork position batch");
    forks.setLoadState(LoadState.carried(payload));
    pickStatus = pick.update(simulatedRobot.snapshot(), 0.01);
    check(switch pickStatus {
      case Succeeded:
        true;
      case _:
        false;
    }
      && pick.result() != null, "PickPallet completes only after secured-load confirmation");

    var travelStart = localization.state();
    var travelStartValue:LocalizationState = travelStart
      ?? throw new Exception("Missing travel start");
    var travelPose = new Pose2(travelStartValue.pose.x + 0.12, travelStartValue.pose.y, travelStartValue.pose.yaw);
    var travelPath = new Path([travelStartValue.pose, travelPose], "odom");
    var travel = new FollowPath(navigation, travelPath, new NavigationGoal(travelPose, "odom", 0.02, 0.1));
    travel.start();
    var travelStatus = travel.status();
    var travelTicks = 0;
    while (switch travelStatus {
      case Running:
        true;
      case _:
        false;
    }
      && travelTicks < 300) {
      var observation = simulatedRobot.snapshot();
      travelStatus = travel.update(observation, 0.01);
      if (switch travelStatus {
        case Running:
          true;
        case _:
          false;
      }) {
        simulationHarness.step(nextLiveTimestamp());
      }
      travelTicks++;
    }
    check(switch travelStatus {
      case Succeeded:
        true;
      case _:
        false;
    }
      && travelTicks < 300, "FollowPath drives the loaded forklift to a second location");

    var placeStart = livePose();
    var placePose = new Pose2(placeStart.x + 0.3, placeStart.y, placeStart.yaw);
    var place = new PlacePallet(liveNavigator, observeLive, forks, payload, placePose, 0.0, 0.0, 0.35);
    place.start();
    var placeStatus = runLive(place.status(),
      snapshot -> place.update(snapshot, 0.01),
      liveApproachReached);
    var placeEnd = livePose();
    check(switch placeStatus {
      case Running:
        true;
      case _:
        false;
    }
      && forks.loadState.secured && forks.loadState.payload == payload && distance(placeEnd,
      placeStart) > 0.2 && distance(placeEnd,
      placePose) <= 0.09, "PlacePallet drives to its drop pose, commands the forks, and waits for release");
    simulationHarness.step(nextLiveTimestamp());
    forks.setLoadState(LoadState.empty());
    placeStatus = place.update(simulatedRobot.snapshot(), 0.01);
    check(switch placeStatus {
      case Succeeded:
        true;
      case _:
        false;
    }, "PlacePallet completes only after empty-load confirmation");

    var chargeStart = livePose();
    var chargePose = new Pose2(chargeStart.x + 0.3, chargeStart.y, chargeStart.yaw);
    liveSnapshot = simulatedRobot.snapshot();
    var chargeDetection = new Detection("charger-1",
      "charger",
      0.95,
      chargePose,
      "odom",
      liveSnapshot.sourceSequence,
      liveSnapshot.sourceTimestampNs,
      liveSnapshot.receivedTimestampNs,
      liveSnapshot.sourceClockId,
      liveSnapshot.receivedClockId);
    var livePower = new FakePower();
    livePower.battery = new BatteryState("traction-pack",
      0.6,
      48.0,
      -4.0,
      25.0,
      liveSnapshot.sourceTimestampNs,
      liveSnapshot.receivedTimestampNs,
      liveSnapshot.sourceClockId,
      liveSnapshot.receivedClockId);
    var charge = new Charge(liveNavigator, new DockingTarget(chargeDetection, chargePose), livePower, 0.8, observeLive);
    charge.start();
    var chargeStatus = runLive(charge.status(),
      snapshot -> charge.update(snapshot, 0.01),
      liveApproachReached);
    var chargeEnd = livePose();
    check((switch (chargeStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (charge.dock.status()) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && distance(chargeEnd,
      chargeStart) > 0.2 && distance(chargeEnd,
      chargePose) <= 0.06,
      "Charge docks at the charger and then waits while the battery is below its target");
    liveSnapshot = simulatedRobot.snapshot();
    livePower.battery = new BatteryState("traction-pack",
      0.85,
      48.0,
      -4.0,
      25.0,
      liveSnapshot.sourceTimestampNs,
      liveSnapshot.receivedTimestampNs,
      liveSnapshot.sourceClockId,
      liveSnapshot.receivedClockId);
    check(switch charge.update(liveSnapshot, 0.01) {
      case Succeeded:
        true;
      case _:
        false;
    }, "Charge completes when the battery reaches its target fraction");

    check(simulatedRobot.recordingError == null, "recording adapter preserves an error-free forklift run");
    check(Int64.compare(writer.status().dropped, Int64.ofInt(0)) == 0,
      "MCAP recording accepts the complete forklift run");
    writer.close();
    var recording = McapRecordingReader.load(recordingPath);
    check(recording.commands.length > 3 && recording.snapshots.length > 3,
      "MCAP stores forklift target batches and the observation stream");

    var replayDescription = new RobotDescription("forklift", "recorded forklift", linkNames, jointNames);
    var replayCapabilities = new RobotCapabilities("forklift",
      5,
      [
        robotkit.core.JointTargetMode.Position,
        robotkit.core.JointTargetMode.Velocity,
        robotkit.core.JointTargetMode.Effort
      ],
      robotkit.core.ExecutionCapabilities.unavailable(),
      new robotkit.core.TimingCapabilities(false, false, trajectorykit.validation.ValidationGuarantee.Unchecked));

    var goalReplay = new ReplayRobot("forklift", recording, replayDescription, replayCapabilities);
    var goalReplayBase = MobileBase.fromBlueprint(goalReplay, blueprint);
    var goalReplayLocalization = new WheelOdometryLocalization(goalReplayBase);
    var goalReplayNavigation = new Navigation(goalReplayBase, goalReplayLocalization, 0.2, 0.2, 0.8);
    var goalReplayGrid = new OccupancyGrid2(0.1, new Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    var goalReplayCostmap = new Costmap2(goalReplayGrid, 0.25);
    var goalReplayNavigator = new Navigator(goalReplayNavigation,
      new AStarPlanner(goalReplayCostmap),
      goalReplayCostmap);
    goalReplayLocalization.update(goalReplay.snapshot());
    var goalReplaySkill = new GoTo(goalReplayNavigator,
      new NavigationGoal(path.goal(), "odom", 0.02, 0.1), snapshot -> {
        goalReplayLocalization.update(snapshot);
        return new PerceptionSnapshot();
      });
    var goalReplayRunner = new SkillRunner();
    var goalReplayStatus = goalReplayRunner.start(goalReplaySkill);
    while ((switch (goalReplayStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && goalReplay.advance()) {
      goalReplayStatus = goalReplayRunner.update(goalReplay.snapshot(),
        0.01);
    }
    check((switch (goalReplayStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && goalReplayRunner.result() != null,
      "goal-level GoTo completes against recorded ReplayRobot observations");
    goalReplay.close();

    var replay = new ReplayRobot("forklift", recording, replayDescription, replayCapabilities);
    var replayBase = MobileBase.fromBlueprint(replay, blueprint);
    var replayLocalization = new WheelOdometryLocalization(replayBase);
    var replayNavigation = new Navigation(replayBase, replayLocalization, 0.2, 0.2, 0.8);
    var replayFootprint = replayBase.footprint;
    if (replayFootprint == null) throw "Recorded forklift model did not provide a footprint";
    var replayGrid = new OccupancyGrid2(0.1, new Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    var replayCostmap = new Costmap2(replayGrid, replayFootprint.radius);
    var replayNavigator = new Navigator(replayNavigation, new AStarPlanner(replayCostmap), replayCostmap);
    var observeReplay:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      replayLocalization.update(snapshot);
      return new PerceptionSnapshot();
    };
    var replayFollowPath = new FollowPath(replayNavigation, path, new NavigationGoal(path.goal(), "odom", 0.02, 0.1));
    var replaySkillRunner = new SkillRunner();
    var replayStatus = replaySkillRunner.start(replayFollowPath);
    replayStatus = replaySkillRunner.update(replay.snapshot(), 0.01);
    while (switch replayStatus {
      case Running:
        true;
      case _:
        false;
    }
      && replay.advance()) {
      replayStatus = replaySkillRunner.update(replay.snapshot(), 0.01);
    }
    check(switch replayStatus {
      case Succeeded:
        true;
      case _:
        false;
    }
      && replaySkillRunner.activeSkill() == null && replaySkillRunner.result() != null,
      "SkillRunner completes FollowPath against the recorded ReplayRobot observations");
    function replayApproachReached():Bool return (switch (replayNavigator.status) {
      case NavigatorStatus.Succeeded: true;
      default: false;
    });
    // Mirrors runLive: one update per distinct recorded observation.
    function runReplay(initial:SkillStatus, update:(RobotSnapshot) -> SkillStatus, until:() -> Bool):SkillStatus {
      var status = initial;
      if ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      }) && !until()) {
        status = update(replay.snapshot());
      }
      while ((switch (status) {
        case SkillStatus.Running: true;
        default: false;
      })
        && !until() && advanceReplaySample(replay)) {
        status = update(replay.snapshot());
      }
      return status;
    }
    function replayPose():Pose2 {
      var estimate:LocalizationState = replayLocalization.state()
        ?? throw new Exception("Missing estimate");
      return estimate.pose;
    }
    var replaySnapshot = replay.snapshot();
    var replayDockStart = replayPose();
    var replayDockPose = new Pose2(replayDockStart.x + 0.3, replayDockStart.y, replayDockStart.yaw);
    var replayDockDetection = new Detection("charger-dock",
      "dock",
      0.95,
      replayDockPose,
      "odom",
      replaySnapshot.sourceSequence,
      replaySnapshot.sourceTimestampNs,
      replaySnapshot.receivedTimestampNs,
      replaySnapshot.sourceClockId,
      replaySnapshot.receivedClockId);
    var replayDock = new Dock(replayNavigator, new DockingTarget(replayDockDetection, replayDockPose), observeReplay);
    var replayDockStatus = runReplay(replaySkillRunner.start(replayDock),
      snapshot -> replaySkillRunner.update(snapshot, 0.01),
      () -> false);
    check((switch (replayDockStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && replaySkillRunner.activeSkill() == null && distance(replayPose(),
      dockEnd) < 1e-9,
      "SkillRunner reproduces the recorded Dock approach through ReplayRobot");
    var replayForks = Forks.fromBlueprint(replay, blueprint);
    var replayPickStart = replayPose();
    var replayPickPose = new Pose2(replayPickStart.x + 0.3, replayPickStart.y, replayPickStart.yaw);
    replaySnapshot = replay.snapshot();
    var replayPallet = new Pallet(new Detection("pallet-17",
      "pallet",
      0.98,
      new Pose2(replayPickPose.x + 0.5, replayPickPose.y, replayPickPose.yaw),
      "odom",
      replaySnapshot.sourceSequence,
      replaySnapshot.sourceTimestampNs,
      replaySnapshot.receivedTimestampNs,
      replaySnapshot.sourceClockId,
      replaySnapshot.receivedClockId),
      1.2,
      0.8,
      0.15);
    var replayPick = new PickPallet(replayNavigator,
      observeReplay,
      replayForks,
      replayPallet,
      payload,
      replayPickPose,
      0.5,
      0.1,
      0.45,
      0.05,
      0.1);
    replayPick.start();
    var replayPickStatus = runReplay(replayPick.status(),
      snapshot -> replayPick.update(snapshot, 0.01),
      replayApproachReached);
    check((switch (replayPickStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && replayForks.loadState.payload == payload && distance(replayPose(),
      pickEnd) < 1e-9,
      "PickPallet reproduces the recorded approach before commanding the forks");
    check(advanceReplaySample(replay), "replay consumes the recorded fork-actuation tick");
    replayForks.setLoadState(LoadState.carried(payload));
    check(switch replayPick.update(replay.snapshot(), 0.01) {
      case Succeeded:
        true;
      case _:
        false;
    }, "PickPallet confirms the same load during replay");

    var replayTravelStart = replayLocalization.state();
    var replayTravelStartValue:LocalizationState = replayTravelStart
      ?? throw new Exception("Missing replay travel start");
    var replayTravelPose = new Pose2(travelPose.x, travelPose.y, travelPose.yaw);
    var replayTravelPath = new Path([replayTravelStartValue.pose, replayTravelPose], "odom");
    var replayTravel = new FollowPath(replayNavigation,
      replayTravelPath,
      new NavigationGoal(replayTravelPose, "odom", 0.02, 0.1));
    replayTravel.start();
    var replayTravelStatus = replayTravel.update(replay.snapshot(), 0.01);
    var replayTravelTicks = 0;
    while (switch replayTravelStatus {
      case Running:
        true;
      case _:
        false;
    }
      && advanceReplaySample(replay) && replayTravelTicks < 300) {
      replaySnapshot = replay.snapshot();
      replayTravelStatus = replayTravel.update(replaySnapshot, 0.01);
      replayTravelTicks++;
    }
    check(switch replayTravelStatus {
      case Succeeded:
        true;
      case _:
        false;
    }, "FollowPath reaches the second recorded location through ReplayRobot");
    var replayPlaceStart = replayPose();
    var replayPlacePose = new Pose2(replayPlaceStart.x + 0.3, replayPlaceStart.y, replayPlaceStart.yaw);
    var replayPlace = new PlacePallet(replayNavigator,
      observeReplay,
      replayForks,
      payload,
      replayPlacePose,
      0.0,
      0.0,
      0.35);
    replayPlace.start();
    var replayPlaceStatus = runReplay(replayPlace.status(),
      snapshot -> replayPlace.update(snapshot, 0.01),
      replayApproachReached);
    check(switch replayPlaceStatus {
      case Running:
        true;
      case _:
        false;
    }
      && replayForks.loadState.secured && distance(replayPose(),
      placeEnd) < 1e-9, "PlacePallet replays the same approach and fork command and awaits release");
    check(advanceReplaySample(replay), "replay consumes the recorded fork-release tick");
    replayForks.setLoadState(LoadState.empty());
    check(switch replayPlace.update(replay.snapshot(), 0.01) {
      case Succeeded:
        true;
      case _:
        false;
    }, "PlacePallet confirms release during replay");

    var replayChargeStart = replayPose();
    var replayChargePose = new Pose2(replayChargeStart.x + 0.3, replayChargeStart.y, replayChargeStart.yaw);
    replaySnapshot = replay.snapshot();
    var replayChargeDetection = new Detection("charger-1",
      "charger",
      0.95,
      replayChargePose,
      "odom",
      replaySnapshot.sourceSequence,
      replaySnapshot.sourceTimestampNs,
      replaySnapshot.receivedTimestampNs,
      replaySnapshot.sourceClockId,
      replaySnapshot.receivedClockId);
    var replayPower = new FakePower();
    replayPower.battery = new BatteryState("traction-pack",
      0.6,
      48.0,
      -4.0,
      25.0,
      replaySnapshot.sourceTimestampNs,
      replaySnapshot.receivedTimestampNs,
      replaySnapshot.sourceClockId,
      replaySnapshot.receivedClockId);
    var replayCharge = new Charge(replayNavigator,
      new DockingTarget(replayChargeDetection, replayChargePose),
      replayPower,
      0.8,
      observeReplay);
    replayCharge.start();
    var replayChargeStatus = runReplay(replayCharge.status(),
      snapshot -> replayCharge.update(snapshot, 0.01),
      replayApproachReached);
    check((switch (replayChargeStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && (switch (replayCharge.dock.status()) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && distance(replayPose(),
      chargeEnd) < 1e-9,
      "Charge reproduces the recorded docking and waits for the battery target");
    replaySnapshot = replay.snapshot();
    replayPower.battery = new BatteryState("traction-pack",
      0.85,
      48.0,
      -4.0,
      25.0,
      replaySnapshot.sourceTimestampNs,
      replaySnapshot.receivedTimestampNs,
      replaySnapshot.sourceClockId,
      replaySnapshot.receivedClockId);
    check(switch replayCharge.update(replaySnapshot, 0.01) {
      case Succeeded:
        true;
      case _:
        false;
    }, "Charge completes deterministically against ReplayRobot");
    var generated = replay.generatedCommands.commands;
    var generatedForkBatches = 0;
    for (command in generated) {
      if (command is JointTargets(targets, _)) {
        if (targets.length == 3 && targets[0].joint == 2) generatedForkBatches++;
      }
    }
    check(generated.length >= 3 && generatedForkBatches == 2,
      "ReplayRobot captures pick and place fork commands without altering source history");
    var forkliftCommandsMatch = generated.length == recording.commands.length;
    var firstMismatch = -1;
    for (commandIndex in 0...recording.commands.length) {
      if (commandIndex >= generated.length) break;
      switch recording.commands[commandIndex] {
        case JointTargets(sourceTargets, _):
          switch generated[commandIndex] {
            case JointTargets(replayTargets, _):
              if (sourceTargets.length != replayTargets.length) {
                forkliftCommandsMatch = false;
                if (firstMismatch < 0) firstMismatch = commandIndex;
              } else {
                for (targetIndex in 0...sourceTargets.length) {
                  var sourceTarget = sourceTargets[targetIndex];
                  var replayTarget = replayTargets[targetIndex];
                  if (sourceTarget.joint != replayTarget.joint || '${sourceTarget.mode}'
                    != '${replayTarget.mode}' || Math.abs(sourceTarget.target - replayTarget.target) > 1e-9) {
                    forkliftCommandsMatch = false;
                    if (firstMismatch < 0) firstMismatch = commandIndex;
                  }
                }
              }
            case _:
              forkliftCommandsMatch = false;
              if (firstMismatch < 0) firstMismatch = commandIndex;
          }
        case _:
          forkliftCommandsMatch = false;
          if (firstMismatch < 0) firstMismatch = commandIndex;
      }
    }
    if (firstMismatch < 0 && generated.length != recording.commands.length) {
      firstMismatch = generated.length
        < recording.commands.length ? generated.length : recording.commands.length;
    }
    if (!forkliftCommandsMatch) {
      println('forklift command batches: live=${recording.commands.length}, replay=${generated.length}, first mismatch=$firstMismatch');
      var start = firstMismatch > 2 ? firstMismatch - 2 : 0;
      var end = Math.min(firstMismatch + 3, Math.max(recording.commands.length, generated.length)).toInt();
      for (commandIndex in start...end) {
        var liveCommand = commandIndex
          < recording.commands.length ? commandSummary(recording.commands[commandIndex]) : "<missing>";
        var replayCommand = commandIndex < generated.length ? commandSummary(generated[commandIndex]) : "<missing>";
        println('command $commandIndex live=[$liveCommand] replay=[$replayCommand]');
      }
    }
    check(forkliftCommandsMatch, "forklift MCAP replay reproduces every recorded joint target batch");
    replay.close();
    simulatedRobot.close();
    simulationHarness.dispose();
    if (std.fs.Files.metadata(recordingPath).isOk()) std.fs.Files.delete(recordingPath).unwrap();
    if (std.fs.Files.metadata(recordingPath
      + ".incomplete.status").isOk()) {
      std.fs.Files.delete(recordingPath + ".incomplete.status").unwrap();
    }
  }
}
