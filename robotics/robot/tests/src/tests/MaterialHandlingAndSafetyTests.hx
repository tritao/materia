package tests;

import materia.robot.autonomy.mobile.DifferentialDrive;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.autonomy.safety.LoadSafetyPolicy;
import materia.robot.autonomy.skill.Charge;
import materia.robot.autonomy.skill.Dock;
import materia.robot.autonomy.skill.FollowPath;
import materia.robot.autonomy.skill.GoTo;
import materia.robot.autonomy.skill.PickPallet;
import materia.robot.autonomy.skill.PlacePallet;
import materia.robot.core.RobotCapabilities;
import materia.robot.core.RobotDescription;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.localization.FrameTree2;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.localization.RobotFrameTree2;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.material.ForkAxisConfig;
import materia.robot.material.ForkConfig;
import materia.robot.material.Forks;
import materia.robot.material.LoadLimits;
import materia.robot.material.LoadState;
import materia.robot.material.Payload;
import materia.robot.mobile.Footprint;
import materia.robot.mobile.MotionLimits;
import materia.robot.mobile.Twist2;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.navigation.AStarPlanner;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.Navigation;
import materia.robot.navigation.NavigationGoal;
import materia.robot.navigation.Navigator;
import materia.robot.navigation.NavigatorStatus;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.navigation.Path;
import materia.robot.perception.Detection;
import materia.robot.perception.DockingTarget;
import materia.robot.perception.FrameAwarePerception;
import materia.robot.perception.GroundTruthPerception;
import materia.robot.perception.LidarMapFilter;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.perception.Pallet;
import materia.robot.perception.PerceptionSnapshot;
import materia.robot.power.BatteryState;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.safety.LoadSafetyConfiguration;
import materia.robot.safety.SafetyPhase;
import materia.robot.safety.SafetyRestriction;
import materia.robot.safety.SafetyState;
import materia.robot.safety.StoppingEnvelope;
import materia.robot.simulation.DifferentialDrivePlant;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationTruthLocalization;
import materia.robot.skill.Skill;
import materia.robot.skill.SkillRunner;
import materia.robot.skill.SkillStatus;
import materia.spatial.Pose2;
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
    final robot = FakeRobot("fork-test") {
      jointNames = ["mast-lift", "fork-tilt", "fork-spread"],
      positions = [0.5, 0.1, 0.3],
      velocities = [0.0, -0.02, 0.0],
      efforts = [2.0, 0.5, 0.25]
    };
    final config = ForkConfig(ForkAxisConfig("mast-lift", 0.0, 2.0),
      LoadLimits(1000.0, 600.0, 1.8),
      ForkAxisConfig("fork-tilt", -0.5, 0.7),
      ForkAxisConfig("fork-spread", 0.0, 0.8));
    final forks = Forks(robot, config);
    final state = forks.state();
    final stateTilt = state.tilt;
    final stateSpread = state.spread;
    check(Math.abs(state.lift.position - 0.5) < 1e-9 && stateTilt != null && Math.abs(stateTilt.velocity + 0.02) < 1e-9
      && stateSpread != null && Math.abs(stateSpread.effort - 0.25) < 1e-9,
      "ForkState maps named axes to robot snapshot position, velocity, and effort");
    equal(state.sourceClockId, "unspecified", "ForkState retains source clock identity");

    final payload = Payload(500.0, 1.0, 0.8, 0.7, 0.6, 0.0, 0.35);
    forks.setLoadState(LoadState.carried(payload));
    forks.command(1.5, 0.2, 0.4);
    check(switch robot.lastCommand {
      case JointTargets(targets, _):
        targets.length == 3 && targets[0].joint == 0
          && targets[1].joint == 1 && targets[2].joint == 2 && targets[0].target == 1.5 && targets[1].target == 0.2
          && targets[2].target == 0.4 && targets[0].mode == materia.robot.core.JointTargetMode.Position
          && targets[1].mode
          == materia.robot.core.JointTargetMode.Position
          && targets[2].mode == materia.robot.core.JointTargetMode.Position;
      case _:
        false;
    }, "Forks sends lift, tilt, and spread targets as one atomic batch");

    forks.setLoadState(LoadState.carried(Payload(1200.0, 1.0, 0.8, 0.7, 0.4)));
    throws(() -> forks.raise(1.0), "Forks rejects payloads above the configured mass envelope");
    forks.setLoadState(LoadState.carried(payload));
    throws(() -> forks.raise(2.0), "Forks enforces the configured maximum lift height");
    throws(() -> forks.spreadTo(1.0), "Forks enforces configured axis position limits");
    throws(() -> Forks(robot,
      ForkConfig(ForkAxisConfig("missing-lift", 0.0, 1.0), LoadLimits(100.0, 100.0, 1.0))),
      "Forks requires configured joint names to exist in the robot description");
    throws(() -> LoadState(null, true, true), "secured load state requires a payload value");
    check(!LoadState.unknown().observed && LoadState.empty().observed,
      "load state distinguishes unknown from confirmed empty");
  }

  static function testPerceptionSafetyPower():Void {
    final lidar = SensorFrame("front-lidar", "lidar", "base", Int64.ofInt(8), Int64.ofInt(100), [1.0, 10.0, 0.5, 0.0], {
      receivedTimestampNs: Int64.ofInt(120),
      linkId: "base-link",
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final imu = SensorFrame("imu", "imu", "base", Int64.ofInt(2), Int64.ofInt(100), [0.0, 0.0, 0.0], {
      receivedTimestampNs: Int64.ofInt(120),
      linkId: "base-link",
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final perception = LidarObstaclePerception(10.0, 0.2, 0.05, 0.85);
    final observed = perception.observe([lidar, imu]);
    final obstacles = observed.obstacles();
    equal(obstacles.length, 2, "LiDAR perception emits hits and ignores max-range and zero rays");
    check(Math.abs(obstacles[0].detection.pose.x - 1.0) < 1e-9
      && Math.abs(obstacles[1].detection.pose.x + 0.5) < 1e-9 && obstacles[1].detection.frameId == "base",
      "LiDAR obstacle values retain planar coordinates and source frame");
    equal(obstacles[0].detection.sourceClockId, "robot-boot", "semantic obstacle preserves source clock identity");
    final mapEstimate = LocalizationState(Int64.ofInt(4), Pose2(5.0, 2.0, Math.PI * 0.5), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(140),
        receivedTimestampNs: Int64.ofInt(150),
        sourceClockId: "robot-boot",
        receivedClockId: "host-clock"
      });
    final perceptionModel = RobotModel("framed-perception");
    final perceptionBase = perceptionModel.addLink(Link("base", "base"));
    final mast = perceptionModel.addLink(Link("mast", "mast"));
    final mastLift = perceptionModel.addJoint(Joint("mast-lift", JointType.Prismatic, perceptionBase, mast));
    mastLift.limits = JointLimits(0.0, 1.5, 0.5, 100.0);
    final laserMount = perceptionModel.addFrame(Frame("laser mount", perceptionBase, "laser"));
    laserMount.position = [0.2, 0.0, 0.3];
    laserMount.rotation = [0.0, 0.0, Math.sin(Math.PI * 0.25), Math.cos(Math.PI * 0.25)];
    final mountedLidar = perceptionModel.addSensor(Sensor("front-lidar", "lidar"));
    mountedLidar.frame = laserMount;
    final mastCameraMount = perceptionModel.addFrame(Frame("mast camera mount", mast, "mast-camera"));
    mastCameraMount.position = [0.4, 0.0, 0.2];
    final perceptionFrames = FrameTree2.fromRobotModel(perceptionModel, "base");
    final authoredMount = perceptionFrames.lookup("base", "laser");
    check(Math.abs(authoredMount.x - 0.2) < 1e-9 && Math.abs(authoredMount.yaw - Math.PI * 0.5) < 1e-9,
      "planar frame tree compiles body sensor mounts from the robot model");
    throws(() -> perceptionFrames.lookup("base", "mast-camera"),
      "model frame helper omits articulated-link mounts that need joint-state transforms");
    final articulatedBlueprint = RobotRuntimeCompiler.compile(perceptionModel, materia.robot.profile.RobotProfile());
    final articulatedTree = RobotFrameTree2.fromSnapshot(perceptionModel,
      articulatedBlueprint,
      RobotSnapshot("mast", Int64.ofInt(1), Int64.ofInt(100), {positions: [0.75], velocities: [0.0], efforts: [0.0]}, 1,
      0),
      "base");
    final mastCamera = articulatedTree.lookup("base", "mast-camera");
    check(Math.abs(mastCamera.x - 0.4) < 1e-9 && Math.abs(mastCamera.y) < 1e-9,
      "snapshot frame tree resolves an elevated sensor through its current lift joint");

    final rotatingModel = RobotModel("rotating-frame");
    final rotatingBase = rotatingModel.addLink(Link("base", "base"));
    final turret = rotatingModel.addLink(Link("turret", "turret"));
    final turretJoint = rotatingModel.addJoint(Joint("turret-yaw", JointType.Revolute, rotatingBase, turret));
    turretJoint.limits = JointLimits(-Math.PI, Math.PI, 2.0, 100.0);
    final turretFrame = rotatingModel.addFrame(Frame("turret sensor", turret, "turret-sensor"));
    turretFrame.position = [1.0, 0.0, 0.0];
    final rotatingBlueprint = RobotRuntimeCompiler.compile(rotatingModel, materia.robot.profile.RobotProfile());
    final rotatingTree = RobotFrameTree2.fromSnapshot(rotatingModel,
      rotatingBlueprint,
      RobotSnapshot("turret", Int64.ofInt(1), Int64.ofInt(100), {
        positions: [Math.PI * 0.5],
        velocities: [0.0],
        efforts: [0.0]
      }, 1, 0),
      "base");
    final turretSensor = rotatingTree.lookup("base", "turret-sensor");
    check(Math.abs(turretSensor.x) < 1e-9
      && Math.abs(turretSensor.y - 1.0) < 1e-9 && Math.abs(turretSensor.yaw - Math.PI * 0.5) < 1e-9,
      "snapshot frame tree composes revolute joint motion with an authored sensor mount");
    final fixedLocalization = FixedLocalization(mapEstimate);
    final framed = FrameAwarePerception(perception, fixedLocalization);
    final framedSensor = SensorFrame("front-lidar", "lidar", "laser", Int64.ofInt(9), Int64.ofInt(140), [
      1.0,
      10.0,
      10.0,
      10.0
    ], {
      receivedTimestampNs: Int64.ofInt(150),
      linkId: "base",
      mountPosition: [0.2, 0.0, 0.3],
      mountRotation: laserMount.rotation,
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final framedLidar = framed.observeRobotSnapshot(RobotSnapshot("framed-lidar", Int64.ofInt(9), Int64.ofInt(140), {
      positions: [0.75],
      velocities: [0.0],
      efforts: [0.0]
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(150),
      sensors: [framedSensor],
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    }),
      perceptionModel,
      articulatedBlueprint,
      "base",
      [framedSensor]);
    final framedObstacle = framedLidar.obstacles()[0];
    check(framedObstacle.detection.frameId == "map" && Math.abs(framedObstacle.detection.pose.x - 4.0) < 1e-9
      && Math.abs(framedObstacle.detection.pose.y - 2.2) < 1e-9
      && Math.abs(Pose2.wrapAngle(framedObstacle.detection.pose.yaw - Math.PI)) < 1e-9,
      "frame-aware perception composes localization and sensor mount transforms");
    equal(fixedLocalization.updateCount, 1, "robot-snapshot perception updates localization from the same observation");
    equal(framedObstacle.radiusMeters, obstacles[0].radiusMeters, "frame-aware perception retains obstacle geometry");
    equal(lidar.frameId, "base", "frame-aware perception does not mutate input sensor frames");

    // A map explains the returns that land on it: a wall at the first ray's hit point goes, the
    // return on free floor stays.
    final knownMap = OccupancyGrid2(0.1, Pose2(), 100, 50, "map", OccupancyCell.Free);
    knownMap.setCell(40, 22, OccupancyCell.Occupied);
    final mappedFrame = SensorFrame("front-lidar", "lidar", "laser", Int64.ofInt(10), Int64.ofInt(140), [
      1.0,
      10.0,
      2.0,
      10.0
    ], {
      receivedTimestampNs: Int64.ofInt(150),
      linkId: "base",
      mountPosition: [0.2, 0.0, 0.3],
      mountRotation: laserMount.rotation,
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final mappedSnapshot = RobotSnapshot("framed-lidar", Int64.ofInt(10), Int64.ofInt(140), {
      positions: [0.75],
      velocities: [0.0],
      efforts: [0.0]
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(150),
      sensors: [mappedFrame],
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final unmapped = FrameAwarePerception(perception,
      FixedLocalization(mapEstimate)).observeRobotSnapshot(mappedSnapshot,
      perceptionModel,
      articulatedBlueprint,
      "base",
      [mappedFrame]);
    equal(unmapped.obstacles().length, 2, "without a map both returns are obstacles");
    final mappedPerception = FrameAwarePerception(perception,
      FixedLocalization(mapEstimate),
      null,
      LidarMapFilter(knownMap, 0.1, 10.0));
    final leftOver = mappedPerception.observeRobotSnapshot(mappedSnapshot,
      perceptionModel,
      articulatedBlueprint,
      "base",
      [mappedFrame]).obstacles();
    check(leftOver.length == 1
      && Math.abs(leftOver[0].detection.pose.x - 7.0) < 1e-9 && Math.abs(leftOver[0].detection.pose.y - 2.2) < 1e-9,
      "a LiDAR map filter drops the returns the map explains and keeps the rest");
    equal(mappedFrame.values.get(0), 1.0, "the map filter does not change the frame it was given");

    final scanRanges = [for (_ in 0...64) 10.0];
    scanRanges[0] = 2.0;
    scanRanges[63] = 2.0;
    scanRanges[10] = 1.0;
    scanRanges[11] = 1.0;
    final clustered =
      perception.observe([SensorFrame("dense-lidar", "lidar", "laser", Int64.ofInt(9), Int64.ofInt(130), scanRanges, {
        receivedTimestampNs: Int64.ofInt(135),
        linkId: "base-link",
        sourceClockId: "robot-boot",
        receivedClockId: "host-clock"
      })]);
    final clusteredObstacles = clustered.obstacles();
    check(clusteredObstacles.length == 2 && clusteredObstacles[0].detection.confidence > perception.minConfidence
      && clusteredObstacles[0].detection.pose.x > 1.9
      && Math.abs(clusteredObstacles[0].detection.pose.y) < 0.11 && clusteredObstacles[0].halfLengthMeters > 0.0,
      "LiDAR clustering merges nearby returns across the circular scan seam");
    final partialScan = LidarObstaclePerception(10.0, 0.1, 0.05, 0.5, 0.1, {
      startAngleRadians: -Math.PI * 0.5,
      fieldOfViewRadians: Math.PI
    }).observe([SensorFrame("front-scan", "lidar", "laser", Int64.ofInt(10), Int64.ofInt(140), [
      1.0,
      10.0,
      10.0
    ], {
      receivedTimestampNs: Int64.ofInt(145),
      linkId: "base-link",
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    })]);
    check(Math.abs(partialScan.obstacles()[0].detection.pose.x) < 1e-9
      && Math.abs(partialScan.obstacles()[0].detection.pose.y + 1.0) < 1e-9,
      "LiDAR perception respects configured start angle and partial field of view");
    equal(observed.detections().length, 2, "a perception snapshot keeps its detections across later scans");

    final palletDetection = Detection("pallet-1", "pallet", 0.95, Pose2(2.0, 1.0, 0.2), "laser", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(200),
      receivedTimestampNs: Int64.ofInt(220),
      sourceClockId: "camera-boot",
      receivedClockId: "host-clock"
    });
    final pallet = Pallet(palletDetection, 1.2, 0.8, 0.15);
    final dock = DockingTarget(Detection("dock-1", "dock", 0.9, Pose2(4.0, 0.0, 0.0), "laser", {
      sourceSequence: Int64.ofInt(2),
      sourceTimestampNs: Int64.ofInt(210),
      receivedTimestampNs: Int64.ofInt(230),
      sourceClockId: "camera-boot",
      receivedClockId: "host-clock"
    }),
      Pose2(3.0, 0.0, 0.0));
    final semantic = PerceptionSnapshot([palletDetection], [], [pallet], [dock]);
    check(semantic.pallets()[0].lengthMeters == 1.2 && semantic.dockingTargets()[0].approachPose.x == 3.0,
      "perception values represent pallet and docking targets");
    var sceneTruth:PerceptionSnapshot = semantic;
    final truthPerception = GroundTruthPerception(() -> sceneTruth);
    final truthObservation = truthPerception.observe([]);
    check(truthObservation.pallets()[0].detection.id == "pallet-1"
      && truthObservation.dockingTargets()[0].detection.id == "dock-1",
      "ground-truth perception supplies semantic scene values through the perception API");
    final framedTruth = FrameAwarePerception(truthPerception,
      FixedLocalization(mapEstimate), perceptionFrames).observe([]);
    final framedPallet = framedTruth.pallets()[0];
    final framedDock = framedTruth.dockingTargets()[0];
    check(framedPallet.detection.frameId == "map"
      && Math.abs(framedPallet.detection.pose.x - 3.0) < 1e-9 && framedDock.detection.frameId == "map"
      && Math.abs(framedDock.approachPose.x - 2.0) < 1e-9 && Math.abs(framedDock.approachPose.y - 2.2) < 1e-9,
      "frame-aware perception transforms pallet poses and docking approach poses");
    final invalidEstimate = FixedLocalization(LocalizationState(Int64.ofInt(5), Pose2(), "map", "base",
      PoseCovariance2.zero(), Invalid, {
        sourceTimestampNs: Int64.ofInt(150),
        receivedTimestampNs: Int64.ofInt(160),
        sourceClockId: "robot-boot",
        receivedClockId: "host-clock"
      }));
    throws(() -> FrameAwarePerception(perception, invalidEstimate, perceptionFrames).observe([lidar]),
      "frame-aware perception refuses to project detections from invalid localization");
    throws(() -> FrameAwarePerception(perception,
      FixedLocalization(mapEstimate), FrameTree2())
      .observe([SensorFrame("unframed-lidar", "lidar", "unconnected-laser", Int64.ofInt(10), Int64.ofInt(160), [1.0], {
        receivedTimestampNs: Int64.ofInt(170),
        linkId: "base-link",
        sourceClockId: "robot-boot",
        receivedClockId: "host-clock"
      })]),
      "frame-aware perception refuses disconnected sensor frames");
    final tiltedModel = RobotModel("tilted-sensor");
    final tiltedBase = tiltedModel.addLink(Link("base", "base"));
    final tiltedMount = tiltedModel.addFrame(Frame("tilted laser", tiltedBase, "tilted-laser"));
    tiltedMount.rotation = [Math.sin(0.1), 0.0, 0.0, Math.cos(0.1)];
    throws(() -> FrameTree2.fromRobotModel(tiltedModel, "base"),
      "planar frame tree rejects authored sensor mounts with roll or pitch");
    sceneTruth = PerceptionSnapshot([], [obstacles[0]], [], []);
    check(truthPerception.observe([lidar]).obstacles()[0].detection.id == obstacles[0].detection.id
      && truthPerception.observe([]).pallets().length == 0,
      "ground-truth perception reads current scene truth independently of sensor frames");

    final envelope = StoppingEnvelope(2.0, 0.5, 2.0);
    check(Math.abs(envelope.distanceMeters - 2.0) < 1e-9,
      "stopping envelope includes reaction distance and braking distance");
    final restrictions:Array<SafetyRestriction> = [SpeedLimited(0.4), StopRequired("aisle blocked")];
    final safety = SafetyState(SafetyPhase.Restricted,
      0.4,
      envelope,
      restrictions,
      {
        sourceTimestampNs: Int64.ofInt(300),
        receivedTimestampNs: Int64.ofInt(320),
        sourceClockId: "robot-boot",
        receivedClockId: "host-clock"
      });
    restrictions.pop();
    equal(safety.restrictions().length, 2, "safety state owns active restrictions");
    check(safety.speedLimitMetersPerSecond == 0.4 && safety.stoppingEnvelope.distanceMeters == 2.0,
      "safety state exposes current speed limit and stopping envelope");
    throws(() -> StoppingEnvelope(1.0, 0.0, 0.0), "stopping envelope requires positive deceleration");

    final battery = BatteryState("traction-pack", {
      chargeFraction: 0.75,
      voltageVolts: 48.0,
      currentAmps: 12.0,
      temperatureCelsius: 31.0,
      remainingEnergyWattHours: 720.0
    }, {
      sourceTimestampNs: Int64.ofInt(400),
      receivedTimestampNs: Int64.ofInt(420),
      sourceClockId: "battery-boot",
      receivedClockId: "host-clock"
    });
    check(battery.chargeFraction == 0.75 && battery.currentAmps > 0.0 && battery.remainingEnergyWattHours == 720.0,
      "battery state exposes charge, electrical state, and remaining energy");
    throws(() -> BatteryState("bad-pack", {
      chargeFraction: 1.1,
      voltageVolts: 48.0,
      currentAmps: 0.0,
      temperatureCelsius: 20.0
    }, {
      sourceTimestampNs: Int64.ofInt(0),
      receivedTimestampNs: Int64.ofInt(0),
      sourceClockId: "battery",
      receivedClockId: "host"
    }),
      "battery state rejects invalid charge fractions");
  }

  static function testLoadSafetyPolicy():Void {
    final robot = FakeRobot("load-safety") {
      jointNames = ["left-wheel", "right-wheel", "lift"],
      positions = [0.0, 0.0, 0.0],
      velocities = [0.0, 0.0, 0.0],
      efforts = [0.0, 0.0, 0.0]
    };
    final base = MobileBase(robot,
      DifferentialDrive(0, 1, 0.1, 0.5),
      MotionLimits(1.0, 2.0, 2.0, 3.0),
      Footprint.rectangle(0.8, 0.6));
    final forks = Forks(robot,
      ForkConfig(ForkAxisConfig("lift", 0.0, 2.0), LoadLimits(1000.0, 600.0, 2.0)));
    final policy = LoadSafetyPolicy(base, forks, LoadSafetyConfiguration());
    final unknown = policy.state();
    check(unknown.phase == SafetyPhase.Restricted && base.motionLimits.maxLinearSpeed
      < base.nominalMotionLimits.maxLinearSpeed && switch unknown.restrictions()[0] {
        case LoadStateUnknown:
          true;
        case _:
          false;
      }, "Load safety applies conservative motion limits when load state is unknown");
    final unknownFootprint:Footprint = unknown.footprint ?? throw Exception("Missing unknown footprint");
    final baseFootprint:Footprint = base.footprint ?? throw Exception("Missing base footprint");
    check(unknownFootprint.radius > baseFootprint.radius,
      "Unknown load state expands the reported footprint by its configured margin");

    forks.setLoadState(LoadState.empty());
    var empty = policy.refresh();
    final emptyLimits:MotionLimits = empty.effectiveMotionLimits ?? throw Exception("Missing empty limits");
    check(empty.phase == SafetyPhase.Normal
      && base.motionLimits.maxLinearSpeed == base.nominalMotionLimits.maxLinearSpeed,
      "Confirmed empty forks restore nominal mobile limits");
    base.command(Twist2(0.8, 0.0), 1.0);
    empty = policy.refresh();

    final payload = Payload(500.0, 1.2, 0.8, 0.8, 0.6, 0.0, 0.4);
    forks.setLoadState(LoadState.carried(payload));
    final loaded = policy.refresh();
    final loadedLimits:MotionLimits = loaded.effectiveMotionLimits ?? throw Exception("Missing loaded limits");
    final loadedFootprint:Footprint = loaded.footprint ?? throw Exception("Missing loaded footprint");
    final vertices = loadedFootprint.vertices();
    var maxX = vertices[0].x;
    for (point in vertices) maxX = Math.max(maxX, point.x);
    check(loaded.phase == SafetyPhase.Restricted && loadedLimits.maxLinearSpeed < emptyLimits.maxLinearSpeed
      && loadedLimits.maxLinearAcceleration < emptyLimits.maxLinearAcceleration
      && loaded.stoppingEnvelope.distanceMeters > empty.stoppingEnvelope.distanceMeters && maxX >= 1.19,
      "Payload mass reduces driving limits and stopping margin while expanding the footprint");

    robot.positions[2] = 1.5;
    final raised = policy.refresh();
    final raisedLimits:MotionLimits = raised.effectiveMotionLimits ?? throw Exception("Missing raised limits");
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
    forks.setLoadState(LoadState.carried(Payload(1200.0, 1.0, 0.8, 0.8, 0.4)));
    final invalid = policy.refresh();
    check(invalid.phase == SafetyPhase.ProtectiveStop
      && base.safetyStopRequired && invalid.speedLimitMetersPerSecond == 0.0,
      "Load envelope violations latch a protective stop in the mobile view");
    throws(() -> base.command(Twist2(0.1, 0.0), 0.1),
      "MobileBase blocks new motion commands while its load policy requires a stop");
    forks.setLoadState(LoadState.empty());
    final recovered = policy.refresh();
    check(recovered.phase == SafetyPhase.Normal && !base.safetyStopRequired,
      "A valid refreshed load state clears the policy stop and restores nominal limits");
    base.command(Twist2(0.1, 0.0), 0.1);
  }

  static function testSimulatedMaterialHandlingScenario():Void {
    final modelDefinition = configuredForkliftModel();
    final model = modelDefinition.model;
    final modelProfile = modelDefinition.profile;
    final blueprint = RobotRuntimeCompiler.compile(model, modelProfile);
    final simulationHarness = SimulationHarness(0.02);

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("material-handling",
      runtime,
      model.name,
      [for (link in model.links) link.name],
      [for (joint in model.joints) joint.name]);
    final base = MobileBase.fromBlueprint(robot, blueprint);
    final forks = Forks.fromBlueprint(robot, blueprint);
    forks.setLoadState(LoadState.empty());
    final loadSafety = LoadSafetyPolicy(base, forks);
    final localization = SimulationTruthLocalization(simulation, 0, "map", "link/base");
    final navigation = Navigation(base, localization, 0.3, 0.45, 1.0);
    final plant = DifferentialDrivePlant(simulationHarness, 0, base);
    final runner = SkillRunner();
    var tick = 0;
    final timestep = 0.02;
    var latestSnapshot:RobotSnapshot = plant.step(Int64.ofInt(tick++));
    localization.update(latestSnapshot);
    loadSafety.refresh();
    final unloadedLimits = base.motionLimits;
    final grid = OccupancyGrid2(0.2, Pose2(-1.0, -2.0), 40, 20, "map", OccupancyCell.Free);
    final baseFootprint = base.footprint;
    if (baseFootprint == null) throw "Forklift model did not provide a base footprint";
    final unloadedCostmap = Costmap2(grid, baseFootprint.radius, true, 0.3, 1.5);
    final unloadedNavigator = Navigator(navigation, AStarPlanner(unloadedCostmap), unloadedCostmap);

    final dockApproach = Pose2(0.4, 0.0, 0.0);
    final palletPose = Pose2(1.4, 0.0, 0.0);
    final pickApproach = Pose2(0.9, 0.0, 0.0);
    final placeApproach = Pose2(2.7, 0.0, 0.0);
    final chargerPose = Pose2(3.4, 0.0, 0.0);
    final chargerApproach = Pose2(3.0, 0.0, 0.0);
    function detection(id:String, kind:String, pose:Pose2):Detection {
      return Detection(id, kind, 0.98, pose, "map", {
        sourceSequence: latestSnapshot.sourceSequence,
        sourceTimestampNs: latestSnapshot.sourceTimestampNs,
        receivedTimestampNs: latestSnapshot.receivedTimestampNs,
        sourceClockId: latestSnapshot.sourceClockId,
        receivedClockId: latestSnapshot.receivedClockId
      });
    }
    // Scene truth and a deterministic load sensor make pallet interaction
    // repeatable; chassis and fork actuation still advance through SimKit.
    final groundTruth = GroundTruthPerception(() -> {
      final palletDetection = detection("pallet-17", "pallet", palletPose);
      final dockDetection = detection("pallet-staging", "dock", palletPose);
      final chargerDetection = detection("charger-1", "charger", chargerPose);
      return PerceptionSnapshot([],
        [],
        [Pallet(palletDetection, 1.2, 0.8, 0.15)],
        [DockingTarget(dockDetection, dockApproach), DockingTarget(chargerDetection, chargerApproach)]);
    });
    final scene = groundTruth.observe(latestSnapshot.sensors.toArray());
    check(scene.dockingTargets().length == 2 && scene.pallets().length == 1,
      "simulated scene supplies pallet and charger detections");
    final observeNavigation:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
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
        final snapshot = plant.step(Int64.ofInt(tick++));
        latestSnapshot = snapshot;
        observationHook(snapshot);
        loadSafety.refresh();
        status = runner.update(snapshot, timestep);
        controlHook();
        steps++;
      }
      return status;
    }

    final dock = Dock(unloadedNavigator, scene.dockingTargets()[0], observeNavigation);
    check((switch (runSkill(dock)) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null,
      "SkillRunner docks at the pallet staging pose in simulation");

    final payload = Payload(500.0, 1.2, 0.8, 0.15, 0.6, 0.0, 0.35);
    final pickScene = groundTruth.observe(latestSnapshot.sensors.toArray());
    final pallet = pickScene.pallets()[0];
    final pick = PickPallet(unloadedNavigator, observeNavigation, forks, pallet, payload, {
      approachPose: pickApproach,
      liftHeightMeters: 0.5,
      tiltRadians: 0.1,
      spreadMeters: 0.45,
      positionTolerance: 0.06,
      headingTolerance: 0.1
    });
    observationHook = _ -> {
      if (runner.activeSkill() == pick && forks.loadState.payload == payload && !forks.loadState.secured
        && forks.state().lift.position >= 0.49) {
        forks.setLoadState(LoadState.carried(payload));
      }
    };
    final pickStatus = runSkill(pick);
    observationHook = _ -> {};
    check((switch (pickStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null && forks.loadState.secured
      && forks.loadState.payload == payload && Math.abs(forks.state().lift.position - 0.5) < 1e-6,
      "SkillRunner picks and secures the pallet after simulated fork actuation");

    final loadedState = loadSafety.refresh();
    final loadedLimits = base.motionLimits;
    final loadedFootprint = loadedState.footprint;
    if (loadedFootprint == null) throw "Forklift load policy did not provide both robot footprints";
    check(loadedState.phase == SafetyPhase.Restricted && loadedLimits.maxLinearSpeed < unloadedLimits.maxLinearSpeed
      && loadedLimits.maxLinearAcceleration < unloadedLimits.maxLinearAcceleration
      && loadedFootprint.radius > baseFootprint.radius,
      "confirmed pallet load lowers driving limits and expands the planning footprint");

    final costmap = Costmap2(grid, loadedFootprint.radius, true, 0.3, 1.5);
    final planner = AStarPlanner(costmap);
    final loadedNavigator = Navigator(navigation, planner, costmap);
    final loadedGoalPose = Pose2(2.4, 0.0, 0.0);
    final loadedGoal = GoTo(loadedNavigator,
      NavigationGoal(loadedGoalPose, "map", 0.12, 0.12), observeNavigation);
    var maxLoadedCommand = 0.0;
    controlHook = () -> {
      maxLoadedCommand = Math.max(maxLoadedCommand, Math.abs(base.currentCommand().linear));
    };
    final loadedStatus = runSkill(loadedGoal);
    controlHook = () -> {};
    final loadedEstimate = localization.state();
    check((switch (loadedStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    })
      && runner.result() != null && maxLoadedCommand > 0.05 && maxLoadedCommand <= loadedLimits.maxLinearSpeed + 1e-9
      && loadedEstimate != null && Math.abs(loadedEstimate.pose.x - loadedGoalPose.x) <= 0.14,
      "goal-level GoTo reaches the delivery area within load-reduced speed limits");

    final place = PlacePallet(loadedNavigator, observeNavigation, forks, payload, {
      approachPose: placeApproach,
      liftHeightMeters: 0.0,
      tiltRadians: 0.0,
      spreadMeters: 0.45,
      positionTolerance: 0.06,
      headingTolerance: 0.1
    });
    observationHook = _ -> {
      if (runner.activeSkill() == place
        && forks.loadState.secured && forks.state().lift.position <= 0.01) {
        forks.setLoadState(LoadState.empty());
      }
    };
    final placeStatus = runSkill(place);
    check((switch (placeStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && runner.result() != null
      && forks.loadState.observed && !forks.loadState.secured && forks.loadState.payload == null,
      "SkillRunner places the pallet after simulated release confirmation");
    loadSafety.refresh();
    check(base.motionLimits.maxLinearSpeed == unloadedLimits.maxLinearSpeed && !base.safetyStopRequired,
      "confirmed pallet release restores the unloaded motion limits");

    final chargingScene = groundTruth.observe(latestSnapshot.sensors.toArray());
    final chargerTarget = chargingScene.dockingTargets()[1];
    final power = FakePower();
    power.battery = BatteryState("traction-pack", {
      chargeFraction: 0.3,
      voltageVolts: 48.0,
      currentAmps: 10.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: latestSnapshot.sourceTimestampNs,
      receivedTimestampNs: latestSnapshot.receivedTimestampNs,
      sourceClockId: latestSnapshot.sourceClockId,
      receivedClockId: latestSnapshot.receivedClockId
    });
    final charge = Charge(loadedNavigator, chargerTarget, power, 0.8, observeNavigation);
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
    power.battery = BatteryState("traction-pack", {
      chargeFraction: 0.85,
      voltageVolts: 48.0,
      currentAmps: -4.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: latestSnapshot.sourceTimestampNs,
      receivedTimestampNs: latestSnapshot.receivedTimestampNs,
      sourceClockId: latestSnapshot.sourceClockId,
      receivedClockId: latestSnapshot.receivedClockId
    });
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
    final modelDefinition = configuredForkliftModel();
    final model = modelDefinition.model;
    final modelProfile = modelDefinition.profile;
    final blueprint = RobotRuntimeCompiler.compile(model, modelProfile);
    final linkNames = [for (link in model.links) link.name];
    final jointNames = [for (joint in model.joints) joint.name];
    final simulationHarness = SimulationHarness(0.01);

    final simulation = simulationHarness.simulation;
    final recordingPath = '/tmp/robotkit-${std.process.Environment.id()}-forklift-skills.mcap';
    final writer = McapRobotRecording(recordingPath, 4 * 1024 * 1024);
    final sourceRobot = SimulatedRobot("forklift",
      simulation.addRobot(blueprint),
      "simulated forklift",
      linkNames,
      jointNames);
    final simulatedRobot = RecordingRobot(sourceRobot, writer);
    final base = MobileBase.fromRobot(simulatedRobot, model, modelProfile);
    final localization = WheelOdometryLocalization(base);
    final navigation = Navigation(base, localization, 0.2, 0.2, 0.8);
    final liveFootprint = base.footprint;
    if (liveFootprint == null) throw "Forklift model did not provide a footprint";
    final liveGrid = OccupancyGrid2(0.1, Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    final liveCostmap = Costmap2(liveGrid, liveFootprint.radius);
    final liveNavigator = Navigator(navigation, AStarPlanner(liveCostmap), liveCostmap);
    final observeLive:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      localization.update(snapshot);
      return PerceptionSnapshot();
    };
    final forks = Forks.fromRobot(simulatedRobot, model, modelProfile);
    simulationHarness.step(Int64.ofInt(1));
    final configuredScan = materia.robot.core.ImmutableSensorArray(sourceRobot.streams().latestFrames());
    check(configuredScan.length == 1
      && configuredScan.get(0).sensorId == "sensor/front-lidar" && configuredScan.get(0).frameId == "frame/front-lidar"
      && configuredScan.get(0).linkId == "link/base" && configuredScan.get(0).mountPosition.get(0) == 0.35,
      "authored sensor frame and mount reach the simulated forklift observation");
    final path = Path([Pose2(0.0, 0.0, 0.0), Pose2(0.18, 0.0, 0.0)], "odom");
    final pathSkill = FollowPath(navigation, path, NavigationGoal(path.goal(), "odom", 0.02, 0.1));
    final skillRunner = SkillRunner();
    var liveStatus = skillRunner.start(pathSkill);
    check((switch (liveStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && skillRunner.activeSkill() == pathSkill,
      "SkillRunner starts one robot-local skill and exposes it as active");
    final conflictingSkill = FollowPath(navigation, path);
    throws(() -> skillRunner.start(conflictingSkill), "SkillRunner rejects a second skill while one is running");
    var ticks = 0;
    while (switch liveStatus {
      case Running:
        true;
      case _:
        false;
    }
      && ticks < 300) {
      final observation = simulatedRobot.snapshot();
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
    final liveEstimate = localization.state();
    final liveEstimateValue:LocalizationState = liveEstimate
      ?? throw Exception("Missing live estimate");
    final cancelPose = Pose2(liveEstimateValue.pose.x + 1.0, liveEstimateValue.pose.y, liveEstimateValue.pose.yaw);
    final cancelPath = Path([liveEstimateValue.pose, cancelPose], "odom");
    final cancelledSkill = FollowPath(navigation, cancelPath);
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
      final estimate:LocalizationState = localization.state()
        ?? throw Exception("Missing estimate");
      return estimate.pose;
    }
    function distance(a:Pose2, b:Pose2):Float return Math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));

    final dockStart = livePose();
    final dockPose = Pose2(dockStart.x + 0.3, dockStart.y, dockStart.yaw);
    final dockDetection = Detection("charger-dock", "dock", 0.95, dockPose, "odom", {
      sourceSequence: liveSnapshot.sourceSequence,
      sourceTimestampNs: liveSnapshot.sourceTimestampNs,
      receivedTimestampNs: liveSnapshot.receivedTimestampNs,
      sourceClockId: liveSnapshot.sourceClockId,
      receivedClockId: liveSnapshot.receivedClockId
    });
    final dock = Dock(liveNavigator, DockingTarget(dockDetection, dockPose), observeLive);
    final dockStatus = runLive(skillRunner.start(dock),
      snapshot -> skillRunner.update(snapshot, 0.01),
      () -> false);
    final dockEnd = livePose();
    check((switch (dockStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && skillRunner.activeSkill() == null && distance(dockEnd,
      dockStart) > 0.2 && distance(dockEnd,
      dockPose) <= 0.06,
      'SkillRunner runs Dock and drives the forklift to its approach (status ${dockStatus}, pose ${dockEnd.x},${dockEnd.y})');

    final pickStart = livePose();
    final pickPose = Pose2(pickStart.x + 0.3, pickStart.y, pickStart.yaw);
    liveSnapshot = simulatedRobot.snapshot();
    final palletDetection = Detection("pallet-17", "pallet", 0.98, Pose2(pickPose.x + 0.5, pickPose.y, pickPose.yaw),
      "odom", {
        sourceSequence: liveSnapshot.sourceSequence,
        sourceTimestampNs: liveSnapshot.sourceTimestampNs,
        receivedTimestampNs: liveSnapshot.receivedTimestampNs,
        sourceClockId: liveSnapshot.sourceClockId,
        receivedClockId: liveSnapshot.receivedClockId
      });
    final pallet = Pallet(palletDetection, 1.2, 0.8, 0.15);
    final payload = Payload(500.0, 1.2, 0.8, 0.15, 0.6, 0.0, 0.35);
    final pick = PickPallet(liveNavigator, observeLive, forks, pallet, payload, {
      approachPose: pickPose,
      liftHeightMeters: 0.5,
      tiltRadians: 0.1,
      spreadMeters: 0.45,
      positionTolerance: 0.05,
      headingTolerance: 0.1
    });
    pick.start();
    var pickStatus = runLive(pick.status(), snapshot -> pick.update(snapshot, 0.01), liveApproachReached);
    final pickEnd = livePose();
    check((switch (pickStatus) {
      case SkillStatus.Running: true;
      default: false;
    }) && forks.loadState.payload == payload && !forks.loadState.secured && distance(pickEnd,
      pickStart) > 0.2 && distance(pickEnd,
      pickPose) <= 0.06,
      "PickPallet drives to its approach and then commands its simulated fork mechanism");
    simulationHarness.step(nextLiveTimestamp());
    final forkObservation = forks.state();
    final observedTilt = forkObservation.tilt;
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

    final travelStart = localization.state();
    final travelStartValue:LocalizationState = travelStart
      ?? throw Exception("Missing travel start");
    final travelPose = Pose2(travelStartValue.pose.x + 0.12, travelStartValue.pose.y, travelStartValue.pose.yaw);
    final travelPath = Path([travelStartValue.pose, travelPose], "odom");
    final travel = FollowPath(navigation, travelPath, NavigationGoal(travelPose, "odom", 0.02, 0.1));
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
      final observation = simulatedRobot.snapshot();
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

    final placeStart = livePose();
    final placePose = Pose2(placeStart.x + 0.3, placeStart.y, placeStart.yaw);
    final place = PlacePallet(liveNavigator, observeLive, forks, payload, {
      approachPose: placePose,
      liftHeightMeters: 0.0,
      tiltRadians: 0.0,
      spreadMeters: 0.35
    });
    place.start();
    var placeStatus = runLive(place.status(),
      snapshot -> place.update(snapshot, 0.01),
      liveApproachReached);
    final placeEnd = livePose();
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

    final chargeStart = livePose();
    final chargePose = Pose2(chargeStart.x + 0.3, chargeStart.y, chargeStart.yaw);
    liveSnapshot = simulatedRobot.snapshot();
    final chargeDetection = Detection("charger-1", "charger", 0.95, chargePose, "odom", {
      sourceSequence: liveSnapshot.sourceSequence,
      sourceTimestampNs: liveSnapshot.sourceTimestampNs,
      receivedTimestampNs: liveSnapshot.receivedTimestampNs,
      sourceClockId: liveSnapshot.sourceClockId,
      receivedClockId: liveSnapshot.receivedClockId
    });
    final livePower = FakePower();
    livePower.battery = BatteryState("traction-pack", {
      chargeFraction: 0.6,
      voltageVolts: 48.0,
      currentAmps: -4.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: liveSnapshot.sourceTimestampNs,
      receivedTimestampNs: liveSnapshot.receivedTimestampNs,
      sourceClockId: liveSnapshot.sourceClockId,
      receivedClockId: liveSnapshot.receivedClockId
    });
    final charge = Charge(liveNavigator, DockingTarget(chargeDetection, chargePose), livePower, 0.8, observeLive);
    charge.start();
    final chargeStatus = runLive(charge.status(),
      snapshot -> charge.update(snapshot, 0.01),
      liveApproachReached);
    final chargeEnd = livePose();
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
    livePower.battery = BatteryState("traction-pack", {
      chargeFraction: 0.85,
      voltageVolts: 48.0,
      currentAmps: -4.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: liveSnapshot.sourceTimestampNs,
      receivedTimestampNs: liveSnapshot.receivedTimestampNs,
      sourceClockId: liveSnapshot.sourceClockId,
      receivedClockId: liveSnapshot.receivedClockId
    });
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
    final recording = McapRecordingReader.load(recordingPath);
    check(recording.commands.length > 3 && recording.snapshots.length > 3,
      "MCAP stores forklift target batches and the observation stream");

    final replayDescription = RobotDescription("forklift", "recorded forklift", linkNames, jointNames);
    final replayCapabilities = RobotCapabilities("forklift",
      5,
      [
        materia.robot.core.JointTargetMode.Position,
        materia.robot.core.JointTargetMode.Velocity,
        materia.robot.core.JointTargetMode.Effort
      ],
      materia.robot.core.ExecutionCapabilities.unavailable(),
      materia.robot.core.TimingCapabilities(false, false, materia.trajectory.validation.ValidationGuarantee.Unchecked));

    final goalReplay = ReplayRobot("forklift", recording, replayDescription, replayCapabilities);
    final goalReplayBase = MobileBase.fromBlueprint(goalReplay, blueprint);
    final goalReplayLocalization = WheelOdometryLocalization(goalReplayBase);
    final goalReplayNavigation = Navigation(goalReplayBase, goalReplayLocalization, 0.2, 0.2, 0.8);
    final goalReplayGrid = OccupancyGrid2(0.1, Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    final goalReplayCostmap = Costmap2(goalReplayGrid, 0.25);
    final goalReplayNavigator = Navigator(goalReplayNavigation,
      AStarPlanner(goalReplayCostmap),
      goalReplayCostmap);
    goalReplayLocalization.update(goalReplay.snapshot());
    final goalReplaySkill = GoTo(goalReplayNavigator,
      NavigationGoal(path.goal(), "odom", 0.02, 0.1), snapshot -> {
        goalReplayLocalization.update(snapshot);
        return PerceptionSnapshot();
      });
    final goalReplayRunner = SkillRunner();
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

    final replay = ReplayRobot("forklift", recording, replayDescription, replayCapabilities);
    final replayBase = MobileBase.fromBlueprint(replay, blueprint);
    final replayLocalization = WheelOdometryLocalization(replayBase);
    final replayNavigation = Navigation(replayBase, replayLocalization, 0.2, 0.2, 0.8);
    final replayFootprint = replayBase.footprint;
    if (replayFootprint == null) throw "Recorded forklift model did not provide a footprint";
    final replayGrid = OccupancyGrid2(0.1, Pose2(-5.0, -5.0), 100, 100, "odom", OccupancyCell.Free);
    final replayCostmap = Costmap2(replayGrid, replayFootprint.radius);
    final replayNavigator = Navigator(replayNavigation, AStarPlanner(replayCostmap), replayCostmap);
    final observeReplay:(RobotSnapshot) -> PerceptionSnapshot = snapshot -> {
      replayLocalization.update(snapshot);
      return PerceptionSnapshot();
    };
    final replayFollowPath = FollowPath(replayNavigation, path, NavigationGoal(path.goal(), "odom", 0.02, 0.1));
    final replaySkillRunner = SkillRunner();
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
      final estimate:LocalizationState = replayLocalization.state()
        ?? throw Exception("Missing estimate");
      return estimate.pose;
    }
    var replaySnapshot = replay.snapshot();
    final replayDockStart = replayPose();
    final replayDockPose = Pose2(replayDockStart.x + 0.3, replayDockStart.y, replayDockStart.yaw);
    final replayDockDetection = Detection("charger-dock", "dock", 0.95, replayDockPose, "odom", {
      sourceSequence: replaySnapshot.sourceSequence,
      sourceTimestampNs: replaySnapshot.sourceTimestampNs,
      receivedTimestampNs: replaySnapshot.receivedTimestampNs,
      sourceClockId: replaySnapshot.sourceClockId,
      receivedClockId: replaySnapshot.receivedClockId
    });
    final replayDock = Dock(replayNavigator, DockingTarget(replayDockDetection, replayDockPose), observeReplay);
    final replayDockStatus = runReplay(replaySkillRunner.start(replayDock),
      snapshot -> replaySkillRunner.update(snapshot, 0.01),
      () -> false);
    check((switch (replayDockStatus) {
      case SkillStatus.Succeeded: true;
      default: false;
    }) && replaySkillRunner.activeSkill() == null && distance(replayPose(),
      dockEnd) < 1e-9,
      "SkillRunner reproduces the recorded Dock approach through ReplayRobot");
    final replayForks = Forks.fromBlueprint(replay, blueprint);
    final replayPickStart = replayPose();
    final replayPickPose = Pose2(replayPickStart.x + 0.3, replayPickStart.y, replayPickStart.yaw);
    replaySnapshot = replay.snapshot();
    final replayPallet = Pallet(Detection("pallet-17", "pallet", 0.98,
      Pose2(replayPickPose.x + 0.5, replayPickPose.y, replayPickPose.yaw), "odom", {
        sourceSequence: replaySnapshot.sourceSequence,
        sourceTimestampNs: replaySnapshot.sourceTimestampNs,
        receivedTimestampNs: replaySnapshot.receivedTimestampNs,
        sourceClockId: replaySnapshot.sourceClockId,
        receivedClockId: replaySnapshot.receivedClockId
      }),
      1.2,
      0.8,
      0.15);
    final replayPick = PickPallet(replayNavigator, observeReplay, replayForks, replayPallet, payload, {
      approachPose: replayPickPose,
      liftHeightMeters: 0.5,
      tiltRadians: 0.1,
      spreadMeters: 0.45,
      positionTolerance: 0.05,
      headingTolerance: 0.1
    });
    replayPick.start();
    final replayPickStatus = runReplay(replayPick.status(),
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

    final replayTravelStart = replayLocalization.state();
    final replayTravelStartValue:LocalizationState = replayTravelStart
      ?? throw Exception("Missing replay travel start");
    final replayTravelPose = Pose2(travelPose.x, travelPose.y, travelPose.yaw);
    final replayTravelPath = Path([replayTravelStartValue.pose, replayTravelPose], "odom");
    final replayTravel = FollowPath(replayNavigation,
      replayTravelPath,
      NavigationGoal(replayTravelPose, "odom", 0.02, 0.1));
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
    final replayPlaceStart = replayPose();
    final replayPlacePose = Pose2(replayPlaceStart.x + 0.3, replayPlaceStart.y, replayPlaceStart.yaw);
    final replayPlace = PlacePallet(replayNavigator, observeReplay, replayForks, payload, {
      approachPose: replayPlacePose,
      liftHeightMeters: 0.0,
      tiltRadians: 0.0,
      spreadMeters: 0.35
    });
    replayPlace.start();
    final replayPlaceStatus = runReplay(replayPlace.status(),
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

    final replayChargeStart = replayPose();
    final replayChargePose = Pose2(replayChargeStart.x + 0.3, replayChargeStart.y, replayChargeStart.yaw);
    replaySnapshot = replay.snapshot();
    final replayChargeDetection = Detection("charger-1", "charger", 0.95, replayChargePose, "odom", {
      sourceSequence: replaySnapshot.sourceSequence,
      sourceTimestampNs: replaySnapshot.sourceTimestampNs,
      receivedTimestampNs: replaySnapshot.receivedTimestampNs,
      sourceClockId: replaySnapshot.sourceClockId,
      receivedClockId: replaySnapshot.receivedClockId
    });
    final replayPower = FakePower();
    replayPower.battery = BatteryState("traction-pack", {
      chargeFraction: 0.6,
      voltageVolts: 48.0,
      currentAmps: -4.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: replaySnapshot.sourceTimestampNs,
      receivedTimestampNs: replaySnapshot.receivedTimestampNs,
      sourceClockId: replaySnapshot.sourceClockId,
      receivedClockId: replaySnapshot.receivedClockId
    });
    final replayCharge = Charge(replayNavigator,
      DockingTarget(replayChargeDetection, replayChargePose),
      replayPower,
      0.8,
      observeReplay);
    replayCharge.start();
    final replayChargeStatus = runReplay(replayCharge.status(),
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
    replayPower.battery = BatteryState("traction-pack", {
      chargeFraction: 0.85,
      voltageVolts: 48.0,
      currentAmps: -4.0,
      temperatureCelsius: 25.0
    }, {
      sourceTimestampNs: replaySnapshot.sourceTimestampNs,
      receivedTimestampNs: replaySnapshot.receivedTimestampNs,
      sourceClockId: replaySnapshot.sourceClockId,
      receivedClockId: replaySnapshot.receivedClockId
    });
    check(switch replayCharge.update(replaySnapshot, 0.01) {
      case Succeeded:
        true;
      case _:
        false;
    }, "Charge completes deterministically against ReplayRobot");
    final generated = replay.generatedCommands.commands;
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
                  final sourceTarget = sourceTargets[targetIndex];
                  final replayTarget = replayTargets[targetIndex];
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
      final start = firstMismatch > 2 ? firstMismatch - 2 : 0;
      final end = Math.min(firstMismatch + 3, Math.max(recording.commands.length, generated.length)).toInt();
      for (commandIndex in start...end) {
        final liveCommand = commandIndex
          < recording.commands.length ? commandSummary(recording.commands[commandIndex]) : "<missing>";
        final replayCommand = commandIndex < generated.length ? commandSummary(generated[commandIndex]) : "<missing>";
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
