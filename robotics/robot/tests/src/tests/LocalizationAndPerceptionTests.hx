package tests;

import materia.robot.autonomy.mobile.DifferentialDrive;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.localization.FrameTransform2;
import materia.robot.localization.FrameTree2;
import materia.robot.localization.GnssPoseLocalization;
import materia.robot.localization.LocalizationQuality;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.PoseCovariance2;
import materia.robot.localization.PoseFusionLocalization;
import materia.robot.localization.PoseFusionOptions;
import materia.robot.localization.WheelImuLocalization;
import materia.robot.localization.WheelOdometryLocalization;
import materia.robot.mobile.MotionLimits;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.model.Sensor;
import materia.robot.navigation.Costmap2;
import materia.robot.navigation.OccupancyCell;
import materia.robot.navigation.OccupancyGrid2;
import materia.robot.perception.DepthCameraObstaclePerception;
import materia.robot.perception.Detection;
import materia.robot.perception.FiducialMarkerObservation;
import materia.robot.perception.FiducialPerception;
import materia.robot.perception.FiducialTargetConfig;
import materia.robot.perception.FrameAwarePerception;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.perception.Obstacle;
import materia.robot.perception.PinholeCameraIntrinsics;
import materia.robot.perception.PointCloudObstaclePerception;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.simulation.SimulationTruthLocalization;
import materia.robot.streams.CameraImage;
import materia.spatial.Pose2;
import materia.spatial.Transform3;
import std.Int64;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.FixedLocalization;
import tests.RobotWorldTestSupport.PortFiducialDetector;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

class LocalizationAndPerceptionTests {
  public static function run():Int {
    return runSuite(() -> {
      testLocalization();
      testWheelImuLocalization();
      testGnssLocalization();
      testDepthObstaclePerception();
      testFiducialPerception();
      testSensedShapes();
    });
  }

  static function testLocalization():Void {
    final robot = FakeRobot("localized-base");
    robot.positions = [0.0, 0.0];
    final base = MobileBase(robot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final localization = WheelOdometryLocalization(base);
    function observation(sequence:Int,
        timestamp:Int, left:Float, right:Float,
        sourceClock:String):RobotSnapshot return RobotSnapshot("localized-base", Int64.ofInt(sequence),
      Int64.ofInt(timestamp), {
        positions: [left, right],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(timestamp + 10),
        sensors: [],
        sourceClockId: sourceClock,
        receivedClockId: "host-clock"
      });

    final initial = localization.update(observation(1, 100, 0.0, 0.0, "boot-A"));
    equal(initial.referenceFrame, "odom", "wheel localization labels its reference frame");
    equal(initial.bodyFrame, "base", "wheel localization labels its body frame");
    equal(initial.sourceClockId, "boot-A", "localization preserves source clock identity");
    equal(initial.receivedClockId, "host-clock", "localization preserves receive clock identity");
    final moved = localization.update(observation(2, 200, 1.0, 1.0, "boot-A"));
    check(Math.abs(moved.pose.x - 0.1) < 1e-9 && moved.covariance.xx > 0.0 && moved.covariance.yawYaw == 0.0,
      "wheel localization integrates pose and accumulates covariance");
    check(switch moved.quality {
      case Degraded:
        true;
      case _:
        false;
    }, "wheel odometry marks its estimate degraded");
    final afterReset = localization.update(observation(1, 1, 4.0, 4.0, "boot-B"));
    check(Math.abs(afterReset.pose.x - moved.pose.x) < 1e-9,
      "wheel localization avoids a pose jump across source clock changes");
    localization.update(observation(2, 2, 4.5, 4.5, "boot-B"));
    check(localization.state() != null, "localization retains its latest immutable state");
    localization.reset();
    equal(localization.state(), null, "localization reset clears its published state");
    final rebaseSnapshot = observation(3, 300, 4.5, 4.5, "boot-B");
    final rebaseObservation = LocalizationState(Int64.ofInt(3), Pose2(2.0, -1.0, 0.25), "odom", "base",
      PoseCovariance2(0.04, 0.01, 0.002, 0.09, 0.003, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(300),
        receivedTimestampNs: Int64.ofInt(310),
        sourceClockId: "map-clock",
        receivedClockId: "host-clock"
      });
    final rebased = localization.rebase(rebaseObservation, rebaseSnapshot);
    check(Math.abs(rebased.pose.x - 2.0) < 1e-9
      && Math.abs(rebased.pose.y + 1.0) < 1e-9 && Math.abs(rebased.pose.yaw - 0.25) < 1e-9
      && rebased.covariance.xx == 0.04 && rebased.covariance.xy == 0.01 && rebased.covariance.xYaw == 0.002
      && rebased.covariance.yy == 0.09 && rebased.covariance.yYaw == 0.003 && rebased.covariance.yawYaw == 0.01,
      "wheel localization rebase seeds pose and preserves full localization covariance");
    throws(() -> localization.rebase(rebaseObservation, observation(4, 400, 4.5, 4.5, "boot-B")),
      "wheel localization rebase rejects an observation from another snapshot");
    throws(() -> PoseCovariance2(-1.0), "pose covariance rejects negative variances");

    final frames = FrameTree2();
    frames.add(FrameTransform2("map", "facility", Pose2(5.0, 0.0, 0.0)));
    frames.add(FrameTransform2("base", "imu", Pose2(0.2, 0.0, 0.0)));
    check(Math.abs(frames.lookup("map",
      "facility").x - 5.0) < 1e-9 && Math.abs(frames.lookup("imu", "base").x + 0.2) < 1e-9,
      "Frame tree lookups preserve target/source transform direction");
    final cyclicFrames = FrameTree2();
    cyclicFrames.add(FrameTransform2("map", "odom", Pose2()));
    cyclicFrames.add(FrameTransform2("odom", "base", Pose2()));
    throws(() -> cyclicFrames.add(FrameTransform2("base", "map", Pose2())),
      "Frame tree rejects cyclic parent relationships");

    final fusionRobot = FakeRobot("fused-base");
    fusionRobot.positions = [0.0, 0.0];
    final fusionBase = MobileBase(fusionRobot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final wheelSource = WheelOdometryLocalization(fusionBase);
    final fusion = PoseFusionLocalization(wheelSource,
      frames,
      "map",
      "base",
      PoseFusionOptions(0.00000002, 0.00000005, 2.0, 0.5, 0.25, 0.1, 0.05));
    final fusedInput = RobotSnapshot("fused-base", Int64.ofInt(1), Int64.ofInt(100), {
      positions: [0.0, 0.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(110),
      sensors: [],
      sourceClockId: "fused-clock",
      receivedClockId: "host-clock"
    });
    final unanchored = fusion.update(fusedInput);
    check(switch unanchored.quality {
      case Invalid:
        true;
      case _:
        false;
    }, "Pose fusion marks output invalid until frames are connected by an absolute pose");
    final externalPose = LocalizationState(Int64.ofInt(1), Pose2(0.3, 0.0, 0.0), "facility", "imu",
      PoseCovariance2(0.04, 0.0, 0.0, 0.04, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(100),
        receivedTimestampNs: Int64.ofInt(110),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      });
    final fused = fusion.fuse(externalPose);
    check(fused.referenceFrame == "map"
      && fused.bodyFrame == "base" && Math.abs(fused.pose.x - 5.1) < 1e-9 && switch fused.quality {
        case Good:
          true;
        case _:
          false;
      }, "Pose fusion transforms external sensor poses into the requested robot frame");
    final secondExternalPose = LocalizationState(Int64.ofInt(2), Pose2(0.5, 0.0, 0.0), "facility", "imu",
      PoseCovariance2(0.04, 0.0, 0.0, 0.04, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(120),
        receivedTimestampNs: Int64.ofInt(130),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      });
    final smoothed = fusion.fuse(secondExternalPose);
    check(Math.abs(smoothed.pose.x - 5.2) < 1e-9 && smoothed.covariance.xx < 0.04,
      "Pose fusion weights repeated absolute observations by covariance");
    final fusedMoved = fusion.update(RobotSnapshot("fused-base", Int64.ofInt(2), Int64.ofInt(200), {
      positions: [1.0, 1.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(210),
      sensors: [],
      sourceClockId: "fused-clock",
      receivedClockId: "host-clock"
    }));
    check(Math.abs(fusedMoved.pose.x - 5.3) < 1e-9,
      "Fused map pose continues to follow wheel odometry between absolute updates");
    check(switch fusedMoved.quality {
      case Degraded:
        true;
      case _:
        false;
    }
      && fusedMoved.covariance.xx > smoothed.covariance.xx,
      "absolute pose timeout degrades quality and grows uncertainty");

    final outOfOrder = fusion.fuse(LocalizationState(Int64.ofInt(1), Pose2(50.0, 0.0, 0.0), "map", "base",
      PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(110),
        receivedTimestampNs: Int64.ofInt(210),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      }));
    check(Math.abs(outOfOrder.pose.x - fusedMoved.pose.x) < 1e-9,
      "pose fusion rejects duplicate or out-of-order absolute measurements");

    final impossibleJump = fusion.fuse(LocalizationState(Int64.ofInt(3), Pose2(25.0, 0.0, 0.0), "map", "base",
      PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(220),
        receivedTimestampNs: Int64.ofInt(210),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      }));
    check(Math.abs(impossibleJump.pose.x - fusedMoved.pose.x) < 1e-9 && switch impossibleJump.quality {
      case Degraded:
        true;
      case _:
        false;
    }, "innovation gating rejects a large localization jump and degrades quality");

    final recovered = fusion.fuse(LocalizationState(Int64.ofInt(4), Pose2(5.9, 0.0, 0.0), "map", "base",
      PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(230),
        receivedTimestampNs: Int64.ofInt(210),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      }));
    check(Math.abs(recovered.pose.x - impossibleJump.pose.x) <= 0.25 && switch recovered.quality {
      case Good:
        true;
      case _:
        false;
    }, "valid absolute localization recovers through bounded pose corrections");

    final stale = fusion.fuse(LocalizationState(Int64.ofInt(5), Pose2(6.0, 0.0, 0.0), "map", "base",
      PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01), Good, {
        sourceTimestampNs: Int64.ofInt(240),
        receivedTimestampNs: Int64.ofInt(0),
        sourceClockId: "gps-clock",
        receivedClockId: "host-clock"
      }));
    check(Math.abs(stale.pose.x - recovered.pose.x) < 1e-9 && switch stale.quality {
      case Good:
        true;
      case _:
        false;
    }, "stale external localization is ignored without disturbing a fresh estimate");

    final blueprint = RobotRuntimeBlueprint(1, 0, 1);
    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    simulation.addRobot(blueprint);
    final yaw = Math.PI * 0.5;
    simulationHarness.teleportRobot(0, [2.0, 3.0, 0.0], [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)]);
    final truth = SimulationTruthLocalization(simulation, 0);
    final source = RobotSnapshot("truth", Int64.ofInt(5), Int64.ofInt(500),
      {positions: [], velocities: [], efforts: []}, 1, 0, {
        receivedTimestampNs: Int64.ofInt(700),
        sensors: [],
        sourceClockId: "simulation-clock",
        receivedClockId: "host-clock"
      });
    final trueState = truth.update(source);
    check(Math.abs(trueState.pose.x - 2.0) < 1e-9
      && Math.abs(trueState.pose.y - 3.0) < 1e-9 && Math.abs(trueState.pose.yaw - yaw) < 1e-8,
      "simulation truth localization projects a 3D simulation pose into Pose2");
    equal(trueState.referenceFrame, "map", "simulation truth uses an explicit map frame");
    check(switch trueState.quality {
      case Good:
        true;
      case _:
        false;
    }
      && trueState.covariance.xx == 0.0, "simulation truth publishes exact quality and zero truth covariance");
    throws(() -> truth.reset(Pose2(9.0, 9.0, 0.0)), "simulation truth cannot be reset to a fabricated pose");
    simulationHarness.dispose();
  }

  static function testWheelImuLocalization():Void {
    final robot = FakeRobot("wheel-imu");
    robot.positions = [0.0, 0.0];
    final base = MobileBase(robot, DifferentialDrive(0, 1, 0.1, 0.5), MotionLimits(1.0, 2.0));
    final localization = WheelImuLocalization(base, "imu", {
      referenceFrame: "odom",
      bodyFrame: "base",
      fusionWeight: 1.0,
      imuYawVariance: 0.01,
      maximumAgeNs: 200000000.0,
      sensorFrameId: "imu-frame"
    });
    function observation(sequence:Int,
        timestamp:Int,
        left:Float,
        right:Float,
        gyro:Float,
        frameId:String = "imu-frame",
        sampleTimestamp:Int = -1,
        sourceClock:String = "clock",
        receiveClock:String = "host"):RobotSnapshot {
      if (sampleTimestamp < 0) sampleTimestamp = timestamp;
      final sensor = SensorFrame("imu", "imu", frameId, Int64.ofInt(sequence), Int64.ofInt(sampleTimestamp), [
        0.0,
        0.0,
        gyro,
        0.0,
        0.0,
        9.81
      ], {
        receivedTimestampNs: Int64.ofInt(timestamp + 1),
        linkId: "base",
        sourceClockId: sourceClock,
        receivedClockId: receiveClock
      });
      return RobotSnapshot("wheel-imu", Int64.ofInt(sequence), Int64.ofInt(timestamp), {
        positions: [left, right],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(timestamp + 2),
        sensors: [sensor],
        sourceClockId: "clock",
        receivedClockId: "host"
      });
    }
    localization.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    final corrected = localization.update(observation(2, 100000100, 0.0, 1.0, 2.0, "imu-frame", -1, "clock", "host"));
    check(Math.abs(corrected.pose.yaw - 0.2) < 1e-8 && Math.abs(corrected.pose.x - 0.05) < 0.01,
      "IMU gyro rate corrects wheel heading while wheel travel supplies distance");
    final fallback = localization.update(observation(3, 200000100, 0.0, 2.0, 9.0, "other-frame", -1, "clock", "host"));
    check(Math.abs(fallback.pose.yaw - 0.4) < 1e-8,
      "IMU localization falls back to wheel heading for another sensor frame");
    final receiver = WheelImuLocalization(base, "imu", {referenceFrame: "odom", bodyFrame: "base", fusionWeight: 1.0});
    receiver.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    final received = receiver.update(observation(2,
      100000100, 0.0, 1.0, 2.0, "imu-frame", 100000100, "receiver", "host"));
    check(Math.abs(received.pose.yaw - 0.2) < 1e-8,
      "IMU samples on a receiver clock use the shared local receive clock");
    final model = RobotModel("imu robot");
    final body = model.addLink(Link("base", "imu/base"));
    final frame = model.addFrame(Frame("imu mount", body, "imu-frame"));
    final sensor = model.addSensor(Sensor("imu", "imu", 20.0, "imu"));
    sensor.frame = frame;
    final authored = WheelImuLocalization.fromRobotModel(base, model, "imu", "imu/base");
    authored.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    check(Math.abs(authored.update(observation(2,
      100000100, 0.0, 1.0, 4.0, "imu-frame", -1, "clock", "host")).pose.yaw - 0.3) < 1e-8,
      "model-driven IMU localization resolves its sensor frame and blends rate with wheels");
    frame.rotation = [Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    final tilted = WheelImuLocalization.fromRobotModel(base, model, "imu", "imu/base", {
      referenceFrame: "odom",
      bodyFrame: "base",
      fusionWeight: 1.0
    });
    tilted.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    final tiltedSample = SensorFrame("imu", "imu", "imu-frame", Int64.ofInt(2), Int64.ofInt(100000100), [
      0.0,
      2.0,
      0.0,
      0.0,
      0.0,
      9.81
    ], {
      receivedTimestampNs: Int64.ofInt(100000101),
      linkId: "imu/base",
      sourceClockId: "clock",
      receivedClockId: "host"
    });
    final tiltedSnapshot = RobotSnapshot("wheel-imu", Int64.ofInt(2), Int64.ofInt(100000100), {
      positions: [0.0, 1.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(100000102),
      sensors: [tiltedSample],
      sourceClockId: "clock",
      receivedClockId: "host"
    });
    check(Math.abs(tilted.update(tiltedSnapshot).pose.yaw - 0.2) < 1e-8,
      "a tilted IMU mount rotates angular velocity into the body yaw axis");
  }

  static function testGnssLocalization():Void {
    // 8.9832e-6 degrees of longitude is one metre east at the equator.
    final oneMetreEast = 0.000008983152841195214;
    final gnss = GnssPoseLocalization("gnss-front", "map", "base", {latitudeDegrees: 0.0, longitudeDegrees: 0.0},
      Pose2(1.0, 0.0, 0.0), {
        positionVarianceMetersSquared: 0.04,
        yawVarianceRadiansSquared: 0.01,
        maximumAgeNs: 500000000.0
      });
    function fixSnapshot(sequence:Int,
        timestamp:Int,
        latitude:Float,
        longitude:Float,
        yaw:Float,
        sampleTimestamp:Int,
        fixClock:String,
        fixReceivedClock:String,
        frameId:String):RobotSnapshot {
      final fix = SensorFrame("gnss-front", "gnss_pose", frameId, Int64.ofInt(sequence), Int64.ofInt(sampleTimestamp), [
        latitude,
        longitude,
        yaw
      ], {
        receivedTimestampNs: Int64.ofInt(sampleTimestamp + 5),
        linkId: "antenna-link",
        sourceClockId: fixClock,
        receivedClockId: fixReceivedClock
      });
      return RobotSnapshot("gnss-base", Int64.ofInt(sequence), Int64.ofInt(timestamp), {
        positions: [],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(timestamp + 10),
        sensors: [fix],
        sourceClockId: "gnss-clock",
        receivedClockId: "host-clock"
      });
    }
    final state = gnss.update(fixSnapshot(1,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "gnss-clock",
      "host-clock",
      "gnss-antenna"));
    check(Math.abs(state.pose.x - 1.0) < 1e-4 && Math.abs(state.pose.y + 1.0) < 1e-4
      && Math.abs(state.pose.yaw - Math.PI * 0.5) < 1e-8 && state.referenceFrame == "map",
      "GNSS converts a geodetic fix to local ENU and removes the antenna lever arm");
    check(Math.abs(state.covariance.xx - 0.05) < 1e-8
      && Math.abs(state.covariance.xYaw - 0.01) < 1e-8 && state.sourceTimestampNs == Int64.ofInt(100),
      "GNSS propagates heading variance through the lever arm and keeps the fix time");
    check(gnss.update(fixSnapshot(2,
      700000000,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "gnss-clock",
      "host-clock",
      "gnss-antenna")).quality == LocalizationQuality.Invalid,
      "GNSS rejects a fix outside its age window");
    check(gnss.update(fixSnapshot(3, 100, 0.0, oneMetreEast,
      Math.PI * 0.5, 150, "gnss-clock", "host-clock", "gnss-antenna")).quality != LocalizationQuality.Invalid,
      "GNSS accepts a fix newer than the robot state");
    check(gnss.update(fixSnapshot(4,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      900000000,
      "receiver-clock",
      "host-clock",
      "gnss-antenna")).quality == LocalizationQuality.Invalid,
      "GNSS ages a fix on its own receiver clock by the shared receive clock");
    check(gnss.update(fixSnapshot(5,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "receiver-clock",
      "host-clock",
      "gnss-antenna")).quality != LocalizationQuality.Invalid,
      "GNSS accepts a receiver-clock fix received close to the robot state");
    check(gnss.update(fixSnapshot(6,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "receiver-clock",
      "other-host",
      "gnss-antenna")).quality == LocalizationQuality.Invalid,
      "GNSS ignores a fix that shares no clock with the robot state");
    gnss.reset(Pose2(4.0, 5.0, 0.25));
    final aligned = gnss.update(fixSnapshot(7,
      200,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      200,
      "gnss-clock",
      "host-clock",
      "gnss-antenna"));
    check(Math.abs(aligned.pose.x - 4.0) < 1e-8
      && Math.abs(aligned.pose.y - 5.0) < 1e-8 && Math.abs(aligned.pose.yaw - 0.25) < 1e-8,
      "GNSS reset establishes a new local alignment");

    // Model-driven: the antenna lever arm and frame come from the authored mount.
    final model = RobotModel("gnss robot");
    final baseLink = model.addLink(Link("base", "gnss/base"));
    final mast = model.addLink(Link("mast", "gnss/mast"));
    final mastJoint = Joint("mast joint", JointType.Fixed, baseLink, mast, "gnss/mast-joint");
    model.addJoint(mastJoint);
    final antenna = model.addFrame(Frame("antenna", baseLink, "gnss-antenna"));
    antenna.position = [1.0, 0.0, 0.8];
    final sensor = model.addSensor(Sensor("gnss", "gnss_pose", 10.0, "gnss-front"));
    sensor.frame = antenna;
    final authored = GnssPoseLocalization.fromRobotModel(model, "gnss-front", "gnss/base", "map", "base", {
      latitudeDegrees: 0.0,
      longitudeDegrees: 0.0
    }, {
      positionVarianceMetersSquared: 0.04,
      yawVarianceRadiansSquared: 0.01,
      maximumAgeNs: 500000000.0
    });
    final authoredState = authored.update(fixSnapshot(1,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "gnss-clock",
      "host-clock",
      "gnss-antenna"));
    check(Math.abs(authoredState.pose.x - 1.0) < 1e-4 && Math.abs(authoredState.pose.y + 1.0) < 1e-4,
      "model-driven GNSS takes its lever arm from the authored antenna frame");
    check(authored.update(fixSnapshot(2,
      100,
      0.0,
      oneMetreEast,
      Math.PI * 0.5,
      100,
      "gnss-clock",
      "host-clock",
      "other-antenna")).quality == LocalizationQuality.Invalid,
      "model-driven GNSS rejects fixes from another sensor frame");
    final mastAntenna = model.addFrame(Frame("mast antenna", mast, "mast-antenna"));
    final mastSensor = model.addSensor(Sensor("mast gnss", "gnss_pose", 10.0, "mast-gnss"));
    mastSensor.frame = mastAntenna;
    throws(() -> GnssPoseLocalization.fromRobotModel(model, "mast-gnss", "gnss/base", "map", "base", {
      latitudeDegrees: 0.0,
      longitudeDegrees: 0.0
    }),
      "must be mounted on body link");

    // End to end: a receiver publishes through the runtime, and the fix corrects fusion.
    final simulated = RobotModel("gnss sim");
    final simBase = simulated.addLink(Link("base", "sim/base"));
    final simAntenna = simulated.addFrame(Frame("antenna", simBase, "sim/antenna"));
    simAntenna.position = [1.0, 0.0, 0.8];
    final simSensor = simulated.addSensor(Sensor("gnss", "gnss_pose", 10.0, "sim/gnss"));
    simSensor.frame = simAntenna;
    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(RobotRuntimeCompiler.compile(simulated, materia.robot.profile.RobotProfile()));
    final robot = SimulatedRobot("gnss-sim", runtime, simulated.name, [simBase.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    runtime.publishSensorFrame("sim/gnss",
      [0.0, oneMetreEast, Math.PI * 0.5],
      Int64.ofInt(1),
      Int64.ofInt(987654321),
      "gnss.receiver");
    final observed = robot.snapshot();
    final receiver = GnssPoseLocalization.fromRobotModel(simulated, "sim/gnss", "sim/base", "map", "base", {
      latitudeDegrees: 0.0,
      longitudeDegrees: 0.0
    });
    final fix = receiver.update(observed);
    check(fix.quality != LocalizationQuality.Invalid
      && Math.abs(fix.pose.x - 1.0) < 1e-4 && Math.abs(fix.pose.y + 1.0) < 1e-4,
      "a fix published through the runtime localizes the robot despite its own receiver clock");
    final odometry = FixedLocalization(LocalizationState(observed.sourceSequence, Pose2(), "odom", "base",
      PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01), LocalizationQuality.Good, {
        sourceTimestampNs: observed.sourceTimestampNs,
        receivedTimestampNs: observed.receivedTimestampNs,
        sourceClockId: observed.sourceClockId,
        receivedClockId: observed.receivedClockId
      }));
    final fusion = PoseFusionLocalization(odometry, FrameTree2(), "map", "base");
    fusion.update(observed);
    final fused = fusion.fuse(fix);
    check(fused.quality != LocalizationQuality.Invalid
      && Math.abs(fused.pose.x - 1.0) < 1e-3 && Math.abs(fused.pose.y + 1.0) < 1e-3,
      "GNSS fixes anchor pose fusion in the map frame");
    robot.close();
    simulationHarness.dispose();
  }

  static function testDepthObstaclePerception():Void {
    final cloudFrame = SensorFrame("depth-front", "point_cloud", "depth-camera", Int64.ofInt(10), Int64.ofInt(150), [
      1.0,
      0.0,
      0.5,
      1.04,
      0.0,
      0.5,
      1.0,
      0.04,
      0.4,
      3.0,
      0.0,
      0.4,
      3.04,
      0.0,
      0.4,
      0.5,
      0.0,
      3.0,
      8.0,
      0.0,
      0.2
    ], {
      receivedTimestampNs: Int64.ofInt(160),
      linkId: "depth-link",
      sourceClockId: "robot-boot",
      receivedClockId: "host-clock"
    });
    final cloudObstacles = PointCloudObstaclePerception(5.0, 0.15, {
      minRangeMeters: 0.05,
      minConfidence: 0.9,
      clusterDistanceMeters: 0.12,
      minHeightMeters: 0.1,
      maxHeightMeters: 1.0,
      minClusterPoints: 2,
      maxPointCount: 100
    }).observe([cloudFrame]).obstacles();
    check(cloudObstacles.length == 2 && Math.abs(cloudObstacles[0].detection.pose.x - 1.0133333333) < 1e-6
      && Math.abs(cloudObstacles[0].detection.pose.y - 0.0133333333) < 1e-6
      && cloudObstacles[0].detection.frameId == "depth-camera",
      "point-cloud perception clusters XYZ returns in the source frame");
    throws(() -> PointCloudObstaclePerception(5.0,
      0.15).observe([SensorFrame("malformed-depth", "point_cloud", "camera", Int64.ofInt(1), Int64.ofInt(1), [
        1.0,
        2.0
      ], {receivedTimestampNs: Int64.ofInt(1)})]),
      "point-cloud perception rejects incomplete XYZ triples");

    final depthModel = RobotModel("mounted depth camera");
    final depthBaseLink = depthModel.addLink(Link("base", "base-link"));
    final opticalMount = Frame("depth optical mount", depthBaseLink, "depth-optical") {
      position = [0.5, 0.0, 1.2],
      rotation = [-0.5, 0.5, -0.5, 0.5]
    };
    depthModel.addFrame(opticalMount);
    final depthSensor = Sensor("front-depth", "camera");
    depthSensor.frame = opticalMount;
    depthModel.addSensor(depthSensor);
    final depthPerception = DepthCameraObstaclePerception.fromRobotModel(depthModel, "front-depth", "base-link", "base",
      "base-link", PinholeCameraIntrinsics(100.0, 100.0, 1.0, 1.0), {
        maxRangeMeters: 5.0,
        obstacleRadiusMeters: 0.1,
        minRangeMeters: 0.1,
        minConfidence: 0.8,
        clusterDistanceMeters: 0.1,
        minHeightMeters: -0.25,
        maxHeightMeters: 2.5,
        minClusterPoints: 3,
        maxPointCount: 8
      });
    final depthPixels = std.bytes.Bytes.alloc(4 * 4 * 4);
    for (index in 0...16) depthPixels.setFloat(index * 4, 2.0);
    final depthFrame = SensorFrame("front-depth", "camera", "depth-optical", Int64.ofInt(7), Int64.ofInt(250), [], {
      receivedTimestampNs: Int64.ofInt(260),
      linkId: "base-link",
      sourceClockId: "camera-clock",
      receivedClockId: "host-clock",
      image: CameraImage(4, 4, "depth32f", depthPixels)
    });
    final depthObstacles = depthPerception.observe([depthFrame]).obstacles();
    check(depthObstacles.length == 1 && Math.abs(depthObstacles[0].detection.pose.x - 2.5) < 1e-8
      && Math.abs(depthObstacles[0].detection.pose.y) < 1e-8 && depthObstacles[0].detection.frameId == "base-link"
      && depthObstacles[0].detection.sourceSequence == Int64.ofInt(7),
      "depth images unproject through the authored mount into body-frame obstacles");
  }

  static function testFiducialPerception():Void {
    final model = RobotModel("fiducial robot");
    final body = model.addLink(Link("base", "fiducial/base"));
    final mount = model.addFrame(Frame("camera mount", body, "fiducial/camera"));
    mount.position = [0.5, 0.0, 1.0];
    final sensor = model.addSensor(Sensor("front camera", "camera", 10.0, "fiducial/front"));
    sensor.frame = mount;
    final perception = FiducialPerception.fromRobotModel(model,
      "fiducial/front",
      "fiducial/base",
      "base",
      "fiducial/base",
      [
        FiducialTargetConfig(11, "pallet", 1.2, 0.8, 0.15),
        FiducialTargetConfig(22, "dock", 0.0, 0.0, 0.0, Pose2(-0.5, 0.0))
      ],
      0.8);
    final detections = SensorFrame("fiducial/front", "camera_detections", "fiducial/camera", Int64.ofInt(1),
      Int64.ofInt(100), [
        11.0,
        1.0,
        0.0,
        0.0,
        0.95,
        22.0,
        2.0,
        0.0,
        0.0,
        0.98,
        99.0,
        3.0,
        0.0,
        0.0,
        0.99
      ], {
        receivedTimestampNs: Int64.ofInt(110),
        linkId: "fiducial/base"
      });
    final mapped = perception.observe([detections]);
    check(mapped.pallets().length == 1
      && mapped.dockingTargets().length == 1 && Math.abs(mapped.pallets()[0].detection.pose.x - 1.5) < 1e-8
      && Math.abs(mapped.dockingTargets()[0].approachPose.x - 2.0) < 1e-8
      && mapped.detections()[0].frameId == "fiducial/base",
      "fiducial IDs map to framed pallet and dock targets");
    throws(() -> perception.observe([SensorFrame("fiducial/front", "camera_detections", "fiducial/camera",
      Int64.ofInt(2), Int64.ofInt(120), [
        11.0,
        1.0
      ], {receivedTimestampNs: Int64.ofInt(130)})]),
      "fiducial records require complete values");
    final pixels = std.bytes.Bytes.alloc(3);
    pixels.set(0, 10);
    pixels.set(1, 20);
    pixels.set(2, 30);
    final camera = SensorFrame("fiducial/front", "camera", "fiducial/camera", Int64.ofInt(3), Int64.ofInt(140), [], {
      receivedTimestampNs: Int64.ofInt(150),
      linkId: "fiducial/base",
      sourceClockId: "camera.clock",
      receivedClockId: "host.clock",
      image: CameraImage(1, 1, "rgb8", pixels)
    });
    final typed = perception.observeCameraFrames([camera],
      PortFiducialDetector([
        FiducialMarkerObservation(11, Pose2(1.0, 0.0), 0.95),
        FiducialMarkerObservation(22, Pose2(2.0, 0.0), 0.98)
      ]));
    check(typed.pallets().length == 1 && typed.dockingTargets().length == 1,
      "injected image detectors publish typed fiducial targets");
    mount.rotation = [Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    final tilted = FiducialPerception.fromRobotModel(model,
      "fiducial/front",
      "fiducial/base",
      "base",
      "fiducial/base",
      [FiducialTargetConfig(11, "pallet", 1.2, 0.8, 0.15)]);
    final tiltedResult = tilted.observeCameraFrames([camera],
      PortFiducialDetector([FiducialMarkerObservation.fromPose3(11, Transform3(1.0, 0.0, 0.0), 0.95)]));
    check(tiltedResult.pallets().length == 1 && Math.abs(tiltedResult.pallets()[0].detection.pose.x - 1.5) < 1e-8
      && tiltedResult.pallets()[0].detection.frameId == "fiducial/base",
      "3D fiducial poses compose through a tilted camera mount");
  }

  /** Sensed objects are capsules along the visible surface: a flat wall is one thin segment of its own length. */
  static function testSensedShapes():Void {
    final scanner = LidarObstaclePerception(10.0, 0.1, 0.05, 0.5, 0.1);
    // A 1.2 m wall square across the view 2 m ahead, seen by 360 rays.
    final face = [for (ray in 0...360) {
      final angle = ray * Math.PI / 180.0;
      final hit = Math.cos(angle) > 0.0 && Math.abs(2.0 * Math.tan(angle)) <= 0.6;
      hit ? 2.0 / Math.cos(angle) : 10.0;
    }];
    final scan = SensorFrame("scan", "lidar", "base", Int64.ofInt(1), Int64.ofInt(1), face, {
      receivedTimestampNs: Int64.ofInt(1),
      linkId: "base",
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    });
    final wall = scanner.observe([scan]).obstacles();
    check(wall.length == 1 && Math.abs(wall[0].halfLengthMeters - 0.6) < 0.05
      && wall[0].radiusMeters == 0.1 && Math.abs(Math.abs(wall[0].detection.pose.yaw) - Math.PI / 2) < 0.01
      && Math.abs(wall[0].detection.pose.x - 2.0) < 0.01,
      "a flat wall seen face-on is one segment of its own length");
    // Seen from the map frame it keeps its length and turns with the robot.
    final estimate = LocalizationState(Int64.ofInt(1), Pose2(1.0, 1.0, Math.PI / 2), "map", "base",
      PoseCovariance2.zero(), Good, {
        sourceTimestampNs: Int64.ofInt(1),
        receivedTimestampNs: Int64.ofInt(1),
        sourceClockId: "sim-clock",
        receivedClockId: "host-clock"
      });
    final inMap = FrameAwarePerception(scanner, FixedLocalization(estimate)).observe([scan]).obstacles();
    check(inMap.length == 1
      && Math.abs(inMap[0].halfLengthMeters - 0.6) < 0.05 && Math.abs(inMap[0].detection.pose.x - 1.0) < 0.01
      && Math.abs(inMap[0].detection.pose.y - 3.0) < 0.01 && Math.abs(Math.sin(inMap[0].detection.pose.yaw)) < 0.01,
      "a segment is carried into the map frame with its length and heading");
    // A corner is two segments.
    final corner = [for (_ in 0...360) 10.0];
    for (ray in 0...360) {
      final angle = ray * Math.PI / 180.0;
      final c = Math.cos(angle);
      final s = Math.sin(angle);
      var near = 10.0;
      // Walls x = 2 for y in [-0.6, 0] and y = -0.6 for x in [1.4, 2].
      if (c > 1e-6) {
        final y = 2.0 * s / c;
        if (y <= 0.0 && y >= -0.6) near = 2.0 / c;
      }
      if (s < -1e-6) {
        final x = -0.6 * c / s;
        if (x >= 1.4 && x <= 2.0) near = Math.min(near, -0.6 / s);
      }
      corner[ray] = near;
    }
    final bent = scanner.observe([SensorFrame("scan", "lidar", "base", Int64.ofInt(1), Int64.ofInt(1), corner, {
      receivedTimestampNs: Int64.ofInt(1),
      linkId: "base",
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    })]).obstacles();
    check(bent.length == 2, 'a corner is two segments (${bent.length})');
    // On the costmap a segment blocks the cells along it and not far past its ends.
    final map = Costmap2(OccupancyGrid2(0.1, Pose2(), 100, 100, "map", OccupancyCell.Free),
      0.0,
      false,
      0.0,
      0.0);
    final along = Obstacle(Detection("wall", "obstacle", 1.0, Pose2(5.0, 5.0, 0.0), "map", {
      sourceSequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(1),
      receivedTimestampNs: Int64.ofInt(1),
      sourceClockId: "sim-clock",
      receivedClockId: "host-clock"
    }),
      0.1,
      0.6);
    map.senseObstacles([along], null, 0.1);
    check(!map.isTraversable(54,
      50) && !map.isTraversable(45, 50) && map.isTraversable(50, 53) && map.isTraversable(62, 50)
      && map.isTraversable(37,
      50),
      "a segment blocks the cells along it and nothing far past its ends or sides");
    var cells = 0;
    for (x in 0...100) {
      for (y in 0...100) {
        if (!map.isTraversable(x, y)) cells++;
      }
    }
    check(cells < 12 * 4 + 20, 'a 1.2 m segment blocks a strip, not a wide disk (${cells} cells)');
    final touched = map.revision;
    map.senseObstacles([along], null, 0.1);
    check(map.revision == touched, "an unchanged segment costs nothing");
  }
}
