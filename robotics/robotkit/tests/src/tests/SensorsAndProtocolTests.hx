package tests;

import RobotKitRuntime;
import robotkit.core.RobotCommand;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.FiredProcessEvent;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessTimedEvent;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Actuator;
import robotkit.model.ActuatorDrive.ServoDrive;
import robotkit.model.Frame;
import robotkit.model.Joint;
import robotkit.model.JointLimits;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.ProcessVelocityDrive;
import robotkit.model.RobotModel;
import robotkit.model.RobotModelCodec;
import robotkit.model.Sensor;
import robotkit.model.Transmission;
import robotkit.perception.LidarObstaclePerception;
import robotkit.protocol.BufferRef;
import robotkit.protocol.CameraFrame;
import robotkit.protocol.PixelFormat;
import robotkit.protocol.RobotFrame;
import robotkit.protocol.RobotMessageType;
import robotkit.protocol.RobotProtocol;
import robotkit.recording.ReplayRobot;
import robotkit.recording.RobotRecording;
import robotkit.remote.RemoteRobot;
import robotkit.runtime.RobotRuntimeCompiler;
import robotkit.simulation.SimulatedRobot;
import robotkit.simulation.SimulationHarness;
import robotkit.streams.CameraImage;
import spatialkit.Transform3;
import std.Int64;
import std.wire.MessagePack;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.hasDiagnostic;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.streamFrame;
import tests.RobotWorldTestSupport.streamKind;
import tests.RobotWorldTestSupport.throws;

@:access(robotkit.remote.RemoteRobot) class SensorsAndProtocolTests {
  public static function run():Int {
    return runSuite(() -> {
      testFullScan();
      testConfiguredSensors();
      testCameraFrameProtocol();
      testExternalSensorRuntime();
      testToolFeedbackSensorRuntime();
      testDiscreteNativeSensors();
      testSensorResetPublication();
      testSensorAndClockContracts();
    });
  }

  static function testFullScan():Void {
    var model = new RobotModel("full-scan");
    model.addLink(new Link("base", "link/base"));
    var scan = model.addSensor(new robotkit.model.Sensor("scan", "lidar", 0, "sensor/scan"));
    scan.rayCount = 360;
    scan.maxRange = 6.0;
    model.addSensor(new robotkit.model.Sensor("imu", "imu", 0, "sensor/imu"));
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    var simulationHarness = new SimulationHarness();
    var runtime = simulationHarness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("full-scan", runtime, "full-scan", ["base"], []);
    simulationHarness.spawnBox([2.0, 0.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    var frames = new robotkit.core.ImmutableSensorArray(robot.streams().latestFrames());
    var found:Null<SensorFrame> = null, motion:Null<SensorFrame> = null;
    for (frame in frames.toArray()) {
      if (frame.sensorId == "sensor/scan") found = frame;
      if (frame.sensorId == "sensor/imu") motion = frame;
    }
    if (found == null || motion == null) throw "the scan and the IMU are published";
    var ranges:SensorFrame = found ?? throw new Exception("Missing range frame");
    equal(ranges.values.length, 360, "a 360-ray scan keeps all its rays");
    equal(cast(motion, SensorFrame).values.length, 6, "the IMU beside it keeps its six values");
    check(Math.abs(ranges.values.get(0) - 1.75) < 1e-6, "the ray at the box reads its face");
    var hits = 0, symmetric = true;
    for (ray in 0...360) {
      if (ranges.values.get(ray) < 6.0) hits++;
      if (Math.abs(ranges.values.get(ray) - ranges.values.get((360 - ray) % 360)) > 1e-6) symmetric = false;
    }
    check(hits >= 10 && hits <= 25 && symmetric && ranges.values.get(180) == 6.0 && ranges.values.get(359) < 6.0,
      "the rays on either side of the box read it, and the rest read their full range");
    check(Math.abs(cast(motion, SensorFrame).values.get(5) - 9.81) < 1e-6,
      "the IMU's values are its own, not the scan's");
    // Values live in a shared pool, not at every sensor's worst case: the snapshot is no larger than
    // it was when eight sensors could report 64 values each (21008 bytes).
    check(rk_robot_snapshot.byteSize() <= 21008,
      "a robot snapshot is no larger than before sensors could report 360 values");
    robot.close();
    simulationHarness.dispose();
  }

  static function testConfiguredSensors():Void {
    var model = new RobotModel("configured");
    var base = model.addLink(new Link("base", "link/stable"));
    var mount = model.addFrame(new robotkit.model.Frame("mount", base, "frame/stable"));
    mount.position = [0.5, 0.0, 0.0];
    mount.rotation = [0.0, 0.0, 0.7071067811865476, 0.7071067811865476];
    var scan = model.addSensor(new robotkit.model.Sensor("scan", "lidar", 10, "sensor/scan"));
    scan.frame = mount;
    scan.rayCount = 16;
    scan.maxRange = 3.0;
    var noisy = model.addSensor(new robotkit.model.Sensor("noisy", "lidar", 10, "sensor/noisy"));
    noisy.frame = mount;
    noisy.rayCount = 16;
    noisy.maxRange = 3.0;
    noisy.noiseStddev = 0.01;
    noisy.noiseSeed = 42;
    var imu = model.addSensor(new robotkit.model.Sensor("imu", "imu", 0, "sensor/imu"));
    imu.frame = mount;
    var partial = model.addSensor(new robotkit.model.Sensor("partial", "lidar", 0, "sensor/partial"));
    partial.frame = mount;
    partial.rayCount = 3;
    partial.maxRange = 3.0;
    partial.startAngleRadians = -Math.PI * 0.5;
    partial.fieldOfViewRadians = Math.PI;
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    mount.position[0] = 100.0;
    mount.name = "renamed";
    scan.name = "renamed scan";
    model.sensors.reverse();
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("configured", runtime, "configured", ["base"], []);
    simulationHarness.spawnBox([0.5, 2.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(1));
    robot.snapshot();
    var firstFrames = robot.streams().latestFrames();
    var firstScan = streamFrame(firstFrames, "sensor/scan");
    equal(firstScan.sensorId, "sensor/scan", "compiled sensor identity survives model rename and reorder");
    equal(firstScan.frameId, "frame/stable", "configured frame identity reaches measurement");
    equal(firstScan.linkId, "link/stable", "mount link identity reaches measurement");
    equal(firstScan.mountPosition.get(0), 0.5, "mount detached from editable model");
    equal(firstScan.values.length, 16, "configured resolution reaches native scanner");
    check(Math.abs(firstScan.values.get(0) - 1.75) < 0.000001, "mounted scanner rotates and translates rays");
    equal(firstScan.values.get(8), 3.0, "configured maximum range reaches native scanner");
    // The IMU has no sample on the first tick because it needs a velocity
    // derivative, so the partial scan is the third published frame here.
    var partialScan = streamFrame(firstFrames, "sensor/partial");
    equal(partialScan.values.length, 3, "partial field of view keeps configured ray count");
    equal(partialScan.values.get(0), 3.0, "partial scan starts at configured bearing");
    check(Math.abs(partialScan.values.get(1) - 1.75) < 0.000001,
      "partial scan distributes rays across configured angular coverage");
    equal(partialScan.values.get(2), 3.0, "partial scan includes its final bearing");
    var perception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/partial", 0.1);
    throws(() -> LidarObstaclePerception.fromBlueprint(blueprint, "sensor/missing", 0.1),
      "LiDAR perception rejects unknown authored sensor IDs");
    var observations = perception.observe([partialScan]);
    equal(observations.obstacles().length, 1, "compiled LiDAR settings construct matching perception");
    check(Math.abs(observations.obstacles()[0].detection.pose.x - 1.75) < 0.000001,
      "perception ray angles match simulated scan angles");
    var noisyValue = streamFrame(firstFrames, "sensor/noisy").values.get(0);
    check(noisyValue != firstScan.values.get(0), "configured noise changes measurement");
    simulationHarness.step(Int64.ofInt(2));
    var second = robot.snapshot();
    var secondFrames = robot.streams().latestFrames();
    equal(streamFrame(secondFrames, "sensor/scan").sequence,
      firstScan.sequence,
      "slow sensor sequence held between acquisitions");
    equal(streamFrame(secondFrames, "sensor/scan").receivedTimestampNs,
      firstScan.receivedTimestampNs,
      "cached sensor receipt does not become fresh");
    equal(streamFrame(secondFrames, "sensor/scan").sourceTimestampNs,
      firstScan.sourceTimestampNs,
      "cached sensor source time preserved");
    equal(streamFrame(secondFrames, "sensor/imu").values.get(5), 9.81, "configured mounted IMU is measured");
    for (_ in 0...8) simulationHarness.step(Int64.ofInt(3));
    equal(streamFrame(robot.streams().latestFrames(), "sensor/scan").sequence,
      Int64.ofInt(2),
      "10 Hz scan updates on source-clock schedule");
    var recording = new RobotRecording();
    recording.recordSnapshot(second);
    for (frame in secondFrames) recording.recordSensor("configured", frame);
    var replay = new ReplayRobot("configured", recording);
    equal(streamFrame(replay.streams().latestFrames(), "sensor/scan").frameId,
      "frame/stable",
      "recording retains frame identity");
    equal(streamFrame(replay.streams().latestFrames(), "sensor/scan").mountPosition.get(0),
      0.5,
      "recording retains mount metadata");
    simulationHarness.reset();
    simulationHarness.step(Int64.ofInt(1));
    equal(streamFrame(robot.streams().latestFrames(), "sensor/noisy").values.get(0),
      noisyValue,
      "reset repeats seeded noise deterministically");
    robot.close();
    simulationHarness.dispose();
    replay.close();
    scan.rayCount = 361;
    mount.rotation = [0.0, 0.0, 0.0, 0.0];
    noisy.updateRate = -1.0;
    var diagnostics = RobotRuntimeCompiler.validate(model, new robotkit.profile.RobotProfile());
    check(hasDiagnostic(diagnostics, "RK_SENSOR_SCAN"), "oversized scans rejected before native lowering");
    scan.rayCount = 16;
    partial.fieldOfViewRadians = Math.PI * 2.1;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(model, new robotkit.profile.RobotProfile()), "RK_SENSOR_SCAN"),
      "LiDAR angular coverage beyond one revolution is rejected");
    partial.fieldOfViewRadians = Math.PI;
    check(hasDiagnostic(diagnostics, "RK_FRAME_POSE"), "non-unit mount rotations rejected");
    check(hasDiagnostic(diagnostics, "RK_SENSOR_RATE"), "negative sample rates rejected");
  }

  static function testCameraFrameProtocol():Void {
    var pixels = std.bytes.Bytes.alloc(12);
    for (index in 0...pixels.length) pixels.set(index, index + 1);
    var metadata = new CameraFrame(Int64.ofInt(42),
      "camera/front",
      "camera",
      "robot/base/camera",
      Int64.ofInt(8),
      Int64.ofInt(100),
      Int64.ofInt(105),
      2,
      2,
      PixelFormat.RGB8,
      null,
      "base",
      [0.2, 0.0, 0.8],
      [0.0, 0.0, 0.0, 1.0],
      "robot.boot-1",
      "sensor.monotonic");
    var outgoing = RobotProtocol.cameraFrame(metadata, pixels, Int64.ofInt(7), Int64.ofInt(8), Int64.ofInt(110));
    equal(outgoing.attachments.length, 1, "camera frame stores pixels in a separate RobotFrame attachment");
    equal(metadata.pixels.length, 0, "camera frame encoding does not mutate caller-owned metadata");
    var decoded = RobotProtocol.decodeCameraFrame(RobotFrame.decode(outgoing.encode()));
    equal(decoded.frame.robotId, Int64.ofInt(42), "camera protocol preserves robot identity");
    equal(decoded.frame.sensorId, "camera/front", "camera protocol preserves sensor identity");
    equal(decoded.frame.frameId, "robot/base/camera", "camera protocol preserves frame identity");
    equal(decoded.frame.sequence, Int64.ofInt(8), "camera protocol preserves sensor sequence");
    equal(decoded.frame.sourceClockId, "robot.boot-1", "camera protocol preserves source clock");
    equal(decoded.frame.receivedClockId, "sensor.monotonic", "camera protocol preserves receipt clock");
    equal(decoded.frame.mountPosition[0], 0.2, "camera protocol preserves sensor mount");
    var received = decoded.pixels();
    equal(received.length, pixels.length, "camera protocol resolves the complete attachment");
    for (index in 0...pixels.length) equal(received.get(index),
      index + 1,
      "camera protocol preserves pixel byte $index");
    outgoing.attachments[0].set(0, 255);
    equal(decoded.pixels().get(0), 1, "decoded camera pixels own a copy independent of the frame attachment");
    var remote = new RemoteRobot("camera-remote");
    remote.onCamera(decoded);
    var remoteSensors = remote.streams().latestFrames();
    equal(remoteSensors.length, 1, "remote robot publishes received camera as a sensor frame");
    equal(remoteSensors[0].sensorId, "camera/front", "remote camera keeps sensor identity");
    equal(remoteSensors[0].values.length, 0, "remote camera does not invent scalar readings");
    var remoteImage = remoteSensors[0].image;
    check(remoteImage != null, "remote sensor frame includes the camera image");
    if (remoteImage != null) {
      equal(remoteImage.width, 2, "remote camera retains image dimensions");
      equal(remoteImage.bytes().get(5), 6, "remote camera retains image bytes");
    }
    equal(remoteSensors[0].sourceClockId, "robot.boot-1", "remote camera retains the source clock");
    equal(remoteSensors[0].receivedClockId,
      "robotkit.monotonic",
      "remote camera stamps receipt time with the local monotonic clock");

    var padded = std.bytes.Bytes.alloc(16);
    for (index in 0...12) padded.set(index + 2, index + 21);
    var offsetMetadata = new CameraFrame(Int64.ofInt(42),
      "camera/offset",
      "camera",
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      2,
      2,
      PixelFormat.RGB8,
      new BufferRef(0, 2, 12),
      "base");
    var offsetFrame = new RobotFrame(RobotMessageType.CameraFrame, MessagePack.encode(offsetMetadata), 0, [padded]);
    equal(RobotProtocol.decodeCameraFrame(offsetFrame).pixels().get(0),
      21,
      "camera protocol resolves a valid byte range inside an attachment");

    throws(() -> RobotProtocol.cameraFrame(new CameraFrame(Int64.ofInt(42),
      "camera/bad",
      "camera",
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      2,
      2,
      PixelFormat.RGB8),
      std.bytes.Bytes.alloc(11)),
      "camera protocol rejects pixel lengths inconsistent with dimensions");
    var outside = new CameraFrame(Int64.ofInt(42),
      "camera/outside",
      "camera",
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      2,
      2,
      PixelFormat.RGB8,
      new BufferRef(0, 8, 12));
    throws(() -> RobotProtocol.decodeCameraFrame(new RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(outside),
      0,
      [std.bytes.Bytes.alloc(16)])),
      "camera protocol rejects buffer ranges outside their attachments");
    var missing = new CameraFrame(Int64.ofInt(42),
      "camera/missing",
      "camera",
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      2,
      2,
      PixelFormat.RGB8,
      new BufferRef(1, 0, 12));
    throws(() -> RobotProtocol.decodeCameraFrame(new RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(missing),
      0,
      [std.bytes.Bytes.alloc(12)])),
      "camera protocol rejects references to missing attachments");
    var wrongLength = new CameraFrame(Int64.ofInt(42),
      "camera/wrong-size",
      "camera",
      "camera-frame",
      Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      2,
      2,
      PixelFormat.RGB8,
      new BufferRef(0, 0, 11));
    throws(() -> RobotProtocol.decodeCameraFrame(new RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(wrongLength),
      0,
      [std.bytes.Bytes.alloc(11)])),
      "camera protocol rejects malformed raw image dimensions on receipt");
  }

  static function testExternalSensorRuntime():Void {
    var model = new RobotModel("external-sensor robot");
    var base = model.addLink(new Link("base", "external/base"));
    var cameraMount = model.addFrame(new Frame("front camera", base, "external/front-optical"));
    cameraMount.position = [0.15, 0.02, 0.7];
    var camera = model.addSensor(new Sensor("front camera", "camera", 30.0, "sensor/front-camera"));
    camera.frame = cameraMount;
    var antennaMount = model.addFrame(new Frame("gnss antenna", base, "external/antenna"));
    antennaMount.position = [-0.2, 0.0, 1.1];
    var gnss = model.addSensor(new Sensor("gnss", "gnss_pose", 10.0, "sensor/gnss"));
    gnss.frame = antennaMount;
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    equal(blueprint.externalSensorLayout().length,
      2,
      "model compilation keeps camera and GNSS sensors outside the native runtime");
    equal(blueprint.nativeSensorLayout().length,
      3,
      "a robot with only external sensors keeps the native runtime's default slots");
    check(blueprint.sensorById("sensor/gnss") != null && blueprint.sensorById("imu") != null,
      "compiled identity resolves both default native and authored external sensors");

    var simulationHarness = new SimulationHarness();


    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("external-sensors", runtime, model.name, [base.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    var nativeCount = robot.streams().latestFrames().length;
    var pixels = std.bytes.Bytes.alloc(6);
    for (index in 0...pixels.length) pixels.set(index, index + 31);
    runtime.publishCameraFrame("sensor/front-camera",
      new CameraImage(2, 1, "rgb8", pixels),
      Int64.ofInt(1),
      Int64.ofInt(100),
      "camera.boot-3");
    pixels.set(0, 255);
    runtime.publishSensorFrame("sensor/gnss", [48.1, 11.5, 0.3], Int64.ofInt(1), Int64.ofInt(100), "gnss.receiver");
    robot.snapshot();
    equal(robot.streams().latestFrames().length,
      nativeCount + 2,
      "external frames merge with native sensors without a physics step");
    var cameraFrame:Null<SensorFrame> = null;
    var gnssFrame:Null<SensorFrame> = null;
    for (sensor in robot.streams().latestFrames()) {
      if (sensor.sensorId == "sensor/front-camera") cameraFrame = sensor;
      if (sensor.sensorId == "sensor/gnss") gnssFrame = sensor;
    }
    if (cameraFrame == null || gnssFrame == null) throw "external frames are missing";
    var cameraSample:SensorFrame = cameraFrame ?? throw new Exception("Missing camera sample");
    var gnssSample:SensorFrame = gnssFrame ?? throw new Exception("Missing gnss sample");
    check(cameraSample.frameId == "external/front-optical" && cameraSample.linkId == "external/base"
      && cameraSample.mountPosition.get(2) == 0.7 && cameraSample.sourceClockId == "camera.boot-3",
      "the runtime stamps the authored camera mount and keeps the source clock");
    var image = cameraSample.image;
    check(image != null && image.width == 2 && image.bytes().get(0) == 31,
      "a published camera image is owned by the frame");
    check(gnssSample.frameId == "external/antenna" && gnssSample.values.get(0) == 48.1 && gnssSample.image == null,
      "a GNSS fix carries its values at the authored antenna mount");
    throws(() -> runtime.publishCameraFrame("sensor/missing",
      new CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("x")),
      Int64.ofInt(2),
      Int64.ofInt(101)),
      "externally sourced");
    throws(() -> runtime.publishSensorFrame("imu", [0.0, 0.0, 0.0], Int64.ofInt(2), Int64.ofInt(101), "imu"),
      "externally sourced");
    throws(() -> runtime.publishCameraFrame("sensor/front-camera",
      new CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("x")),
      Int64.ofInt(1),
      Int64.ofInt(101)),
      "stale sequence");
    throws(() -> runtime.publishSensorFrame("sensor/gnss",
      [48.1, 11.5],
      Int64.ofInt(2),
      Int64.ofInt(101),
      "gnss.receiver"),
      "latitude, longitude, and yaw");
    throws(() -> runtime.publishSensorFrame("sensor/front-camera",
      [],
      Int64.ofInt(2),
      Int64.ofInt(101),
      "camera.boot-3"),
      "requires an image");
    throws(() -> new CameraImage(2, 2, "rgb8", std.bytes.Bytes.alloc(5)), "does not match its dimensions");
    runtime.publishCameraFrame("sensor/front-camera",
      new CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("y")),
      Int64.ofInt(2),
      Int64.ofInt(102),
      "camera.boot-3");
    var updated = 0;
    for (sensor in robot.streams().latestFrames()) if (sensor.sensorId
      == "sensor/front-camera") updated = Int64.toInt(sensor.sequence);
    equal(updated, 2, "the simulated robot observes an image update without a physics step");
    robot.close();
    simulationHarness.dispose();
  }

  static function testToolFeedbackSensorRuntime():Void {
    var model = new RobotModel("tool feedback robot");
    var base = model.addLink(new Link("base", "tool-feedback/base"));
    var contact = model.addSensor(new Sensor("cup contact", "tool_contact", 0.0, "tool-feedback/contact"));
    var pressure = model.addSensor(new Sensor("cup pressure", "tool_vacuum_kpa", 0.0, "tool-feedback/pressure"));
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    equal(blueprint.externalSensorLayout().length,
      2,
      "tool contact and vacuum pressure compile as external sensor inputs");
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("tool-feedback", runtime, model.name, [base.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    var tool = new robotkit.tool.ToolRuntime(new robotkit.tool.Tool("cup", "cup",
      Transform3.identity()),
      new robotkit.tool.SimulatedGripper(),
      new robotkit.tool.SimulatedVacuum());
    tool.bindGripper("cup.close");
    tool.bindVacuum("cup.vacuum");
    var selection = new robotkit.tool.ToolRuntimeSelection();
    var adapter = new robotkit.tool.SimulatedToolSensorAdapter(selection);
    adapter.bindGripperContact(tool, contact.id);
    adapter.bindVacuumPressure(tool, pressure.id);
    selection.select(tool, Int64.ofInt(3));
    selection.apply(new FiredProcessEvent(Int64.ofInt(1),
      "cup.close",
      ProcessEventValue.Digital(true),
      Int64.ofInt(3),
      Int64.ofInt(3),
      1));
    selection.apply(new FiredProcessEvent(Int64.ofInt(1),
      "cup.vacuum",
      ProcessEventValue.Digital(true),
      Int64.ofInt(3),
      Int64.ofInt(3),
      1));
    runtime.publishSensorFrame(contact.id, [1.0], Int64.ofInt(1), Int64.ofInt(4), "robotkit.monotonic");
    runtime.publishSensorFrame(pressure.id, [45.0], Int64.ofInt(1), Int64.ofInt(4), "robotkit.monotonic");
    equal(adapter.applySnapshot(robot.snapshot()),
      2,
      "published tool sensor frames reach the selected tool through the robot snapshot");
    var toolGripper = tool.gripper;
    var toolVacuum = tool.vacuum;
    check(toolGripper != null && toolVacuum != null && toolGripper.isGrasped() && toolVacuum.isHolding(),
      "published contact and vacuum pressure confirm the pickup");
    runtime.publishSensorFrame(contact.id, [0.0], Int64.ofInt(2), Int64.ofInt(5), "robotkit.monotonic");
    runtime.publishSensorFrame(pressure.id, [10.0], Int64.ofInt(2), Int64.ofInt(5), "robotkit.monotonic");
    equal(adapter.applySnapshot(robot.snapshot()), 2, "later tool sensor frames update the selected tool");
    check(toolGripper != null && toolVacuum != null && !toolGripper.isGrasped() && !toolVacuum.isHolding(),
      "lost contact and vacuum pressure clear the pickup");
    throws(() -> runtime.publishSensorFrame(contact.id, [0.5], Int64.ofInt(3), Int64.ofInt(6),
      "robotkit.monotonic"),
      "one digital value");
    throws(() -> runtime.publishSensorFrame(pressure.id, [-1.0], Int64.ofInt(3), Int64.ofInt(6),
      "robotkit.monotonic"),
      "non-negative kPa");
    selection.select(null, Int64.ofInt(6));
    runtime.publishSensorFrame(contact.id, [1.0], Int64.ofInt(3), Int64.ofInt(7), "robotkit.monotonic");
    equal(adapter.applySnapshot(robot.snapshot()), 0, "tool sensor frames do not update a detached tool");
    robot.close();
    simulationHarness.dispose();
  }

  static function testDiscreteNativeSensors():Void {
    var model = new RobotModel("discrete-process-sensors");
    var base = model.addLink(new Link("base", "link/base"));
    var carriage = model.addLink(new Link("carriage", "link/carriage"));
    var spindle = model.addLink(new Link("spindle", "link/spindle"));
    var slideJoint = new Joint("slide", JointType.Prismatic, base, carriage, "joint/slide");
    slideJoint.axis = [0.0, 0.0, 1.0];
    slideJoint.limits = new robotkit.model.JointLimits(-1.0, 1.0, 1.0, 1000.0);
    model.addJoint(slideJoint);
    var spindleJoint = new Joint("spindle", JointType.Continuous, base, spindle, "joint/spindle");
    spindleJoint.axis = [0.0, 0.0, 1.0];
    spindleJoint.limits = new robotkit.model.JointLimits(-100.0, 100.0, 10.0, 1000.0);
    model.addJoint(spindleJoint);
    var spindleActuator = new Actuator("spindle-drive",
      5.0,
      20.0,
      Transmission.SimpleTransmission(spindleJoint.id, 1.0, 0.0));
    spindleActuator.drive = new ServoDrive(2.0, 5.0, 10.0, 20.0, 0.001, 1000.0);
    spindleActuator.processVelocity = new ProcessVelocityDrive("spindle.speed", "spindle.direction", 1.0);
    model.addActuator(spindleActuator);

    var closed = model.addSensor(new robotkit.model.Sensor("door-closed", "joint_switch", 0, "sensor/door-closed"));
    closed.joint = slideJoint.id;
    closed.windowLower = 0.1;
    closed.windowUpper = 0.2;
    closed.hysteresis = 0.05;
    var atSpeed = model.addSensor(new robotkit.model.Sensor("spindle-at-speed",
      "at_speed",
      0,
      "sensor/spindle-at-speed"));
    atSpeed.joint = spindleJoint.id;
    atSpeed.windowLower = 0.25;
    var presenceFrame = model.addFrame(new robotkit.model.Frame("sensor-face", base, "frame/sensor-face"));
    presenceFrame.position = [0.0, 0.0, 0.5];
    var presence = model.addSensor(new robotkit.model.Sensor("stock-present", "presence", 0, "sensor/stock-present"));
    presence.frame = presenceFrame;
    presence.maxRange = 3.0;

    var simulationHarness = new SimulationHarness(0.01);
    var blueprint = RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile());
    check(blueprint.velocityDrives.length == 1 && blueprint.channels.length == 2,
      "process spindle compiles to typed analog speed and direction channels");
    var encoded = RobotModelCodec.encode(model);
    var restored = RobotModelCodec.decode(encoded).actuators[0].processVelocity;
    check(RobotModelCodec.VERSION == RobotModel.CURRENT_VERSION
      && restored != null && restored.speedChannel == "spindle.speed"
      && restored.directionChannel == "spindle.direction" && Math.abs(restored.radiansPerSpeedUnit - 1.0) < 1e-9,
      "Current RobotModel preserves the typed spindle process binding");
    // A zone input's field is the union of its boxes; the codec and compiler keep and check every one.
    var zoneModel = RobotModelCodec.decode(encoded);
    var zone = zoneModel.addSensor(new robotkit.model.Sensor("cell-zone", "zone_input", 0, "sensor/cell-zone"));
    zone.zoneBoxes = [0.0, 0.0, 0.5, 0.2, 0.2, 0.2, 0.6, 0.0, 0.1, 0.1, 0.05, 0.05];
    var zoneRestored = RobotModelCodec.decode(RobotModelCodec.encode(zoneModel));
    var restoredZone = [for (sensor in zoneRestored.sensors) if (sensor.kind == "zone_input") sensor];
    check(restoredZone.length == 1 && restoredZone[0].zoneBoxes != null
      && restoredZone[0].zoneBoxes.length == 12 && restoredZone[0].zoneBoxes[6] == 0.6,
      "a zone input keeps both of its boxes through the model codec");
    var zoneLayout = [for (sensor in RobotRuntimeCompiler.compile(zoneRestored,
      new robotkit.profile.RobotProfile()).externalSensorLayout()) if (sensor.kind == "zone_input") sensor];
    check(zoneLayout.length == 1 && zoneLayout[0].zoneBoxes != null && zoneLayout[0].zoneBoxes.length == 12,
      "a compiled zone input carries every box to the runtime");
    zone.zoneBoxes = [0.0, 0.0, 0.5, 0.2, 0.0, 0.2];
    throws(() -> RobotRuntimeCompiler.compile(zoneModel, new robotkit.profile.RobotProfile()),
      "a zone box needs three positive half extents");
    zone.zoneBoxes = null;
    throws(() -> RobotModelCodec.encode(zoneModel), "a zone input needs boxes");
    var runtime = simulationHarness.simulation.addRobot(blueprint);
    var robot = new SimulatedRobot("discrete-process-sensors",
      runtime,
      "discrete-process-sensors",
      ["base", "carriage", "spindle"],
      ["slide", "spindle"]);
    function value(snapshot:RobotSnapshot, id:String):Float {
      for (index in 0...snapshot.sensors.length) {
        var sample = snapshot.sensors.get(index);
        if (sample.sensorId == id) return sample.values.get(0);
      }
      throw 'Missing native sensor $id';
    }

    simulationHarness.step(Int64.ofInt(1));
    var snapshot = robot.snapshot();
    equal(value(snapshot, "sensor/stock-present"), 0.0, "presence starts clear when its connector face sees no object");
    simulationHarness.spawnBox([0.0, 0.0, 2.0], [0.2, 0.2, 0.2]);
    simulationHarness.step(Int64.ofInt(2));
    snapshot = robot.snapshot();
    equal(value(snapshot, "sensor/stock-present"), 0.0, "presence ignores a static prop directly in front of its face");
    simulationHarness.spawnBox([0.5, 0.0, 2.0], [0.2, 0.2, 0.2], true, 1.0);
    simulationHarness.step(Int64.ofInt(3));
    snapshot = robot.snapshot();
    equal(value(snapshot, "sensor/stock-present"),
      1.0,
      "presence reports an offset free box inside the connector volume");

    runtime.submitPosition(0, 0.15, 1);
    for (tick in 4...33) simulationHarness.step(Int64.ofInt(tick));
    snapshot = robot.snapshot();
    equal(value(snapshot, "sensor/door-closed"), 1.0, "joint switch closes inside its authored position window");
    runtime.submitPosition(0, 0.23, 2);
    for (tick in 33...63) simulationHarness.step(Int64.ofInt(tick));
    equal(value(robot.snapshot(), "sensor/door-closed"),
      1.0,
      "joint switch hysteresis holds its state just outside the window");
    runtime.submitPosition(0, 0.27, 3);
    for (tick in 63...93) simulationHarness.step(Int64.ofInt(tick));
    equal(value(robot.snapshot(), "sensor/door-closed"),
      0.0,
      "joint switch opens after crossing its hysteresis boundary");

    var spinSegment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(400000000), [[0.27, 0.0], [0.0, 0.0]]);
    runtime.submitPlan(new ExecutionPlanSubmission(Int64.ofInt(1300),
      Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision),
      RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
      | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS,
      [0.27, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [spinSegment],
      null,
      null,
      null,
      null,
      null,
      true,
      [
        new ProcessTimedEvent(Int64.ofInt(0), "spindle.speed", ProcessEventValue.Analog(5.0)),
        new ProcessTimedEvent(Int64.ofInt(0), "spindle.direction", ProcessEventValue.Analog(1.0)),
        new ProcessTimedEvent(Int64.ofInt(200000000), "spindle.speed", ProcessEventValue.Analog(8.0))
      ]),
      4);
    for (tick in 94...104) simulationHarness.step(Int64.ofInt(tick));
    var firstSpeed = robot.snapshot().velocities.get(1);
    var firstAtSpeed = value(robot.snapshot(), "sensor/spindle-at-speed");
    check(Math.abs(firstSpeed - 5.0) < 1e-3 && firstAtSpeed == 1.0,
      'at-speed follows the lower commanded speed: velocity=$firstSpeed signal=$firstAtSpeed');
    for (tick in 104...125) simulationHarness.step(Int64.ofInt(tick));
    var secondSpeed = robot.snapshot().velocities.get(1);
    var secondAtSpeed = value(robot.snapshot(), "sensor/spindle-at-speed");
    check(Math.abs(secondSpeed - 8.0) < 1e-3 && secondAtSpeed == 1.0,
      'at-speed follows an upward spindle command change: velocity=$secondSpeed signal=$secondAtSpeed');
    robot.close();
    simulationHarness.dispose();
  }

  static function testSensorResetPublication():Void {
    var model = new RobotModel("sensor-reset");
    model.addLink(new Link("base"));
    var simulationHarness = new SimulationHarness();

    var simulation = simulationHarness.simulation;
    var runtime = simulation.addRobot(RobotRuntimeCompiler.compile(model, new robotkit.profile.RobotProfile()));
    var robot = new SimulatedRobot("sensor-reset", runtime, "sensor-reset", ["base"], []);
    simulationHarness.spawnBox([2.0, 0.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(100));
    var before = robot.snapshot();
    var beforeScan = streamKind(robot.streams().latestFrames(), "lidar");
    equal(beforeScan.values.get(0), 1.75, "adapter exposes scene ray distance");
    simulationHarness.reset();
    simulationHarness.teleportRobot(0, [1.0, 0.0, 0.0]);
    simulationHarness.step(Int64.ofInt(100));
    var after = robot.snapshot();
    equal(after.sourceSequence, before.sourceSequence, "reset repeats source sequence");
    equal(streamKind(robot.streams().latestFrames(), "lidar").values.get(0),
      0.75,
      "adapter refreshes sensors even when reset repeats sequence");
    equal(beforeScan.values.get(0), 1.75, "old sensor snapshot survives reset");
    simulationHarness.step(Int64.ofInt(200));
    equal(robot.streams().latestFrames().length, 3, "second sample publishes measured IMU");
    var rejected = false;
    try robot.submit(RobotCommand.JointTargets([robotkit.core.JointTarget.position(0,
      0.0)], Int64.ofInt(100))) catch (_:Exception) rejected = true;
    check(rejected, "simulation never silently ignores an unsupported deadline");
    robot.close();
    simulationHarness.dispose();
  }

  static function testSensorAndClockContracts():Void {
    var input = [0.0, 0.0, 0.0, 0.0, 0.0, 9.81];
    var sourceFrames = [
      new SensorFrame("enc", "joint_encoder", "base", Int64.ofInt(2), Int64.ofInt(3), [], Int64.ofInt(4)),
      new SensorFrame("imu", "imu", "base", Int64.ofInt(2), Int64.ofInt(3), input, Int64.ofInt(4)),
      new SensorFrame("lidar", "lidar", "base", Int64.ofInt(2), Int64.ofInt(3), [for (_ in 0...8) 2.0], Int64.ofInt(4))
    ];
    var snapshot = new robotkit.runtime.RobotSnapshot(Int64.ofInt(1),
      Int64.ofInt(2),
      Int64.ofInt(3),
      0,
      0,
      1,
      0,
      [],
      [],
      [],
      Int64.ofInt(4),
      sourceFrames);
    input[5] = -1.0;
    equal(snapshot.sensors.get(1).values.get(5), 9.81, "runtime sensor payload owns a copy");
    var copy = snapshot.withRobotId(Int64.ofInt(5));
    var frames = robotkit.core.RobotSensorFrames.fromRuntimeSnapshot(copy);
    equal(frames.length, 3, "runtime projection preserves valid measurements");
    var mutable = frames[1].values.toArray();
    mutable[5] = 0.0;
    equal(frames[1].values.get(5), 9.81, "sensor frames expose defensive copies");
    equal(frames[1].receivedTimestampNs, Int64.ofInt(4), "projection preserves receive time");
    var absent = new robotkit.runtime.RobotSnapshot(Int64.ofInt(1),
      Int64.ofInt(0),
      Int64.ofInt(999),
      0,
      0,
      1,
      0,
      [],
      [],
      []);
    equal(absent.receivedTimestampNs, Int64.ofInt(0), "unknown receipt is not source time");
    equal(robotkit.core.RobotSensorFrames.fromRuntimeSnapshot(absent).length,
      0,
      "endpoints without sensors do not fabricate IMU or LiDAR");
    var intents = new robotkit.behavior.IntentBuffer();
    intents.publish(new robotkit.behavior.JointTargetIntent(0, 1, 0.5, Int64.ofInt(100)));
    check(intents.current(Int64.ofInt(99)) != null, "intent valid before local deadline");
    equal(intents.current(Int64.ofInt(100)), null, "intent expires exactly at local deadline");
  }
}
