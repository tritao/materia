package tests;

import RobotKitRuntime;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Actuator;
import materia.robot.model.ActuatorDrive.ServoDrive;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointLimits;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.ProcessVelocityDrive;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.model.Sensor;
import materia.robot.model.Transmission;
import materia.robot.perception.LidarObstaclePerception;
import materia.robot.protocol.BufferRef;
import materia.robot.protocol.CameraFrame;
import materia.robot.protocol.PixelFormat;
import materia.robot.protocol.RobotFrame;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.RobotProtocol;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.remote.RemoteRobot;
import materia.robot.runtime.RobotRuntimeCompiler;
import materia.robot.simulation.SimulatedRobot;
import materia.robot.simulation.SimulationHarness;
import materia.robot.streams.CameraImage;
import materia.spatial.Transform3;
import std.Int64;
import std.wire.MessagePack;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.hasDiagnostic;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.streamFrame;
import tests.RobotWorldTestSupport.streamKind;
import tests.RobotWorldTestSupport.throws;

@:access(materia.robot.remote.RemoteRobot) class SensorsAndProtocolTests {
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
    final model = RobotModel("full-scan");
    model.addLink(Link("base", "link/base"));
    final scan = model.addSensor(Sensor("scan", "lidar", 0, "sensor/scan"));
    scan.rayCount = 360;
    scan.maxRange = 6.0;
    model.addSensor(Sensor("imu", "imu", 0, "sensor/imu"));
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    final simulationHarness = SimulationHarness();
    final runtime = simulationHarness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("full-scan", runtime, "full-scan", ["base"], []);
    simulationHarness.spawnBox([2.0, 0.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    final frames = materia.robot.core.ImmutableSensorArray(robot.streams().latestFrames());
    var found:Null<SensorFrame> = null;
    var motion:Null<SensorFrame> = null;
    for (frame in frames.toArray()) {
      if (frame.sensorId == "sensor/scan") found = frame;
      if (frame.sensorId == "sensor/imu") motion = frame;
    }
    if (found == null || motion == null) throw "the scan and the IMU are published";
    final ranges:SensorFrame = found ?? throw Exception("Missing range frame");
    equal(ranges.values.length, 360, "a 360-ray scan keeps all its rays");
    equal(cast(motion, SensorFrame).values.length, 6, "the IMU beside it keeps its six values");
    check(Math.abs(ranges.values.get(0) - 1.75) < 1e-6, "the ray at the box reads its face");
    var hits = 0;
    var symmetric = true;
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
    final model = RobotModel("configured");
    final base = model.addLink(Link("base", "link/stable"));
    final mount = model.addFrame(Frame("mount", base, "frame/stable"));
    mount.position = [0.5, 0.0, 0.0];
    mount.rotation = [0.0, 0.0, 0.7071067811865476, 0.7071067811865476];
    final scan = model.addSensor(Sensor("scan", "lidar", 10, "sensor/scan"));
    scan.frame = mount;
    scan.rayCount = 16;
    scan.maxRange = 3.0;
    final noisy = model.addSensor(Sensor("noisy", "lidar", 10, "sensor/noisy"));
    noisy.frame = mount;
    noisy.rayCount = 16;
    noisy.maxRange = 3.0;
    noisy.noiseStddev = 0.01;
    noisy.noiseSeed = 42;
    final imu = model.addSensor(Sensor("imu", "imu", 0, "sensor/imu"));
    imu.frame = mount;
    final partial = model.addSensor(Sensor("partial", "lidar", 0, "sensor/partial"));
    partial.frame = mount;
    partial.rayCount = 3;
    partial.maxRange = 3.0;
    partial.startAngleRadians = -Math.PI * 0.5;
    partial.fieldOfViewRadians = Math.PI;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    mount.position[0] = 100.0;
    mount.name = "renamed";
    scan.name = "renamed scan";
    model.sensors.reverse();
    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("configured", runtime, "configured", ["base"], []);
    simulationHarness.spawnBox([0.5, 2.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(1));
    robot.snapshot();
    final firstFrames = robot.streams().latestFrames();
    final firstScan = streamFrame(firstFrames, "sensor/scan");
    equal(firstScan.sensorId, "sensor/scan", "compiled sensor identity survives model rename and reorder");
    equal(firstScan.frameId, "frame/stable", "configured frame identity reaches measurement");
    equal(firstScan.linkId, "link/stable", "mount link identity reaches measurement");
    equal(firstScan.mountPosition.get(0), 0.5, "mount detached from editable model");
    equal(firstScan.values.length, 16, "configured resolution reaches native scanner");
    check(Math.abs(firstScan.values.get(0) - 1.75) < 0.000001, "mounted scanner rotates and translates rays");
    equal(firstScan.values.get(8), 3.0, "configured maximum range reaches native scanner");
    // The IMU has no sample on the first tick because it needs a velocity
    // derivative, so the partial scan is the third published frame here.
    final partialScan = streamFrame(firstFrames, "sensor/partial");
    equal(partialScan.values.length, 3, "partial field of view keeps configured ray count");
    equal(partialScan.values.get(0), 3.0, "partial scan starts at configured bearing");
    check(Math.abs(partialScan.values.get(1) - 1.75) < 0.000001,
      "partial scan distributes rays across configured angular coverage");
    equal(partialScan.values.get(2), 3.0, "partial scan includes its final bearing");
    final perception = LidarObstaclePerception.fromBlueprint(blueprint, "sensor/partial", 0.1);
    throws(() -> LidarObstaclePerception.fromBlueprint(blueprint, "sensor/missing", 0.1),
      "LiDAR perception rejects unknown authored sensor IDs");
    final observations = perception.observe([partialScan]);
    equal(observations.obstacles().length, 1, "compiled LiDAR settings construct matching perception");
    check(Math.abs(observations.obstacles()[0].detection.pose.x - 1.75) < 0.000001,
      "perception ray angles match simulated scan angles");
    final noisyValue = streamFrame(firstFrames, "sensor/noisy").values.get(0);
    check(noisyValue != firstScan.values.get(0), "configured noise changes measurement");
    simulationHarness.step(Int64.ofInt(2));
    final second = robot.snapshot();
    final secondFrames = robot.streams().latestFrames();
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
    final recording = RobotRecording();
    recording.recordSnapshot(second);
    for (frame in secondFrames) recording.recordSensor("configured", frame);
    final replay = ReplayRobot("configured", recording);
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
    final diagnostics = RobotRuntimeCompiler.validate(model, materia.robot.profile.RobotProfile());
    check(hasDiagnostic(diagnostics, "RK_SENSOR_SCAN"), "oversized scans rejected before native lowering");
    scan.rayCount = 16;
    partial.fieldOfViewRadians = Math.PI * 2.1;
    check(hasDiagnostic(RobotRuntimeCompiler.validate(model, materia.robot.profile.RobotProfile()), "RK_SENSOR_SCAN"),
      "LiDAR angular coverage beyond one revolution is rejected");
    partial.fieldOfViewRadians = Math.PI;
    check(hasDiagnostic(diagnostics, "RK_FRAME_POSE"), "non-unit mount rotations rejected");
    check(hasDiagnostic(diagnostics, "RK_SENSOR_RATE"), "negative sample rates rejected");
  }

  static function testCameraFrameProtocol():Void {
    final pixels = std.bytes.Bytes.alloc(12);
    for (index in 0...pixels.length) pixels.set(index, index + 1);
    final metadata = CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/front",
      kind: "camera",
      frameId: "robot/base/camera",
      sequence: Int64.ofInt(8),
      sourceTimestampNs: Int64.ofInt(100),
      receivedTimestampNs: Int64.ofInt(105),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8,
      linkId: "base",
      mountPosition: [0.2, 0.0, 0.8],
      mountRotation: [0.0, 0.0, 0.0, 1.0],
      sourceClockId: "robot.boot-1",
      receivedClockId: "sensor.monotonic"
    });
    final outgoing = RobotProtocol.cameraFrame(metadata, pixels, Int64.ofInt(7), Int64.ofInt(8), Int64.ofInt(110));
    equal(outgoing.attachments.length, 1, "camera frame stores pixels in a separate RobotFrame attachment");
    equal(metadata.pixels.length, 0, "camera frame encoding does not mutate caller-owned metadata");
    final decoded = RobotProtocol.decodeCameraFrame(RobotFrame.decode(outgoing.encode()));
    equal(decoded.frame.robotId, Int64.ofInt(42), "camera protocol preserves robot identity");
    equal(decoded.frame.sensorId, "camera/front", "camera protocol preserves sensor identity");
    equal(decoded.frame.frameId, "robot/base/camera", "camera protocol preserves frame identity");
    equal(decoded.frame.sequence, Int64.ofInt(8), "camera protocol preserves sensor sequence");
    equal(decoded.frame.sourceClockId, "robot.boot-1", "camera protocol preserves source clock");
    equal(decoded.frame.receivedClockId, "sensor.monotonic", "camera protocol preserves receipt clock");
    equal(decoded.frame.mountPosition[0], 0.2, "camera protocol preserves sensor mount");
    final received = decoded.pixels();
    equal(received.length, pixels.length, "camera protocol resolves the complete attachment");
    for (index in 0...pixels.length) {
      equal(received.get(index),
        index + 1,
        "camera protocol preserves pixel byte $index");
    }
    outgoing.attachments[0].set(0, 255);
    equal(decoded.pixels().get(0), 1, "decoded camera pixels own a copy independent of the frame attachment");
    final remote = RemoteRobot("camera-remote");
    remote.onCamera(decoded);
    final remoteSensors = remote.streams().latestFrames();
    equal(remoteSensors.length, 1, "remote robot publishes received camera as a sensor frame");
    equal(remoteSensors[0].sensorId, "camera/front", "remote camera keeps sensor identity");
    equal(remoteSensors[0].values.length, 0, "remote camera does not invent scalar readings");
    final remoteImage = remoteSensors[0].image;
    check(remoteImage != null, "remote sensor frame includes the camera image");
    if (remoteImage != null) {
      equal(remoteImage.width, 2, "remote camera retains image dimensions");
      equal(remoteImage.bytes().get(5), 6, "remote camera retains image bytes");
    }
    equal(remoteSensors[0].sourceClockId, "robot.boot-1", "remote camera retains the source clock");
    equal(remoteSensors[0].receivedClockId,
      "robotkit.monotonic",
      "remote camera stamps receipt time with the local monotonic clock");

    final padded = std.bytes.Bytes.alloc(16);
    for (index in 0...12) padded.set(index + 2, index + 21);
    final offsetMetadata = CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/offset",
      kind: "camera",
      frameId: "camera-frame",
      sequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(2),
      receivedTimestampNs: Int64.ofInt(3),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8,
      pixels: BufferRef(0, 2, 12),
      linkId: "base"
    });
    final offsetFrame = RobotFrame(RobotMessageType.CameraFrame, MessagePack.encode(offsetMetadata), 0, [padded]);
    equal(RobotProtocol.decodeCameraFrame(offsetFrame).pixels().get(0),
      21,
      "camera protocol resolves a valid byte range inside an attachment");

    throws(() -> RobotProtocol.cameraFrame(CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/bad",
      kind: "camera",
      frameId: "camera-frame",
      sequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(2),
      receivedTimestampNs: Int64.ofInt(3),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8
    }),
      std.bytes.Bytes.alloc(11)),
      "camera protocol rejects pixel lengths inconsistent with dimensions");
    final outside = CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/outside",
      kind: "camera",
      frameId: "camera-frame",
      sequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(2),
      receivedTimestampNs: Int64.ofInt(3),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8,
      pixels: BufferRef(0, 8, 12)
    });
    throws(() -> RobotProtocol.decodeCameraFrame(RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(outside),
      0,
      [std.bytes.Bytes.alloc(16)])),
      "camera protocol rejects buffer ranges outside their attachments");
    final missing = CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/missing",
      kind: "camera",
      frameId: "camera-frame",
      sequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(2),
      receivedTimestampNs: Int64.ofInt(3),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8,
      pixels: BufferRef(1, 0, 12)
    });
    throws(() -> RobotProtocol.decodeCameraFrame(RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(missing),
      0,
      [std.bytes.Bytes.alloc(12)])),
      "camera protocol rejects references to missing attachments");
    final wrongLength = CameraFrame({
      robotId: Int64.ofInt(42),
      sensorId: "camera/wrong-size",
      kind: "camera",
      frameId: "camera-frame",
      sequence: Int64.ofInt(1),
      sourceTimestampNs: Int64.ofInt(2),
      receivedTimestampNs: Int64.ofInt(3),
      width: 2,
      height: 2,
      format: PixelFormat.RGB8,
      pixels: BufferRef(0, 0, 11)
    });
    throws(() -> RobotProtocol.decodeCameraFrame(RobotFrame(RobotMessageType.CameraFrame,
      MessagePack.encode(wrongLength),
      0,
      [std.bytes.Bytes.alloc(11)])),
      "camera protocol rejects malformed raw image dimensions on receipt");
  }

  static function testExternalSensorRuntime():Void {
    final model = RobotModel("external-sensor robot");
    final base = model.addLink(Link("base", "external/base"));
    final cameraMount = model.addFrame(Frame("front camera", base, "external/front-optical"));
    cameraMount.position = [0.15, 0.02, 0.7];
    final camera = model.addSensor(Sensor("front camera", "camera", 30.0, "sensor/front-camera"));
    camera.frame = cameraMount;
    final antennaMount = model.addFrame(Frame("gnss antenna", base, "external/antenna"));
    antennaMount.position = [-0.2, 0.0, 1.1];
    final gnss = model.addSensor(Sensor("gnss", "gnss_pose", 10.0, "sensor/gnss"));
    gnss.frame = antennaMount;
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    equal(blueprint.externalSensorLayout().length,
      2,
      "model compilation keeps camera and GNSS sensors outside the native runtime");
    equal(blueprint.nativeSensorLayout().length,
      3,
      "a robot with only external sensors keeps the native runtime's default slots");
    check(blueprint.sensorById("sensor/gnss") != null && blueprint.sensorById("imu") != null,
      "compiled identity resolves both default native and authored external sensors");

    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("external-sensors", runtime, model.name, [base.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    final nativeCount = robot.streams().latestFrames().length;
    final pixels = std.bytes.Bytes.alloc(6);
    for (index in 0...pixels.length) pixels.set(index, index + 31);
    runtime.publishCameraFrame("sensor/front-camera",
      CameraImage(2, 1, "rgb8", pixels),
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
    final cameraSample:SensorFrame = cameraFrame ?? throw Exception("Missing camera sample");
    final gnssSample:SensorFrame = gnssFrame ?? throw Exception("Missing gnss sample");
    check(cameraSample.frameId == "external/front-optical" && cameraSample.linkId == "external/base"
      && cameraSample.mountPosition.get(2) == 0.7 && cameraSample.sourceClockId == "camera.boot-3",
      "the runtime stamps the authored camera mount and keeps the source clock");
    final image = cameraSample.image;
    check(image != null && image.width == 2 && image.bytes().get(0) == 31,
      "a published camera image is owned by the frame");
    check(gnssSample.frameId == "external/antenna" && gnssSample.values.get(0) == 48.1 && gnssSample.image == null,
      "a GNSS fix carries its values at the authored antenna mount");
    throws(() -> runtime.publishCameraFrame("sensor/missing",
      CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("x")),
      Int64.ofInt(2),
      Int64.ofInt(101)),
      "externally sourced");
    throws(() -> runtime.publishSensorFrame("imu", [0.0, 0.0, 0.0], Int64.ofInt(2), Int64.ofInt(101), "imu"),
      "externally sourced");
    throws(() -> runtime.publishCameraFrame("sensor/front-camera",
      CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("x")),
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
    throws(() -> CameraImage(2, 2, "rgb8", std.bytes.Bytes.alloc(5)), "does not match its dimensions");
    runtime.publishCameraFrame("sensor/front-camera",
      CameraImage(1, 1, "jpeg", std.bytes.Bytes.ofString("y")),
      Int64.ofInt(2),
      Int64.ofInt(102),
      "camera.boot-3");
    var updated = 0;
    for (sensor in robot.streams().latestFrames()) {
      if (sensor.sensorId
        == "sensor/front-camera") {
        updated = Int64.toInt(sensor.sequence);
      }
    }
    equal(updated, 2, "the simulated robot observes an image update without a physics step");
    robot.close();
    simulationHarness.dispose();
  }

  static function testToolFeedbackSensorRuntime():Void {
    final model = RobotModel("tool feedback robot");
    final base = model.addLink(Link("base", "tool-feedback/base"));
    final contact = model.addSensor(Sensor("cup contact", "tool_contact", 0.0, "tool-feedback/contact"));
    final pressure = model.addSensor(Sensor("cup pressure", "tool_vacuum_kpa", 0.0, "tool-feedback/pressure"));
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    equal(blueprint.externalSensorLayout().length,
      2,
      "tool contact and vacuum pressure compile as external sensor inputs");
    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(blueprint);
    final robot = SimulatedRobot("tool-feedback", runtime, model.name, [base.name], []);
    simulationHarness.step(Int64.ofInt(1));
    simulationHarness.step(Int64.ofInt(2));
    final tool = materia.robot.tool.ToolRuntime(materia.robot.tool.Tool("cup", "cup",
      Transform3.identity()),
      materia.robot.tool.SimulatedGripper(),
      materia.robot.tool.SimulatedVacuum());
    tool.bindGripper("cup.close");
    tool.bindVacuum("cup.vacuum");
    final selection = materia.robot.tool.ToolRuntimeSelection();
    final adapter = materia.robot.tool.SimulatedToolSensorAdapter(selection);
    adapter.bindGripperContact(tool, contact.id);
    adapter.bindVacuumPressure(tool, pressure.id);
    selection.select(tool, Int64.ofInt(3));
    selection.apply(FiredProcessEvent(Int64.ofInt(1),
      "cup.close",
      ProcessEventValue.Digital(true),
      Int64.ofInt(3),
      Int64.ofInt(3),
      1));
    selection.apply(FiredProcessEvent(Int64.ofInt(1),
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
    final toolGripper = tool.gripper;
    final toolVacuum = tool.vacuum;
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
    final model = RobotModel("discrete-process-sensors");
    final base = model.addLink(Link("base", "link/base"));
    final carriage = model.addLink(Link("carriage", "link/carriage"));
    final spindle = model.addLink(Link("spindle", "link/spindle"));
    final slideJoint = Joint("slide", JointType.Prismatic, base, carriage, "joint/slide") {
      axis = [0.0, 0.0, 1.0],
      limits = JointLimits(-1.0, 1.0, 1.0, 1000.0)
    };
    model.addJoint(slideJoint);
    final spindleJoint = Joint("spindle", JointType.Continuous, base, spindle, "joint/spindle") {
      axis = [0.0, 0.0, 1.0],
      limits = JointLimits(-100.0, 100.0, 10.0, 1000.0)
    };
    model.addJoint(spindleJoint);
    final spindleActuator = Actuator("spindle-drive",
      5.0,
      20.0,
      Transmission.SimpleTransmission(spindleJoint.id, 1.0, 0.0)) {
        drive = ServoDrive(2.0, 5.0, 10.0, 20.0, 0.001, 1000.0),
        processVelocity = ProcessVelocityDrive("spindle.speed", "spindle.direction", 1.0)
      };
    model.addActuator(spindleActuator);

    final closed = model.addSensor(Sensor("door-closed", "joint_switch", 0, "sensor/door-closed"));
    closed.joint = slideJoint.id;
    closed.windowLower = 0.1;
    closed.windowUpper = 0.2;
    closed.hysteresis = 0.05;
    final atSpeed = model.addSensor(Sensor("spindle-at-speed",
      "at_speed",
      0,
      "sensor/spindle-at-speed"));
    atSpeed.joint = spindleJoint.id;
    atSpeed.windowLower = 0.25;
    final presenceFrame = model.addFrame(Frame("sensor-face", base, "frame/sensor-face"));
    presenceFrame.position = [0.0, 0.0, 0.5];
    final presence = model.addSensor(Sensor("stock-present", "presence", 0, "sensor/stock-present"));
    presence.frame = presenceFrame;
    presence.maxRange = 3.0;

    final simulationHarness = SimulationHarness(0.01);
    final blueprint = RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile());
    check(blueprint.velocityDrives.length == 1 && blueprint.channels.length == 2,
      "process spindle compiles to typed analog speed and direction channels");
    final encoded = RobotModelCodec.encode(model);
    final restored = RobotModelCodec.decode(encoded).actuators[0].processVelocity;
    check(RobotModelCodec.VERSION == RobotModel.CURRENT_VERSION
      && restored != null && restored.speedChannel == "spindle.speed"
      && restored.directionChannel == "spindle.direction" && Math.abs(restored.radiansPerSpeedUnit - 1.0) < 1e-9,
      "Current RobotModel preserves the typed spindle process binding");
    // A zone input's field is the union of its boxes; the codec and compiler keep and check every one.
    final zoneModel = RobotModelCodec.decode(encoded);
    final zone = zoneModel.addSensor(Sensor("cell-zone", "zone_input", 0, "sensor/cell-zone"));
    zone.zoneBoxes = [0.0, 0.0, 0.5, 0.2, 0.2, 0.2, 0.6, 0.0, 0.1, 0.1, 0.05, 0.05];
    final zoneRestored = RobotModelCodec.decode(RobotModelCodec.encode(zoneModel));
    final restoredZone = [for (sensor in zoneRestored.sensors) if (sensor.kind == "zone_input") sensor];
    check(restoredZone.length == 1 && restoredZone[0].zoneBoxes != null
      && restoredZone[0].zoneBoxes.length == 12 && restoredZone[0].zoneBoxes[6] == 0.6,
      "a zone input keeps both of its boxes through the model codec");
    final zoneLayout = [for (sensor in RobotRuntimeCompiler.compile(zoneRestored,
      materia.robot.profile.RobotProfile()).externalSensorLayout()) if (sensor.kind == "zone_input") sensor];
    check(zoneLayout.length == 1 && zoneLayout[0].zoneBoxes != null && zoneLayout[0].zoneBoxes.length == 12,
      "a compiled zone input carries every box to the runtime");
    zone.zoneBoxes = [0.0, 0.0, 0.5, 0.2, 0.0, 0.2];
    throws(() -> RobotRuntimeCompiler.compile(zoneModel, materia.robot.profile.RobotProfile()),
      "a zone box needs three positive half extents");
    zone.zoneBoxes = null;
    throws(() -> RobotModelCodec.encode(zoneModel), "a zone input needs boxes");
    final runtime = simulationHarness.simulation.addRobot(blueprint);
    final robot = SimulatedRobot("discrete-process-sensors",
      runtime,
      "discrete-process-sensors",
      ["base", "carriage", "spindle"],
      ["slide", "spindle"]);
    function value(snapshot:RobotSnapshot, id:String):Float {
      for (index in 0...snapshot.sensors.length) {
        final sample = snapshot.sensors.get(index);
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

    final spinSegment = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(400000000), [[0.27, 0.0], [0.0, 0.0]]);
    runtime.submitPlan(ExecutionPlanSubmission(Int64.ofInt(1300), Int64.ofInt(blueprint.revision),
      Int64.ofInt(blueprint.calibrationRevision), RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_TRAJECTORY_QUEUE
      | RobotKitRuntimeConstants.RK_PLAN_CAPABILITY_EVENTS, {
        position: [0.27, 0.0],
        velocity: [0.0, 0.0],
        acceleration: [0.0, 0.0]
      }, [spinSegment], {
        endsAtRest: true,
        events: [
          ProcessTimedEvent(Int64.ofInt(0), "spindle.speed", ProcessEventValue.Analog(5.0)),
          ProcessTimedEvent(Int64.ofInt(0), "spindle.direction", ProcessEventValue.Analog(1.0)),
          ProcessTimedEvent(Int64.ofInt(200000000), "spindle.speed", ProcessEventValue.Analog(8.0))
        ]
      }),
      4);
    for (tick in 94...104) simulationHarness.step(Int64.ofInt(tick));
    final firstSpeed = robot.snapshot().velocities.get(1);
    final firstAtSpeed = value(robot.snapshot(), "sensor/spindle-at-speed");
    check(Math.abs(firstSpeed - 5.0) < 1e-3 && firstAtSpeed == 1.0,
      'at-speed follows the lower commanded speed: velocity=$firstSpeed signal=$firstAtSpeed');
    for (tick in 104...125) simulationHarness.step(Int64.ofInt(tick));
    final secondSpeed = robot.snapshot().velocities.get(1);
    final secondAtSpeed = value(robot.snapshot(), "sensor/spindle-at-speed");
    check(Math.abs(secondSpeed - 8.0) < 1e-3 && secondAtSpeed == 1.0,
      'at-speed follows an upward spindle command change: velocity=$secondSpeed signal=$secondAtSpeed');
    robot.close();
    simulationHarness.dispose();
  }

  static function testSensorResetPublication():Void {
    final model = RobotModel("sensor-reset");
    model.addLink(Link("base"));
    final simulationHarness = SimulationHarness();

    final simulation = simulationHarness.simulation;
    final runtime = simulation.addRobot(RobotRuntimeCompiler.compile(model, materia.robot.profile.RobotProfile()));
    final robot = SimulatedRobot("sensor-reset", runtime, "sensor-reset", ["base"], []);
    simulationHarness.spawnBox([2.0, 0.0, 0.0], [0.25, 0.25, 0.25]);
    simulationHarness.step(Int64.ofInt(100));
    final before = robot.snapshot();
    final beforeScan = streamKind(robot.streams().latestFrames(), "lidar");
    equal(beforeScan.values.get(0), 1.75, "adapter exposes scene ray distance");
    simulationHarness.reset();
    simulationHarness.teleportRobot(0, [1.0, 0.0, 0.0]);
    simulationHarness.step(Int64.ofInt(100));
    final after = robot.snapshot();
    equal(after.sourceSequence, before.sourceSequence, "reset repeats source sequence");
    equal(streamKind(robot.streams().latestFrames(), "lidar").values.get(0),
      0.75,
      "adapter refreshes sensors even when reset repeats sequence");
    equal(beforeScan.values.get(0), 1.75, "old sensor snapshot survives reset");
    simulationHarness.step(Int64.ofInt(200));
    equal(robot.streams().latestFrames().length, 3, "second sample publishes measured IMU");
    var rejected = false;
    try robot.submit(RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0,
      0.0)], Int64.ofInt(100))) catch (_:Exception) rejected = true;
    check(rejected, "simulation never silently ignores an unsupported deadline");
    robot.close();
    simulationHarness.dispose();
  }

  static function testSensorAndClockContracts():Void {
    final input = [0.0, 0.0, 0.0, 0.0, 0.0, 9.81];
    final sourceFrames = [
      SensorFrame("enc", "joint_encoder", "base", Int64.ofInt(2), Int64.ofInt(3), [],
        {receivedTimestampNs: Int64.ofInt(4)}),
      SensorFrame("imu", "imu", "base", Int64.ofInt(2), Int64.ofInt(3), input, {receivedTimestampNs: Int64.ofInt(4)}),
      SensorFrame("lidar", "lidar", "base", Int64.ofInt(2), Int64.ofInt(3), [for (_ in 0...8) 2.0],
        {receivedTimestampNs: Int64.ofInt(4)})
    ];
    final snapshot = materia.robot.runtime.RobotSnapshot(Int64.ofInt(1), Int64.ofInt(2), Int64.ofInt(3), {
      mode: 0,
      safety: 0,
      endpoint: 1,
      faultCode: 0
    }, {
      q: [],
      dq: [],
      effort: []
    }, {
      receivedTimestampNs: Int64.ofInt(4),
      sensors: sourceFrames
    });
    input[5] = -1.0;
    equal(snapshot.sensors.get(1).values.get(5), 9.81, "runtime sensor payload owns a copy");
    final copy = snapshot.withRobotId(Int64.ofInt(5));
    final frames = materia.robot.core.RobotSensorFrames.fromRuntimeSnapshot(copy);
    equal(frames.length, 3, "runtime projection preserves valid measurements");
    final mutable = frames[1].values.toArray();
    mutable[5] = 0.0;
    equal(frames[1].values.get(5), 9.81, "sensor frames expose defensive copies");
    equal(frames[1].receivedTimestampNs, Int64.ofInt(4), "projection preserves receive time");
    final absent = materia.robot.runtime.RobotSnapshot(Int64.ofInt(1), Int64.ofInt(0), Int64.ofInt(999), {
      mode: 0,
      safety: 0,
      endpoint: 1,
      faultCode: 0
    }, {
      q: [],
      dq: [],
      effort: []
    });
    equal(absent.receivedTimestampNs, Int64.ofInt(0), "unknown receipt is not source time");
    equal(materia.robot.core.RobotSensorFrames.fromRuntimeSnapshot(absent).length,
      0,
      "endpoints without sensors do not fabricate IMU or LiDAR");
    final intents = materia.robot.behavior.IntentBuffer();
    intents.publish(materia.robot.behavior.JointTargetIntent(0, 1, 0.5, Int64.ofInt(100)));
    check(intents.current(Int64.ofInt(99)) != null, "intent valid before local deadline");
    equal(intents.current(Int64.ofInt(100)), null, "intent expires exactly at local deadline");
  }
}
