package tests;

import robotkit.autonomy.mobile.DifferentialDrive;
import robotkit.autonomy.mobile.MobileBase;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.localization.FrameTransform2;
import robotkit.localization.FrameTree2;
import robotkit.localization.GnssPoseLocalization;
import robotkit.localization.LocalizationQuality;
import robotkit.localization.LocalizationState;
import robotkit.localization.PoseCovariance2;
import robotkit.localization.PoseFusionLocalization;
import robotkit.localization.PoseFusionOptions;
import robotkit.localization.WheelImuLocalization;
import robotkit.localization.WheelOdometryLocalization;
import robotkit.mobile.MotionLimits;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import robotkit.model.Sensor;
import robotkit.navigation.Costmap2;
import robotkit.navigation.OccupancyCell;
import robotkit.navigation.OccupancyGrid2;
import robotkit.perception.DepthCameraObstaclePerception;
import robotkit.perception.Detection;
import robotkit.perception.FiducialMarkerObservation;
import robotkit.perception.FiducialPerception;
import robotkit.perception.FiducialTargetConfig;
import robotkit.perception.FrameAwarePerception;
import robotkit.perception.LidarObstaclePerception;
import robotkit.perception.Obstacle;
import robotkit.perception.PinholeCameraIntrinsics;
import robotkit.perception.PointCloudObstaclePerception;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.simulation.SimulationTruthLocalization;
import robotkit.streams.CameraImage;
import spatialkit.Pose2;
import spatialkit.Transform3;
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
    var robot = new FakeRobot("localized-base");
    robot.positions = [0.0, 0.0];
    var base = new MobileBase(robot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var localization = new WheelOdometryLocalization(base);
    function observation(sequence:Int,
        timestamp:Int, left:Float, right:Float,
        sourceClock:String):RobotSnapshot return new RobotSnapshot("localized-base",
      Int64.ofInt(sequence),
      Int64.ofInt(timestamp),
      [left, right],
      [],
      [],
      1,
      0,
      Int64.ofInt(timestamp + 10),
      [],
      sourceClock,
      "host-clock");

    var initial = localization.update(observation(1, 100, 0.0, 0.0, "boot-A"));
    equal(initial.referenceFrame, "odom", "wheel localization labels its reference frame");
    equal(initial.bodyFrame, "base", "wheel localization labels its body frame");
    equal(initial.sourceClockId, "boot-A", "localization preserves source clock identity");
    equal(initial.receivedClockId, "host-clock", "localization preserves receive clock identity");
    var moved = localization.update(observation(2, 200, 1.0, 1.0, "boot-A"));
    check(Math.abs(moved.pose.x - 0.1) < 1e-9 && moved.covariance.xx > 0.0 && moved.covariance.yawYaw == 0.0,
      "wheel localization integrates pose and accumulates covariance");
    check(switch moved.quality {
      case Degraded:
        true;
      case _:
        false;
    }, "wheel odometry marks its estimate degraded");
    var afterReset = localization.update(observation(1, 1, 4.0, 4.0, "boot-B"));
    check(Math.abs(afterReset.pose.x - moved.pose.x) < 1e-9,
      "wheel localization avoids a pose jump across source clock changes");
    localization.update(observation(2, 2, 4.5, 4.5, "boot-B"));
    check(localization.state() != null, "localization retains its latest immutable state");
    localization.reset();
    equal(localization.state(), null, "localization reset clears its published state");
    var rebaseSnapshot = observation(3, 300, 4.5, 4.5, "boot-B");
    var rebaseObservation = new LocalizationState(Int64.ofInt(3),
      new Pose2(2.0, -1.0, 0.25),
      "odom",
      "base",
      new PoseCovariance2(0.04, 0.01, 0.002, 0.09, 0.003, 0.01),
      Good,
      Int64.ofInt(300),
      Int64.ofInt(310),
      "map-clock",
      "host-clock");
    var rebased = localization.rebase(rebaseObservation, rebaseSnapshot);
    check(Math.abs(rebased.pose.x - 2.0) < 1e-9
      && Math.abs(rebased.pose.y + 1.0) < 1e-9 && Math.abs(rebased.pose.yaw - 0.25) < 1e-9
      && rebased.covariance.xx == 0.04 && rebased.covariance.xy == 0.01 && rebased.covariance.xYaw == 0.002
      && rebased.covariance.yy == 0.09 && rebased.covariance.yYaw == 0.003 && rebased.covariance.yawYaw == 0.01,
      "wheel localization rebase seeds pose and preserves full localization covariance");
    throws(() -> localization.rebase(rebaseObservation, observation(4, 400, 4.5, 4.5, "boot-B")),
      "wheel localization rebase rejects an observation from another snapshot");
    throws(() -> new PoseCovariance2(-1.0), "pose covariance rejects negative variances");

    var frames = new FrameTree2();
    frames.add(new FrameTransform2("map", "facility", new Pose2(5.0, 0.0, 0.0)));
    frames.add(new FrameTransform2("base", "imu", new Pose2(0.2, 0.0, 0.0)));
    check(Math.abs(frames.lookup("map",
      "facility").x - 5.0) < 1e-9 && Math.abs(frames.lookup("imu", "base").x + 0.2) < 1e-9,
      "Frame tree lookups preserve target/source transform direction");
    var cyclicFrames = new FrameTree2();
    cyclicFrames.add(new FrameTransform2("map", "odom", new Pose2()));
    cyclicFrames.add(new FrameTransform2("odom", "base", new Pose2()));
    throws(() -> cyclicFrames.add(new FrameTransform2("base", "map", new Pose2())),
      "Frame tree rejects cyclic parent relationships");

    var fusionRobot = new FakeRobot("fused-base");
    fusionRobot.positions = [0.0, 0.0];
    var fusionBase = new MobileBase(fusionRobot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var wheelSource = new WheelOdometryLocalization(fusionBase);
    var fusion = new PoseFusionLocalization(wheelSource,
      frames,
      "map",
      "base",
      new PoseFusionOptions(0.00000002, 0.00000005, 2.0, 0.5, 0.25, 0.1, 0.05));
    var fusedInput = new RobotSnapshot("fused-base",
      Int64.ofInt(1),
      Int64.ofInt(100),
      [0.0, 0.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(110),
      [],
      "fused-clock",
      "host-clock");
    var unanchored = fusion.update(fusedInput);
    check(switch unanchored.quality {
      case Invalid:
        true;
      case _:
        false;
    }, "Pose fusion marks output invalid until frames are connected by an absolute pose");
    var externalPose = new LocalizationState(Int64.ofInt(1),
      new Pose2(0.3, 0.0, 0.0),
      "facility",
      "imu",
      new PoseCovariance2(0.04, 0.0, 0.0, 0.04, 0.0, 0.01),
      Good,
      Int64.ofInt(100),
      Int64.ofInt(110),
      "gps-clock",
      "host-clock");
    var fused = fusion.fuse(externalPose);
    check(fused.referenceFrame == "map"
      && fused.bodyFrame == "base" && Math.abs(fused.pose.x - 5.1) < 1e-9 && switch fused.quality {
        case Good:
          true;
        case _:
          false;
      }, "Pose fusion transforms external sensor poses into the requested robot frame");
    var secondExternalPose = new LocalizationState(Int64.ofInt(2),
      new Pose2(0.5, 0.0, 0.0),
      "facility",
      "imu",
      new PoseCovariance2(0.04, 0.0, 0.0, 0.04, 0.0, 0.01),
      Good,
      Int64.ofInt(120),
      Int64.ofInt(130),
      "gps-clock",
      "host-clock");
    var smoothed = fusion.fuse(secondExternalPose);
    check(Math.abs(smoothed.pose.x - 5.2) < 1e-9 && smoothed.covariance.xx < 0.04,
      "Pose fusion weights repeated absolute observations by covariance");
    var fusedMoved = fusion.update(new RobotSnapshot("fused-base",
      Int64.ofInt(2),
      Int64.ofInt(200),
      [1.0, 1.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(210),
      [],
      "fused-clock",
      "host-clock"));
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

    var outOfOrder = fusion.fuse(new LocalizationState(Int64.ofInt(1),
      new Pose2(50.0, 0.0, 0.0),
      "map",
      "base",
      new PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01),
      Good,
      Int64.ofInt(110),
      Int64.ofInt(210),
      "gps-clock",
      "host-clock"));
    check(Math.abs(outOfOrder.pose.x - fusedMoved.pose.x) < 1e-9,
      "pose fusion rejects duplicate or out-of-order absolute measurements");

    var impossibleJump = fusion.fuse(new LocalizationState(Int64.ofInt(3),
      new Pose2(25.0, 0.0, 0.0),
      "map",
      "base",
      new PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01),
      Good,
      Int64.ofInt(220),
      Int64.ofInt(210),
      "gps-clock",
      "host-clock"));
    check(Math.abs(impossibleJump.pose.x - fusedMoved.pose.x) < 1e-9 && switch impossibleJump.quality {
      case Degraded:
        true;
      case _:
        false;
    }, "innovation gating rejects a large localization jump and degrades quality");

    var recovered = fusion.fuse(new LocalizationState(Int64.ofInt(4),
      new Pose2(5.9, 0.0, 0.0),
      "map",
      "base",
      new PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01),
      Good,
      Int64.ofInt(230),
      Int64.ofInt(210),
      "gps-clock",
      "host-clock"));
    check(Math.abs(recovered.pose.x - impossibleJump.pose.x) <= 0.25 && switch recovered.quality {
      case Good:
        true;
      case _:
        false;
    }, "valid absolute localization recovers through bounded pose corrections");

    var stale = fusion.fuse(new LocalizationState(Int64.ofInt(5),
      new Pose2(6.0, 0.0, 0.0),
      "map",
      "base",
      new PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01),
      Good,
      Int64.ofInt(240),
      Int64.ofInt(0),
      "gps-clock",
      "host-clock"));
    check(Math.abs(stale.pose.x - recovered.pose.x) < 1e-9 && switch stale.quality {
      case Good:
        true;
      case _:
        false;
    }, "stale external localization is ignored without disturbing a fresh estimate");

    var blueprint = new RobotRuntimeBlueprint(1, 0, 1);
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    simulation.addRobot(blueprint);
    var yaw = Math.PI * 0.5;
    simulationHarness.teleportRobot(0, [2.0, 3.0, 0.0], [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)]);
    var truth = new SimulationTruthLocalization(simulation, 0);
    var source = new RobotSnapshot("truth",
      Int64.ofInt(5),
      Int64.ofInt(500),
      [],
      [],
      [],
      1,
      0,
      Int64.ofInt(700),
      [],
      "simulation-clock",
      "host-clock");
    var trueState = truth.update(source);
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
    throws(() -> truth.reset(new Pose2(9.0, 9.0, 0.0)), "simulation truth cannot be reset to a fabricated pose");
    simulationHarness.dispose();
  }

  static function testWheelImuLocalization():Void {
    var robot = new FakeRobot("wheel-imu");
    robot.positions = [0.0, 0.0];
    var base = new MobileBase(robot, new DifferentialDrive(0, 1, 0.1, 0.5), new MotionLimits(1.0, 2.0));
    var localization = new WheelImuLocalization(base, "imu", "odom", "base", 1.0, 0.01, 200000000.0, "imu-frame");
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
      var sensor = new SensorFrame("imu",
        "imu",
        frameId,
        Int64.ofInt(sequence),
        Int64.ofInt(sampleTimestamp),
        [0.0, 0.0, gyro, 0.0, 0.0, 9.81],
        Int64.ofInt(timestamp + 1),
        "base",
        null,
        null,
        sourceClock,
        receiveClock);
      return new RobotSnapshot("wheel-imu",
        Int64.ofInt(sequence),
        Int64.ofInt(timestamp),
        [left, right],
        [],
        [],
        1,
        0,
        Int64.ofInt(timestamp + 2),
        [sensor],
        "clock",
        "host");
    }
    localization.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    var corrected = localization.update(observation(2, 100000100, 0.0, 1.0, 2.0, "imu-frame", -1, "clock", "host"));
    check(Math.abs(corrected.pose.yaw - 0.2) < 1e-8 && Math.abs(corrected.pose.x - 0.05) < 0.01,
      "IMU gyro rate corrects wheel heading while wheel travel supplies distance");
    var fallback = localization.update(observation(3, 200000100, 0.0, 2.0, 9.0, "other-frame", -1, "clock", "host"));
    check(Math.abs(fallback.pose.yaw - 0.4) < 1e-8,
      "IMU localization falls back to wheel heading for another sensor frame");
    var receiver = new WheelImuLocalization(base, "imu", "odom", "base", 1.0);
    receiver.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    var received = receiver.update(observation(2,
      100000100, 0.0, 1.0, 2.0, "imu-frame", 100000100, "receiver", "host"));
    check(Math.abs(received.pose.yaw - 0.2) < 1e-8,
      "IMU samples on a receiver clock use the shared local receive clock");
    var model = new RobotModel("imu robot");
    var body = model.addLink(new Link("base", "imu/base"));
    var frame = model.addFrame(new Frame("imu mount", body, "imu-frame"));
    var sensor = model.addSensor(new Sensor("imu", "imu", 20.0, "imu"));
    sensor.frame = frame;
    var authored = WheelImuLocalization.fromRobotModel(base, model, "imu", "imu/base");
    authored.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    check(Math.abs(authored.update(observation(2,
      100000100, 0.0, 1.0, 4.0, "imu-frame", -1, "clock", "host")).pose.yaw - 0.3) < 1e-8,
      "model-driven IMU localization resolves its sensor frame and blends rate with wheels");
    frame.rotation = [Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    var tilted = WheelImuLocalization.fromRobotModel(base, model, "imu", "imu/base", "odom", "base", 1.0);
    tilted.update(observation(1, 100, 0.0, 0.0, 0.0, "imu-frame", -1, "clock", "host"));
    var tiltedSample = new SensorFrame("imu",
      "imu",
      "imu-frame",
      Int64.ofInt(2),
      Int64.ofInt(100000100),
      [0.0, 2.0, 0.0, 0.0, 0.0, 9.81],
      Int64.ofInt(100000101),
      "imu/base",
      null,
      null,
      "clock",
      "host");
    var tiltedSnapshot = new RobotSnapshot("wheel-imu",
      Int64.ofInt(2),
      Int64.ofInt(100000100),
      [0.0, 1.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(100000102),
      [tiltedSample],
      "clock",
      "host");
    check(Math.abs(tilted.update(tiltedSnapshot).pose.yaw - 0.2) < 1e-8,
      "a tilted IMU mount rotates angular velocity into the body yaw axis");
  }

  static function testGnssLocalization():Void {
    // 8.9832e-6 degrees of longitude is one metre east at the equator.
    var oneMetreEast = 0.000008983152841195214;
    var gnss = new GnssPoseLocalization("gnss-front",
      "map",
      "base",
      0.0,
      0.0,
      new Pose2(1.0, 0.0, 0.0),
      0.04,
      0.01,
      500000000.0);
    function fixSnapshot(sequence:Int,
        timestamp:Int,
        latitude:Float,
        longitude:Float,
        yaw:Float,
        sampleTimestamp:Int,
        fixClock:String,
        fixReceivedClock:String,
        frameId:String):RobotSnapshot {
      var fix = new SensorFrame("gnss-front",
        "gnss_pose",
        frameId,
        Int64.ofInt(sequence),
        Int64.ofInt(sampleTimestamp),
        [latitude, longitude, yaw],
        Int64.ofInt(sampleTimestamp + 5),
        "antenna-link",
        null,
        null,
        fixClock,
        fixReceivedClock);
      return new RobotSnapshot("gnss-base",
        Int64.ofInt(sequence),
        Int64.ofInt(timestamp),
        [],
        [],
        [],
        1,
        0,
        Int64.ofInt(timestamp + 10),
        [fix],
        "gnss-clock",
        "host-clock");
    }
    var state = gnss.update(fixSnapshot(1,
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
    gnss.reset(new Pose2(4.0, 5.0, 0.25));
    var aligned = gnss.update(fixSnapshot(7,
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
    var model = new RobotModel("gnss robot");
    var baseLink = model.addLink(new Link("base", "gnss/base"));
    var mast = model.addLink(new Link("mast", "gnss/mast"));
    var mastJoint = new Joint("mast joint", JointType.Fixed, baseLink, mast, "gnss/mast-joint");
    model.addJoint(mastJoint);
    var antenna = model.addFrame(new Frame("antenna", baseLink, "gnss-antenna"));
    antenna.position = [1.0, 0.0, 0.8];
    var sensor = model.addSensor(new Sensor("gnss", "gnss_pose", 10.0, "gnss-front"));
    sensor.frame = antenna;
    var authored = GnssPoseLocalization.fromRobotModel(model,
      "gnss-front",
      "gnss/base",
      "map",
      "base",
      0.0,
      0.0,
      0.04,
      0.01,
      500000000.0);
    var authoredState = authored.update(fixSnapshot(1,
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
    var mastAntenna = model.addFrame(new Frame("mast antenna", mast, "mast-antenna"));
    var mastSensor = model.addSensor(new Sensor("mast gnss", "gnss_pose", 10.0, "mast-gnss"));
    mastSensor.frame = mastAntenna;
    throws(() -> GnssPoseLocalization.fromRobotModel(model, "mast-gnss", "gnss/base", "map", "base", 0.0, 0.0),
      "must be mounted on body link");

    // End to end: a receiver publishes through the runtime, and the fix corrects fusion.
    var simulated = new RobotModel("gnss sim");
    var simBase = simulated.addLink(new Link("base", "sim/base"));
    var simAntenna = simulated.addFrame(new Frame("antenna", simBase, "sim/antenna"));
    simAntenna.position = [1.0, 0.0, 0.8];
    var simSensor = simulated.addSensor(new Sensor("gnss", "gnss_pose", 10.0, "sim/gnss"));
    simSensor.frame = simAntenna;
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(RobotRuntimeCompiler.compile(simulated, new robotkit.profile.RobotProfile()));
    var robot = new SimulatedRobot("gnss-sim", runtime, simulated.name, [simBase.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    runtime.publishSensorFrame("sim/gnss",
      [0.0, oneMetreEast, Math.PI * 0.5],
      Int64.ofInt(1),
      Int64.ofInt(987654321),
      "gnss.receiver");
    var observed = robot.snapshot();
    var receiver = GnssPoseLocalization.fromRobotModel(simulated, "sim/gnss", "sim/base", "map", "base", 0.0, 0.0);
    var fix = receiver.update(observed);
    check(fix.quality != LocalizationQuality.Invalid
      && Math.abs(fix.pose.x - 1.0) < 1e-4 && Math.abs(fix.pose.y + 1.0) < 1e-4,
      "a fix published through the runtime localizes the robot despite its own receiver clock");
    var odometry = new FixedLocalization(new LocalizationState(observed.sourceSequence,
      new Pose2(),
      "odom",
      "base",
      new PoseCovariance2(0.01, 0.0, 0.0, 0.01, 0.0, 0.01),
      LocalizationQuality.Good,
      observed.sourceTimestampNs,
      observed.receivedTimestampNs,
      observed.sourceClockId,
      observed.receivedClockId));
    var fusion = new PoseFusionLocalization(odometry, new FrameTree2(), "map", "base");
    fusion.update(observed);
    var fused = fusion.fuse(fix);
    check(fused.quality != LocalizationQuality.Invalid
      && Math.abs(fused.pose.x - 1.0) < 1e-3 && Math.abs(fused.pose.y + 1.0) < 1e-3,
      "GNSS fixes anchor pose fusion in the map frame");
    robot.close();
    simulationHarness.dispose();
  }

  static function testDepthObstaclePerception():Void {
    var cloudFrame = new SensorFrame("depth-front",
      "point_cloud",
      "depth-camera",
      Int64.ofInt(10),
      Int64.ofInt(150),
      [1.0, 0.0, 0.5, 1.04, 0.0, 0.5, 1.0, 0.04, 0.4, 3.0, 0.0, 0.4, 3.04, 0.0, 0.4, 0.5, 0.0, 3.0, 8.0, 0.0, 0.2],
      Int64.ofInt(160),
      "depth-link",
      null,
      null,
      "robot-boot",
      "host-clock");
    var cloudObstacles = new PointCloudObstaclePerception(5.0,
      0.15, 0.05, 0.9, 0.12, 0.1, 1.0, 2, 100).observe([cloudFrame]).obstacles();
    check(cloudObstacles.length == 2 && Math.abs(cloudObstacles[0].detection.pose.x - 1.0133333333) < 1e-6
      && Math.abs(cloudObstacles[0].detection.pose.y - 0.0133333333) < 1e-6
      && cloudObstacles[0].detection.frameId == "depth-camera",
      "point-cloud perception clusters XYZ returns in the source frame");
    throws(() -> new PointCloudObstaclePerception(5.0, 0.15).observe([new SensorFrame("malformed-depth",
      "point_cloud",
      "camera",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [1.0, 2.0],
      Int64.ofInt(1))]),
      "point-cloud perception rejects incomplete XYZ triples");

    var depthModel = new RobotModel("mounted depth camera");
    var depthBaseLink = depthModel.addLink(new Link("base", "base-link"));
    var opticalMount = new Frame("depth optical mount", depthBaseLink, "depth-optical") {
      position = [0.5, 0.0, 1.2],
      rotation = [-0.5, 0.5, -0.5, 0.5]
    };
    depthModel.addFrame(opticalMount);
    var depthSensor = new Sensor("front-depth", "camera");
    depthSensor.frame = opticalMount;
    depthModel.addSensor(depthSensor);
    var depthPerception = DepthCameraObstaclePerception.fromRobotModel(depthModel,
      "front-depth",
      "base-link",
      "base",
      "base-link",
      new PinholeCameraIntrinsics(100.0, 100.0, 1.0, 1.0),
      5.0,
      0.1,
      0.1,
      0.8,
      0.1,
      -0.25,
      2.5,
      3,
      8);
    var depthPixels = std.bytes.Bytes.alloc(4 * 4 * 4);
    for (index in 0...16) depthPixels.setFloat(index * 4, 2.0);
    var depthFrame = new SensorFrame("front-depth",
      "camera",
      "depth-optical",
      Int64.ofInt(7),
      Int64.ofInt(250),
      [],
      Int64.ofInt(260),
      "base-link",
      null,
      null,
      "camera-clock",
      "host-clock",
      new CameraImage(4, 4, "depth32f", depthPixels));
    var depthObstacles = depthPerception.observe([depthFrame]).obstacles();
    check(depthObstacles.length == 1 && Math.abs(depthObstacles[0].detection.pose.x - 2.5) < 1e-8
      && Math.abs(depthObstacles[0].detection.pose.y) < 1e-8 && depthObstacles[0].detection.frameId == "base-link"
      && depthObstacles[0].detection.sourceSequence == Int64.ofInt(7),
      "depth images unproject through the authored mount into body-frame obstacles");
  }

  static function testFiducialPerception():Void {
    var model = new RobotModel("fiducial robot");
    var body = model.addLink(new Link("base", "fiducial/base"));
    var mount = model.addFrame(new Frame("camera mount", body, "fiducial/camera"));
    mount.position = [0.5, 0.0, 1.0];
    var sensor = model.addSensor(new Sensor("front camera", "camera", 10.0, "fiducial/front"));
    sensor.frame = mount;
    var perception = FiducialPerception.fromRobotModel(model,
      "fiducial/front",
      "fiducial/base",
      "base",
      "fiducial/base",
      [
        new FiducialTargetConfig(11, "pallet", 1.2, 0.8, 0.15),
        new FiducialTargetConfig(22, "dock", 0.0, 0.0, 0.0, new Pose2(-0.5, 0.0))
      ],
      0.8);
    var detections = new SensorFrame("fiducial/front",
      "camera_detections",
      "fiducial/camera",
      Int64.ofInt(1),
      Int64.ofInt(100),
      [11.0, 1.0, 0.0, 0.0, 0.95, 22.0, 2.0, 0.0, 0.0, 0.98, 99.0, 3.0, 0.0, 0.0, 0.99],
      Int64.ofInt(110),
      "fiducial/base");
    var mapped = perception.observe([detections]);
    check(mapped.pallets().length == 1
      && mapped.dockingTargets().length == 1 && Math.abs(mapped.pallets()[0].detection.pose.x - 1.5) < 1e-8
      && Math.abs(mapped.dockingTargets()[0].approachPose.x - 2.0) < 1e-8
      && mapped.detections()[0].frameId == "fiducial/base",
      "fiducial IDs map to framed pallet and dock targets");
    throws(() -> perception.observe([new SensorFrame("fiducial/front",
      "camera_detections",
      "fiducial/camera",
      Int64.ofInt(2),
      Int64.ofInt(120),
      [11.0, 1.0],
      Int64.ofInt(130))]),
      "fiducial records require complete values");
    var pixels = std.bytes.Bytes.alloc(3);
    pixels.set(0, 10);
    pixels.set(1, 20);
    pixels.set(2, 30);
    var camera = new SensorFrame("fiducial/front",
      "camera",
      "fiducial/camera",
      Int64.ofInt(3),
      Int64.ofInt(140),
      [],
      Int64.ofInt(150),
      "fiducial/base",
      null,
      null,
      "camera.clock",
      "host.clock",
      new CameraImage(1, 1, "rgb8", pixels));
    var typed = perception.observeCameraFrames([camera],
      new PortFiducialDetector([
        new FiducialMarkerObservation(11, new Pose2(1.0, 0.0), 0.95),
        new FiducialMarkerObservation(22, new Pose2(2.0, 0.0), 0.98)
      ]));
    check(typed.pallets().length == 1 && typed.dockingTargets().length == 1,
      "injected image detectors publish typed fiducial targets");
    mount.rotation = [Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5)];
    var tilted = FiducialPerception.fromRobotModel(model,
      "fiducial/front",
      "fiducial/base",
      "base",
      "fiducial/base",
      [new FiducialTargetConfig(11, "pallet", 1.2, 0.8, 0.15)]);
    var tiltedResult = tilted.observeCameraFrames([camera],
      new PortFiducialDetector([FiducialMarkerObservation.fromPose3(11, new Transform3(1.0, 0.0, 0.0), 0.95)]));
    check(tiltedResult.pallets().length == 1 && Math.abs(tiltedResult.pallets()[0].detection.pose.x - 1.5) < 1e-8
      && tiltedResult.pallets()[0].detection.frameId == "fiducial/base",
      "3D fiducial poses compose through a tilted camera mount");
  }

  /** Sensed objects are capsules along the visible surface: a flat wall is one thin segment of its own length. */
  static function testSensedShapes():Void {
    var scanner = new LidarObstaclePerception(10.0, 0.1, 0.05, 0.5, 0.1);
    // A 1.2 m wall square across the view 2 m ahead, seen by 360 rays.
    var face = [for (ray in 0...360) {
      var angle = ray * Math.PI / 180.0;
      var hit = Math.cos(angle) > 0.0 && Math.abs(2.0 * Math.tan(angle)) <= 0.6;
      hit ? 2.0 / Math.cos(angle) : 10.0;
    }];
    var scan = new SensorFrame("scan",
      "lidar",
      "base",
      Int64.ofInt(1),
      Int64.ofInt(1),
      face,
      Int64.ofInt(1),
      "base",
      null,
      null,
      "sim-clock",
      "host-clock");
    var wall = scanner.observe([scan]).obstacles();
    check(wall.length == 1 && Math.abs(wall[0].halfLengthMeters - 0.6) < 0.05
      && wall[0].radiusMeters == 0.1 && Math.abs(Math.abs(wall[0].detection.pose.yaw) - Math.PI / 2) < 0.01
      && Math.abs(wall[0].detection.pose.x - 2.0) < 0.01,
      "a flat wall seen face-on is one segment of its own length");
    // Seen from the map frame it keeps its length and turns with the robot.
    var estimate = new LocalizationState(Int64.ofInt(1),
      new Pose2(1.0, 1.0, Math.PI / 2),
      "map",
      "base",
      PoseCovariance2.zero(),
      Good,
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock");
    var inMap = new FrameAwarePerception(scanner, new FixedLocalization(estimate)).observe([scan]).obstacles();
    check(inMap.length == 1
      && Math.abs(inMap[0].halfLengthMeters - 0.6) < 0.05 && Math.abs(inMap[0].detection.pose.x - 1.0) < 0.01
      && Math.abs(inMap[0].detection.pose.y - 3.0) < 0.01 && Math.abs(Math.sin(inMap[0].detection.pose.yaw)) < 0.01,
      "a segment is carried into the map frame with its length and heading");
    // A corner is two segments.
    var corner = [for (_ in 0...360) 10.0];
    for (ray in 0...360) {
      var angle = ray * Math.PI / 180.0, c = Math.cos(angle), s = Math.sin(angle);
      var near = 10.0;
      // Walls x = 2 for y in [-0.6, 0] and y = -0.6 for x in [1.4, 2].
      if (c > 1e-6) {
        var y = 2.0 * s / c;
        if (y <= 0.0 && y >= -0.6) near = 2.0 / c;
      }
      if (s < -1e-6) {
        var x = -0.6 * c / s;
        if (x >= 1.4 && x <= 2.0) near = Math.min(near, -0.6 / s);
      }
      corner[ray] = near;
    }
    var bent = scanner.observe([new SensorFrame("scan",
      "lidar",
      "base",
      Int64.ofInt(1),
      Int64.ofInt(1),
      corner,
      Int64.ofInt(1),
      "base",
      null,
      null,
      "sim-clock",
      "host-clock")]).obstacles();
    check(bent.length == 2, 'a corner is two segments (${bent.length})');
    // On the costmap a segment blocks the cells along it and not far past its ends.
    var map = new Costmap2(new OccupancyGrid2(0.1, new Pose2(), 100, 100, "map", OccupancyCell.Free),
      0.0,
      false,
      0.0,
      0.0);
    var along = new Obstacle(new Detection("wall",
      "obstacle",
      1.0,
      new Pose2(5.0, 5.0, 0.0),
      "map",
      Int64.ofInt(1),
      Int64.ofInt(1),
      Int64.ofInt(1),
      "sim-clock",
      "host-clock"),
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
    var touched = map.revision;
    map.senseObstacles([along], null, 0.1);
    check(map.revision == touched, "an unchanged segment costs nothing");
  }
}
