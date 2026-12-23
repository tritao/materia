package tests;

import RobotKitRuntime;
import robotkit.behavior.HoldJointBehavior;
import robotkit.behavior.WorldBehaviorRunner;
import robotkit.core.RobotCommand;
import robotkit.core.RobotFault;
import robotkit.core.RobotId;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.core.StopMode;
import robotkit.execution.ExecutionPlanSubmission;
import robotkit.execution.FiredProcessEvent;
import robotkit.execution.ProcessEventValue;
import robotkit.execution.ProcessTimedEvent;
import robotkit.execution.TrajectorySegment;
import robotkit.model.Sensor;
import robotkit.recording.McapRecordingReader;
import robotkit.recording.McapRecordingStatus;
import robotkit.recording.McapRobotRecording;
import robotkit.recording.RecordingChannels;
import robotkit.recording.ReplayRobot;
import robotkit.recording.RobotRecording;
import robotkit.recording.RobotRecordingEntry;
import robotkit.streams.CameraImage;
import robotkit.world.RobotWorld;
import robotkit.world.RobotWorldEvent;
import std.Int64;
import std.thread.Mutex;
import std.thread.Thread;
import tests.RobotWorldTestSupport.FakeRobot;
import tests.RobotWorldTestSupport.check;
import tests.RobotWorldTestSupport.equal;
import tests.RobotWorldTestSupport.roundTripRecording;
import tests.RobotWorldTestSupport.runSuite;
import tests.RobotWorldTestSupport.throws;

class WorldCoreAndRecordingTests {
  public static function run():Int {
    return runSuite(() -> {
      testPolynomialExecutionPlan();
      testAttachDetachAndIdentity();
      testSequenceAndTopology();
      testCrossThreadEventQueue();
      testImmutableSnapshots();
      testForwardingAndLifecycle();
      testRecordingEventLog();
      testReplayCorrectness();
      testJointTargetBatches();
      testMcapRoundTrip();
      testMcapRobustness();
    });
  }

  static function testPolynomialExecutionPlan():Void {
    var segment = new TrajectorySegment(Int64.ofInt(0), Int64.ofInt(100000000), [[0.0, 1.0], [0.0, -1.0]]);
    var plan = new robotkit.execution.ExecutionPlanSubmission(Int64.ofInt(7),
      Int64.ofInt(1),
      Int64.ofInt(1),
      0,
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [segment],
      null,
      null,
      null,
      null,
      null,
      false);
    check(plan.segments.length == 1, "execution plan uses polynomial payload");
    check(plan.copy().segments[0].coefficients[1][1] == -1.0, "execution plan copy keeps coefficients");
    var controlled = new ExecutionPlanSubmission(Int64.ofInt(9),
      Int64.ofInt(1),
      Int64.ofInt(1),
      0,
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [segment],
      null,
      null,
      null,
      null,
      null,
      false,
      null,
      false,
      null,
      null,
      robotkit.execution.ExecutionPlanPurpose.Program,
      new robotkit.execution.PathClockPolicy(20, Int64.ofInt(50000000), 0.001));
    var portable = robotkit.protocol.PlanSubmission.fromWorld(Int64.ofInt(1), controlled);
    var restored = portable.toWorld();
    check(restored.pathClock != null && restored.pathClock.widthPeriods == 20 && restored.pathClock.primaryDurationNs
      == Int64.ofInt(50000000) && restored.pathClock.derivativeMargin == 0.001 && !restored.pathClock.restartFromHeld,
      "remote conversion preserves the publication clock policy");
    portable.pathClock = null;
    var clockLossRejected = false;
    try portable.toWorld() catch (_:Exception) clockLossRejected = true;
    check(clockLossRejected, "remote conversion refuses a lost required clock policy");
    var clockRecording = new RobotRecording();
    clockRecording.recordCommand(RobotCommand.ExecutionPlan(controlled));
    switch roundTripRecording(clockRecording.entries[0]).event {
      case Command(ExecutionPlan(value)):
        check(value.pathClock != null && value.pathClock.widthPeriods == 20
          && value.pathClock.derivativeMargin == 0.001,
          "publication clock survives encoded recording round trip");
      case _:
        throw "Expected recorded controlled-clock plan";
    }
    var gapRejected = false;
    try new robotkit.execution.ExecutionPlanSubmission(Int64.ofInt(8),
      Int64.ofInt(1),
      Int64.ofInt(1),
      0,
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [segment, new TrajectorySegment(Int64.ofInt(100000001), Int64.ofInt(100000000), [[0.1, 1.0], [-0.1, -1.0]])])
    catch (_:Exception) gapRejected = true;
    check(gapRejected, "execution plan rejects a one-nanosecond segment gap");
    var eventRejected = false;
    try new robotkit.execution.ExecutionPlanSubmission(Int64.ofInt(8),
      Int64.ofInt(1),
      Int64.ofInt(1),
      0,
      [0.0, 0.0],
      [0.0, 0.0],
      [0.0, 0.0],
      [segment],
      null,
      null,
      null,
      null,
      null,
      false,
      [new ProcessTimedEvent(Int64.ofInt(100000001), "test", ProcessEventValue.Digital(true))]) catch (_:Exception)
      eventRejected = true;
    check(eventRejected, "execution plan rejects an event beyond its payload duration");
    var recording = new RobotRecording();
    recording.recordCommand(RobotCommand.ExecutionPlan(plan));
    var replayed = roundTripRecording(recording.entries[0]);
    switch replayed.event {
      case Command(ExecutionPlan(value)):
        check(value.planId == Int64.ofInt(7) && value.segments[0].degree == 1,
          "polynomial plan survives recording round trip");
      case _:
        throw "Expected recorded polynomial plan";
    }
  }

  static function testAttachDetachAndIdentity():Void {
    var world = new RobotWorld();
    var robot = new FakeRobot("warehouse/forklift-17");
    world.attach(robot);
    check(world.robot("warehouse/forklift-17") == robot, "attach registers logical ID");
    equal(world.snapshot().robotIds()[0], "warehouse/forklift-17", "snapshot keeps logical ID");
    equal(world.detach("missing"), null, "missing detach is harmless");
    check(world.detach(robot.id()) == robot, "detach returns ownership");
    equal(world.robot(robot.id()), null, "detach unregisters robot");
    check(!robot.closed, "detach does not close returned robot");
    robot.emitChange();
    equal(world.snapshot().sequence, 2, "detached robot no longer changes world");
    world.close();
    check(!robot.closed, "world does not close detached robot");
  }

  static function testSequenceAndTopology():Void {
    var world = new RobotWorld();
    var events = 0;
    var subscription = world.subscribe(_ -> events++);
    var left = new FakeRobot("left");
    var right = new FakeRobot("right");
    equal(world.snapshot().sequence, 0, "new world sequence");
    equal(world.snapshot().topologyRevision, 0, "new topology revision");
    world.attach(left);
    equal(world.snapshot().sequence, 1, "attach advances sequence");
    equal(world.snapshot().topologyRevision, 1, "attach advances topology");
    left.emitChange();
    equal(world.pendingEventCount(), 1, "adapter changes wait in the owner event queue");
    equal(world.pump(), 1, "owner pump applies one queued adapter change");
    equal(world.pendingEventCount(), 0, "owner pump drains adapter changes");
    equal(world.snapshot().sequence, 2, "state change advances sequence");
    equal(world.snapshot().topologyRevision, 1, "state change preserves topology");
    equal(events, 2, "world subscriptions run on the owner pump");
    equal(world.health().ready, 1, "world health summarizes attached robots");
    world.attach(right);
    equal(world.snapshot().sequence, 3, "second attach advances sequence");
    equal(world.snapshot().topologyRevision, 2, "second attach advances topology");
    world.detach(left.id());
    equal(world.snapshot().sequence, 4, "detach advances sequence");
    equal(world.snapshot().topologyRevision, 3, "detach advances topology");
    subscription.dispose();
    world.close();
  }

  static function testCrossThreadEventQueue():Void {
    var world = new RobotWorld();
    var doneMutex = new Mutex();
    var done = false;
    var rejected = false;
    Thread.spawn("RobotWorldTests", () -> {
      try {
        world.robotIds();
      } catch (_:Exception) {
        rejected = true;
      }
      world.enqueue(RobotWorldEvent.RobotChanged("owner-test"));
      doneMutex.acquire();
      done = true;
      doneMutex.release();
    });
    var completed = false;
    for (_ in 0...500) {
      doneMutex.acquire();
      completed = done;
      doneMutex.release();
      if (completed) break;
      std.time.Clock.sleep(0.01);
    }
    check(completed, "worker thread completes owner-boundary probe");
    check(rejected, "RobotWorld rejects direct non-owner map access");
    equal(world.pendingEventCount(), 1, "worker thread feeds changes through the event queue");
    world.pump();
    equal(world.pendingEventCount(), 0, "owner applies queued cross-thread events");
    world.close();
  }

  static function testImmutableSnapshots():Void {
    var world = new RobotWorld();
    var robot = new FakeRobot("arm");
    robot.positions = [1.0, 2.0];
    world.attach(robot);
    var first = world.snapshot();
    robot.positions[0] = 9.0;
    robot.emitChange();
    var second = world.snapshot();
    var firstRobot = first.robot("arm");
    var secondRobot = second.robot("arm");
    check(firstRobot != null && firstRobot.positions.get(0) == 1.0, "old snapshot owns copied arrays");
    check(secondRobot != null && secondRobot.positions.get(0) == 9.0, "new snapshot observes new state");
    first.robots().truncate(0);
    check(second.robot("arm") != null, "snapshot maps are independent");
    world.close();
  }

  static function testForwardingAndLifecycle():Void {
    var world = new RobotWorld();
    var robot = new FakeRobot("arm");
    world.attach(robot);
    var command = RobotCommand.JointTargets([robotkit.core.JointTarget.position(3, 1.25)], Int64.ofInt(99));
    world.submit("arm", command);
    equal('${robot.lastCommand}', '$command', "command forwarded to selected robot");
    world.stop("arm", StopMode.Emergency);
    equal('${robot.lastStop}', '${StopMode.Emergency}', "stop forwarded to selected robot");
    world.resetSafety("arm");
    equal(robot.resetCount, 1, "safety reset acknowledgement forwarded to selected robot");
    throws(() -> world.attach(new FakeRobot("arm")), "duplicate logical ID rejected");
    world.close();
    check(robot.closed, "world closes attached robot it owns");
    equal(robot.listener, null, "world clears listener before close");
    world.close();
    equal(robot.closeCount, 1, "world close is idempotent");
    throws(() -> world.submit("arm", command), "closed world rejects commands");
  }

  static function testRecordingEventLog():Void {
    var world = new RobotWorld();
    var recording = new RobotRecording();
    var subscription = recording.attach(world);
    var robot = new FakeRobot("recorded-arm");
    world.attach(robot);
    equal(recording.events.length, 0, "recording observes world events only on the owner pump");
    world.pump();
    equal(recording.events.length, 1, "recording captures attachment events");
    switch recording.events[0] {
      case WorldEvent(RobotAttached(id)):
        equal(id, "recorded-arm", "recording preserves attached robot identity");
      case _:
        check(false, "recording first event is attachment");
    }
    robot.emitChange();
    world.pump();
    equal(recording.events.length, 2, "recording captures queued adapter changes");
    var snapshot = world.snapshot().robot("recorded-arm");
    check(snapshot != null, "recording test has a robot snapshot");
    recording.recordCommand(RobotCommand.JointTargets([robotkit.core.JointTarget.position(0, 0.5)], null));
    recording.recordSnapshot(snapshot ?? throw new Exception("Missing snapshot"));
    recording.recordFault(new RobotFault("fault-1", 7, "test fault", false));
    recording.recordWorld(world.snapshot());
    equal(recording.events.length, 6, "recording keeps one ordered typed event stream");
    check(recording.commands.length == 1
      && recording.snapshots.length == 1 && recording.faults.length == 1 && recording.worlds.length == 1,
      "recording retains typed indexes alongside the event stream");
    subscription.dispose();
    world.detach(robot.id());
    world.pump();
    equal(recording.events.length, 6, "disposed recording stops receiving world events");
    world.close();
  }

  static function testReplayCorrectness():Void {
    var recording = new RobotRecording();
    recording.recordCommand(RobotCommand.JointTargets([robotkit.core.JointTarget.position(0, 99.0)], null), "robot-a");
    recording.recordSnapshot(new RobotSnapshot("robot-a",
      Int64.ofInt(7),
      Int64.ofInt(100),
      [1.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(200),
      [],
      "robot-a.boot-1",
      "host"));
    recording.recordSnapshot(new RobotSnapshot("robot-b",
      Int64.ofInt(7),
      Int64.ofInt(100),
      [9.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(200),
      [],
      "robot-b.boot-1",
      "host"));
    recording.recordSensor("robot-b",
      new SensorFrame("wrong", "imu", "b/frame", Int64.ofInt(1), Int64.ofInt(101), [9.0], Int64.ofInt(201), "b/link"));
    recording.recordSensor("robot-a",
      new SensorFrame("imu",
      "imu",
      "a/frame",
      Int64.ofInt(1),
      Int64.ofInt(101),
      [1.0],
      Int64.ofInt(201),
      "a/link",
      null,
      null,
      "robot-a.boot-1",
      "host"));
    recording.recordFault(new RobotFault("robot-b", 90, "wrong robot", true));
    recording.recordFault(new RobotFault("robot-a", 12, "selected fault", false));
    // The source sequence repeats after a reset; clock identity distinguishes the observation.
    recording.recordSnapshot(new RobotSnapshot("robot-a",
      Int64.ofInt(7),
      Int64.ofInt(1),
      [2.0],
      [],
      [],
      1,
      0,
      Int64.ofInt(300),
      [],
      "robot-a.boot-2",
      "host"));

    var originalCommandCount = recording.commands.length;
    var replay = new ReplayRobot("robot-a", recording);
    equal(replay.snapshot().id, "robot-a", "replay selects one recorded robot");
    equal(replay.snapshot().positions.get(0), 1.0, "replay begins with selected robot snapshot");
    var runner = new WorldBehaviorRunner(new HoldJointBehavior(0, 0.25));
    equal(runner.update(replay), 1, "behavior consumes initial replay observation");
    equal(recording.commands.length, originalCommandCount, "replay leaves historical commands unchanged");
    equal(replay.generatedCommands.commands.length, 1, "replay captures generated commands separately");

    check(replay.advance(), "replay advances to the next control event with intervening stream samples");
    equal(replay.streams().latestFrames().length, 1, "replay applies selected sensor event");
    equal(replay.streams().latestFrames()[0].sensorId, "imu", "replay excludes another robot sensor");
    var replayFault:RobotFault = replay.fault() ?? throw new Exception("Missing replay fault");
    equal(replayFault.code, 12, "replay applies selected fault event");
    equal(replay.snapshot().faultCode, 12, "fault event updates replay observation");
    check(replay.advance(), "replay advances across source clock reset");
    equal(replay.snapshot().positions.get(0), 2.0, "replay never substitutes interleaved robot snapshot");
    equal(replay.fault(), null, "healthy snapshot clears replayed fault");
    equal(runner.update(replay), 1, "behavior processes repeated sequence after clock reset");
    check(!replay.advance(), "replay contains only selected robot observations");
    replay.close();
  }

  static function testJointTargetBatches():Void {
    var source = [
      robotkit.core.JointTarget.position(0, 0.4),
      robotkit.core.JointTarget.velocity(1, -0.25),
      robotkit.core.JointTarget.effort(2, 3.5)
    ];
    var recording = new RobotRecording();
    recording.recordCommand(RobotCommand.JointTargets(source, null), "batch-robot");
    source[0] = robotkit.core.JointTarget.position(0, 9.0);
    source.pop();
    var recorded = recording.commands[0];
    switch recorded {
      case JointTargets(targets, _):
        equal(targets.length, 3, "recording owns the full command batch");
        equal(targets[0].target, 0.4, "recording copies immutable target values");
        equal('${targets[1].mode}',
          '${robotkit.core.JointTargetMode.Velocity}',
          "recording preserves velocity interpretation");
        equal('${targets[2].mode}',
          '${robotkit.core.JointTargetMode.Effort}',
          "recording preserves effort interpretation");
      case _:
        check(false, "recording retains a joint target batch");
    }

    var decoded = roundTripRecording(recording.entries[0]);
    switch decoded.event {
      case Command(JointTargets(targets, _)):
        equal(targets.length, 3, "recording codec round-trips every target in a batch");
        equal('${targets[0].mode}',
          '${robotkit.core.JointTargetMode.Position}',
          "recording codec preserves position mode");
        equal(targets[1].target, -0.25, "recording codec preserves velocity values");
        equal(targets[2].target, 3.5, "recording codec preserves effort values");
      case _:
        check(false, "recording codec decodes a command batch");
    }

    var replay = new ReplayRobot("batch-robot", recording);
    replay.submit(RobotCommand.JointTargets([
      robotkit.core.JointTarget.position(0, -0.1),
      robotkit.core.JointTarget.velocity(1, 0.5)
    ],
      null));
    switch replay.generatedCommands.commands[0] {
      case JointTargets(targets, _):
        equal(targets.length, 2, "replay captures generated commands as one batch");
        equal('${targets[1].mode}',
          '${robotkit.core.JointTargetMode.Velocity}',
          "replay preserves generated target modes");
      case _:
        check(false, "replay generated command keeps batch form");
    }
    replay.close();
    throws(() -> robotkit.core.JointTarget.copyBatch([
      robotkit.core.JointTarget.position(0, 0.0),
      robotkit.core.JointTarget.effort(0, 1.0)
    ]),
      "duplicate joints rejected within one atomic batch");
  }

  static function testMcapRoundTrip():Void {
    var path = '/tmp/robotkit-${std.process.Environment.id()}-roundtrip.mcap';
    var writer = new McapRobotRecording(path, 1024 * 1024);
    var sensor = new SensorFrame("lidar/front",
      "lidar",
      "frame/front",
      Int64.parseString("9007199254740993"),
      Int64.parseString("9223372036854775000"),
      [1.25, 2.5],
      Int64.parseString("9223372036854775001"),
      "link/base",
      [0.1, 0.2, 0.3],
      [0.0, 0.0, 0.0, 1.0],
      "robot-a.reset-2",
      "host.monotonic");
    var cameraBytes = std.bytes.Bytes.alloc(6);
    for (index in 0...6) cameraBytes.set(index, index + 1);
    var camera = new SensorFrame("camera/front",
      "camera",
      "frame/camera-front",
      Int64.ofInt(9),
      Int64.ofInt(150),
      [],
      Int64.ofInt(160),
      "link/base",
      [0.2, 0.0, 0.8],
      [0.0, 0.0, 0.0, 1.0],
      "robot-a.reset-2",
      "host.monotonic",
      new CameraImage(2, 1, "rgb8", cameraBytes));
    var corruptSensor = robotkit.recording.RobotRecordingCodec.sensor(camera, "robot-a");
    corruptSensor.mountPosition = [0.0, 0.0];
    var decodeError = "";
    try robotkit.recording.RobotRecordingCodec.readSensor(corruptSensor) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.indexOf("mount dimensions") >= 0, "recorded sensor mount position requires three finite values");
    corruptSensor.mountPosition = [0.0, 0.0, 0.0];
    corruptSensor.mountRotation = [0.0, 0.0, 0.0, 2.0];
    decodeError = "";
    try robotkit.recording.RobotRecordingCodec.readSensor(corruptSensor) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.indexOf("unit quaternion") >= 0, "recorded sensor mount rotation requires unit length");
    var first = new RobotSnapshot("robot-a",
      Int64.parseString("9007199254740995"),
      Int64.parseString("9223372036854775000"),
      [0.5],
      [0.25],
      [0.125],
      1,
      0,
      Int64.parseString("9223372036854775002"),
      [sensor, camera],
      "robot-a.reset-2",
      "host.monotonic",
      RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP);
    var corruptSnapshot = robotkit.recording.RobotRecordingCodec.snapshot(first);
    corruptSnapshot.positions = [Math.sqrt(-1.0)];
    decodeError = "";
    try robotkit.recording.RobotRecordingCodec.readSnapshot(corruptSnapshot) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.indexOf("not finite") >= 0, "recorded snapshot rejects non-finite joint values");
    var second = new RobotSnapshot("robot-b",
      Int64.ofInt(3),
      Int64.ofInt(10),
      [0.75],
      [],
      [],
      1,
      0,
      Int64.ofInt(20),
      [],
      "robot-b.boot-1",
      "host.monotonic");
    writer.recordCommand(RobotCommand.JointTargets([
      robotkit.core.JointTarget.position(0, 0.75),
      robotkit.core.JointTarget.velocity(1, -0.25),
      robotkit.core.JointTarget.effort(2, 3.5)
    ],
      Int64.parseString("9223372036854775003")),
      "robot-a");
    writer.recordSnapshot(first);
    writer.recordSensor("robot-a", sensor);
    writer.recordSensor("robot-a", camera);
    writer.recordFault(new RobotFault("robot-b", 42, "recorded fault", false));
    var robots = new Map<RobotId, RobotSnapshot>();
    robots.set(first.id, first);
    robots.set(second.id, second);
    writer.recordWorld(new robotkit.world.WorldSnapshot(7, 2, Int64.ofInt(0), robots, Int64.ofInt(50)));
    writer.recordEvent(RobotWorldEvent.RobotChanged("robot-a"));
    writer.recordProcessEvent("robot-a",
      new FiredProcessEvent(Int64.ofInt(91),
      "sprayer.flow",
      ProcessEventValue.Analog(1.25),
      Int64.ofInt(300),
      Int64.ofInt(310),
      RobotKitRuntimeConstants.RK_EVENT_SCHEDULED));
    writer.close();

    var loaded = McapRecordingReader.load(path);
    var v5Path = std.fs.Files.workingDirectory().toString() + "/robotics/robotkit/tests/fixtures/recording-v5.mcap";
    if (!std.fs.Files.metadata(v5Path).isOk()) v5Path = std.fs.Files.workingDirectory().toString()
      + "/fixtures/recording-v5.mcap";
    var v5Error = "";
    try McapRecordingReader.load(v5Path) catch (error:Exception) v5Error = '$error';
    check(v5Error.indexOf("schema version is not 9") >= 0, "Haxe reader rejects a pre-v7 MCAP file");
    var fixtureRoot = v5Path.substr(0, v5Path.lastIndexOf("/") + 1);
    var mismatchPath = fixtureRoot + "recording-schema-mismatch.mcap";
    var mismatch = new McapRecordingReader(mismatchPath, null, true);
    var schemaError = "";
    try mismatch.next() catch (error:Exception) schemaError = '$error';
    mismatch.close();
    check(schemaError.indexOf("schema mismatch") >= 0, "strict Haxe reader rejects an embedded schema mismatch");
    mismatch = new McapRecordingReader(mismatchPath);
    check(mismatch.next() == null && mismatch.skippedUnknown == 1,
      "non-strict Haxe reader counts an embedded schema mismatch");
    mismatch.close();
    var foreignPath = fixtureRoot + "recording-foreign.mcap";
    var foreign = new McapRecordingReader(foreignPath);
    check(foreign.next() == null && foreign.skippedUnknown == 1,
      "file-level v7 metadata permits a foreign MCAP channel");
    foreign.close();
    equal(loaded.entries.length, 8, "MCAP reload preserves every event type");
    equal(loaded.processEvents.length, 1, "MCAP reload preserves process records");
    equal(loaded.processEvents[0].scheduledTimeNs, Int64.ofInt(300), "MCAP preserves scheduled trajectory time");
    switch loaded.commands[0] {
      case JointTargets(targets, expiry):
        equal(targets.length, 3, "MCAP preserves batched target count");
        equal('${targets[1].mode}',
          '${robotkit.core.JointTargetMode.Velocity}',
          "MCAP preserves velocity mode");
        equal(targets[2].target, 3.5, "MCAP preserves effort target value");
        equal(expiry, Int64.parseString("9223372036854775003"), "MCAP preserves command deadline integer");
      case _:
        check(false, "MCAP preserves command batch variant");
    }
    var recordedFrames:Array<SensorFrame> = [];
    for (event in loaded.events) switch event {
      case Sensor(_, frame):
        recordedFrames.push(frame);
      case _:
    }
    equal(loaded.snapshots[0].sourceTimestampNs, first.sourceTimestampNs, "MCAP preserves exact 64-bit timestamps");
    equal(loaded.snapshots[0].sourceSequence, first.sourceSequence, "MCAP preserves exact 64-bit sequences");
    equal(loaded.snapshots[0].sourceClockId, "robot-a.reset-2", "MCAP preserves reset clock identity");
    equal(loaded.snapshots[0].safety, first.safety, "MCAP preserves robot safety state");
    equal(recordedFrames[0].frameId, "frame/front", "MCAP preserves sensor frame identity");
    equal(recordedFrames[0].mountPosition.get(2), 0.3, "MCAP preserves sensor mount");
    var recordedCamera:CameraImage = recordedFrames[1].image ?? throw new Exception("Missing recorded camera");
    check(recordedCamera != null && recordedCamera.width == 2
      && recordedCamera.encoding == "rgb8" && recordedCamera.bytes().get(0) == 1 && recordedCamera.bytes().get(5) == 6,
      "MCAP preserves camera dimensions, encoding, and pixels");
    equal(loaded.worlds[0].robotIds().length, 2, "MCAP preserves multiple robots");
    for (index in 0...loaded.entries.length) equal(loaded.entries[index].ordinal,
      Int64.ofInt(index),
      "MCAP uses arrival ordinals");
    var replay = new ReplayRobot("robot-a", loaded);
    var behavior = new WorldBehaviorRunner(new HoldJointBehavior(0, 0.25));
    equal(behavior.update(replay), 1, "reloaded observations use unchanged behavior APIs");
    replay.close();
    if (std.process.Environment.variable("ROBOTKIT_KEEP_MCAP") == null) std.fs.Files.delete(path).unwrap();
    else println('RobotKit MCAP fixture: $path');
    for (compression in ["none", "lz4"]) {
      var variantPath = '/tmp/robotkit-${std.process.Environment.id()}-$compression-v7.mcap';
      var channels = new RecordingChannels();
      channels.register(new TestRecordingChannel());
      var pixels = std.bytes.Bytes.alloc(512 * 1024 * 3);
      for (index in 0...pixels.length) pixels.set(index, index % 251);
      var variant = new McapRobotRecording(variantPath, 2 * 1024 * 1024, false, compression, channels);
      variant.recordSensor("camera-robot",
        new SensorFrame("camera",
        "camera",
        "optical",
        Int64.ofInt(1),
        Int64.ofInt(2),
        [],
        Int64.ofInt(3),
        "mount",
        null,
        null,
        "clock",
        "host",
        new CameraImage(512, 1024, "rgb8", pixels)));
      var custom = new TestRecordingPayload();
      custom.robotId = "camera-robot";
      custom.value = 42;
      variant.recordChannel("camera-robot", "custom", custom);
      variant.close();
      var known = new McapRecordingReader(variantPath);
      var sensorEntry = known.next();
      check(sensorEntry != null, "camera event round-trips with " + compression);
      var decoded = McapRecordingReader.load(variantPath);
      switch decoded.entries[0].event {
        case Sensor(_, frame):
          var image:CameraImage = frame.image ?? throw new Exception("Missing image");
          check(image.bytes().length == pixels.length && image.bytes().get(1001) == pixels.get(1001),
            "large raw camera image round-trips with " + compression);
        case _:
          throw "Expected camera event";
      }
      equal(known.next(), null, "unknown custom channel is skipped");
      equal(known.skippedUnknown, 1, "unknown custom channel is counted");
      known.close();
      var strict = new McapRecordingReader(variantPath, null, true);
      strict.next();
      throws(() -> strict.next(), "strict reader rejects unknown custom channel");
      strict.close();
      var customReader = new McapRecordingReader(variantPath, channels);
      customReader.next();
      var customEntry = customReader.next();
      if (customEntry == null) throw "Expected custom channel event";
      switch customEntry.event {
        case Channel(robotId, "custom", payload):
          var value = cast(payload, TestRecordingPayload);
          check(robotId == "camera-robot" && value.value == 42,
            "custom channel payload round-trips with " + compression);
        case _:
          throw "Expected custom channel event";
      }
      customReader.close();
      std.fs.Files.delete(variantPath).unwrap();
      std.fs.Files.delete(variantPath + ".incomplete.status").unwrap();
    }
  }

  static function testMcapRobustness():Void {
    var longPath = '/tmp/robotkit-${std.process.Environment.id()}-long.mcap';
    var writer = new McapRobotRecording(longPath, 16 * 1024 * 1024, false);
    equal(writer.memory, null, "file-only recording disables in-memory retention");
    for (index in 0...1000) writer.recordSnapshot(new RobotSnapshot("long",
      Int64.ofInt(index),
      Int64.ofInt(index),
      [index],
      [],
      [],
      1,
      0,
      Int64.ofInt(index),
      [],
      "long.clock",
      "host"));
    writer.close();
    var terminal = McapRecordingReader.status(longPath);
    check(terminal != null, "terminal recording status survives close");
    var terminalValue:McapRecordingStatus = terminal ?? throw new Exception("Missing terminal status");
    equal(terminalValue.written, Int64.ofInt(1000), "persisted status retains write count");
    var cursor = new McapRecordingReader(longPath), count = 0, firstTime = Int64.ofInt(0);
    while (true) {
      var entry = cursor.next();
      if (entry == null) break;
      var entryValue:RobotRecordingEntry = entry ?? throw new Exception("Missing entry");
      if (count == 0) firstTime = entryValue.recordingTimestampNs;
      count++;
    }
    cursor.close();
    equal(count, 1000, "incremental reader traverses a long recording");
    check(Int64.compare(firstTime, Int64.ofInt(0)) > 0, "recording timestamp is captured independently");
    std.fs.Files.delete(longPath).unwrap();
    std.fs.Files.delete(longPath + ".incomplete.status").unwrap();

    var overflowPath = '/tmp/robotkit-${std.process.Environment.id()}-overflow.mcap';
    var overflow = new McapRobotRecording(overflowPath, 1, false);
    throws(() -> overflow.recordSnapshot(new RobotSnapshot("overflow",
      Int64.ofInt(1),
      Int64.ofInt(1),
      [1.0],
      [],
      [],
      1,
      0)),
      "byte-bounded queue reports oversized payload overflow");
    throws(overflow.close, "close reports prior recording drop");
    var overflowStatus = McapRecordingReader.status(overflowPath);
    var overflowStatusValue:McapRecordingStatus = overflowStatus ?? throw new Exception("Missing overflow status");
    check(overflowStatus != null && Int64.compare(overflowStatusValue.dropped, Int64.ofInt(1)) == 0,
      "drop status survives reopening");
    std.fs.Files.delete(overflowPath).unwrap();
    std.fs.Files.delete(overflowPath + ".incomplete.status").unwrap();

    var failurePath = '/tmp/robotkit-${std.process.Environment.id()}-write-failure';
    std.fs.Files.createDirectory(failurePath).unwrap();
    throws(() -> new McapRobotRecording(failurePath, 1024, false),
      "MCAP writer creation reports output open failure synchronously");
    check(!std.fs.Files.metadata(failurePath + ".incomplete").isOk(),
      "failed writer creation removes its incomplete marker");
    std.fs.Files.delete(failurePath).unwrap();

  }
}
