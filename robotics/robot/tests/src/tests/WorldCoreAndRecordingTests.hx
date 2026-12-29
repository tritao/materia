package tests;

import RobotKitRuntime;
import materia.robot.behavior.HoldJointBehavior;
import materia.robot.behavior.WorldBehaviorRunner;
import materia.robot.core.RobotCommand;
import materia.robot.core.RobotFault;
import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.core.StopMode;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.execution.ProcessTimedEvent;
import materia.robot.execution.TrajectorySegment;
import materia.robot.model.Sensor;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRecordingStatus;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingChannels;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.recording.RobotRecordingEntry;
import materia.robot.streams.CameraImage;
import materia.robot.world.RobotWorld;
import materia.robot.world.RobotWorldEvent;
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
    final segment = TrajectorySegment(Int64.ofInt(0), Int64.ofInt(100000000), [[0.0, 1.0], [0.0, -1.0]]);
    final plan = ExecutionPlanSubmission(Int64.ofInt(7), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [0.0, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    }, [segment], {endsAtRest: false});
    check(plan.segments.length == 1, "execution plan uses polynomial payload");
    check(plan.copy().segments[0].coefficients[1][1] == -1.0, "execution plan copy keeps coefficients");
    final controlled = ExecutionPlanSubmission(Int64.ofInt(9), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [0.0, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    }, [segment], {
      endsAtRest: false,
      jerkUnchecked: false,
      purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
      pathClock: materia.robot.execution.PathClockPolicy(20, Int64.ofInt(50000000), 0.001)
    });
    final portable = materia.robot.protocol.PlanSubmission.fromWorld(Int64.ofInt(1), controlled);
    final restored = portable.toWorld();
    check(restored.pathClock != null && restored.pathClock.widthPeriods == 20 && restored.pathClock.primaryDurationNs
      == Int64.ofInt(50000000) && restored.pathClock.derivativeMargin == 0.001 && !restored.pathClock.restartFromHeld,
      "remote conversion preserves the publication clock policy");
    portable.pathClock = null;
    var clockLossRejected = false;
    try portable.toWorld() catch (_:Exception) clockLossRejected = true;
    check(clockLossRejected, "remote conversion refuses a lost required clock policy");
    final clockRecording = RobotRecording();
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
    try ExecutionPlanSubmission(Int64.ofInt(8), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [0.0, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    }, [
      segment,
      TrajectorySegment(Int64.ofInt(100000001), Int64.ofInt(100000000), [[0.1, 1.0], [-0.1, -1.0]])
    ])
    catch (_:Exception) gapRejected = true;
    check(gapRejected, "execution plan rejects a one-nanosecond segment gap");
    var eventRejected = false;
    try ExecutionPlanSubmission(Int64.ofInt(8), Int64.ofInt(1), Int64.ofInt(1), 0, {
      position: [0.0, 0.0],
      velocity: [0.0, 0.0],
      acceleration: [0.0, 0.0]
    }, [segment], {
      endsAtRest: false,
      events: [ProcessTimedEvent(Int64.ofInt(100000001), "test", ProcessEventValue.Digital(true))]
    }) catch (_:Exception)
      eventRejected = true;
    check(eventRejected, "execution plan rejects an event beyond its payload duration");
    final recording = RobotRecording();
    recording.recordCommand(RobotCommand.ExecutionPlan(plan));
    final replayed = roundTripRecording(recording.entries[0]);
    switch replayed.event {
      case Command(ExecutionPlan(value)):
        check(value.planId == Int64.ofInt(7) && value.segments[0].degree == 1,
          "polynomial plan survives recording round trip");
      case _:
        throw "Expected recorded polynomial plan";
    }
  }

  static function testAttachDetachAndIdentity():Void {
    final world = RobotWorld();
    final robot = FakeRobot("warehouse/forklift-17");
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
    final world = RobotWorld();
    var events = 0;
    final subscription = world.subscribe(_ -> events++);
    final left = FakeRobot("left");
    final right = FakeRobot("right");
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
    final world = RobotWorld();
    final doneMutex = Mutex();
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
    final world = RobotWorld();
    final robot = FakeRobot("arm");
    robot.positions = [1.0, 2.0];
    world.attach(robot);
    final first = world.snapshot();
    robot.positions[0] = 9.0;
    robot.emitChange();
    final second = world.snapshot();
    final firstRobot = first.robot("arm");
    final secondRobot = second.robot("arm");
    check(firstRobot != null && firstRobot.positions.get(0) == 1.0, "old snapshot owns copied arrays");
    check(secondRobot != null && secondRobot.positions.get(0) == 9.0, "new snapshot observes new state");
    first.robots().truncate(0);
    check(second.robot("arm") != null, "snapshot maps are independent");
    world.close();
  }

  static function testForwardingAndLifecycle():Void {
    final world = RobotWorld();
    final robot = FakeRobot("arm");
    world.attach(robot);
    final command = RobotCommand.JointTargets([materia.robot.core.JointTarget.position(3, 1.25)], Int64.ofInt(99));
    world.submit("arm", command);
    equal('${robot.lastCommand}', '$command', "command forwarded to selected robot");
    world.stop("arm", StopMode.Emergency);
    equal('${robot.lastStop}', '${StopMode.Emergency}', "stop forwarded to selected robot");
    world.resetSafety("arm");
    equal(robot.resetCount, 1, "safety reset acknowledgement forwarded to selected robot");
    throws(() -> world.attach(FakeRobot("arm")), "duplicate logical ID rejected");
    world.close();
    check(robot.closed, "world closes attached robot it owns");
    equal(robot.listener, null, "world clears listener before close");
    world.close();
    equal(robot.closeCount, 1, "world close is idempotent");
    throws(() -> world.submit("arm", command), "closed world rejects commands");
  }

  static function testRecordingEventLog():Void {
    final world = RobotWorld();
    final recording = RobotRecording();
    final subscription = recording.attach(world);
    final robot = FakeRobot("recorded-arm");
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
    final snapshot = world.snapshot().robot("recorded-arm");
    check(snapshot != null, "recording test has a robot snapshot");
    recording.recordCommand(RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, 0.5)], null));
    recording.recordSnapshot(snapshot ?? throw Exception("Missing snapshot"));
    recording.recordFault(RobotFault("fault-1", 7, "test fault", false));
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
    final recording = RobotRecording();
    recording.recordCommand(RobotCommand.JointTargets([materia.robot.core.JointTarget.position(0, 99.0)], null),
      "robot-a");
    recording.recordSnapshot(RobotSnapshot("robot-a", Int64.ofInt(7), Int64.ofInt(100), {
      positions: [1.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(200),
      sensors: [],
      sourceClockId: "robot-a.boot-1",
      receivedClockId: "host"
    }));
    recording.recordSnapshot(RobotSnapshot("robot-b", Int64.ofInt(7), Int64.ofInt(100), {
      positions: [9.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(200),
      sensors: [],
      sourceClockId: "robot-b.boot-1",
      receivedClockId: "host"
    }));
    recording.recordSensor("robot-b",
      SensorFrame("wrong", "imu", "b/frame", Int64.ofInt(1), Int64.ofInt(101), [9.0], {
        receivedTimestampNs: Int64.ofInt(201),
        linkId: "b/link"
      }));
    recording.recordSensor("robot-a",
      SensorFrame("imu", "imu", "a/frame", Int64.ofInt(1), Int64.ofInt(101), [1.0], {
        receivedTimestampNs: Int64.ofInt(201),
        linkId: "a/link",
        sourceClockId: "robot-a.boot-1",
        receivedClockId: "host"
      }));
    recording.recordFault(RobotFault("robot-b", 90, "wrong robot", true));
    recording.recordFault(RobotFault("robot-a", 12, "selected fault", false));
    // The source sequence repeats after a reset; clock identity distinguishes the observation.
    recording.recordSnapshot(RobotSnapshot("robot-a", Int64.ofInt(7), Int64.ofInt(1), {
      positions: [2.0],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(300),
      sensors: [],
      sourceClockId: "robot-a.boot-2",
      receivedClockId: "host"
    }));

    final originalCommandCount = recording.commands.length;
    final replay = ReplayRobot("robot-a", recording);
    equal(replay.snapshot().id, "robot-a", "replay selects one recorded robot");
    equal(replay.snapshot().positions.get(0), 1.0, "replay begins with selected robot snapshot");
    final runner = WorldBehaviorRunner(HoldJointBehavior(0, 0.25));
    equal(runner.update(replay), 1, "behavior consumes initial replay observation");
    equal(recording.commands.length, originalCommandCount, "replay leaves historical commands unchanged");
    equal(replay.generatedCommands.commands.length, 1, "replay captures generated commands separately");

    check(replay.advance(), "replay advances to the next control event with intervening stream samples");
    equal(replay.streams().latestFrames().length, 1, "replay applies selected sensor event");
    equal(replay.streams().latestFrames()[0].sensorId, "imu", "replay excludes another robot sensor");
    final replayFault:RobotFault = replay.fault() ?? throw Exception("Missing replay fault");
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
    final source = [
      materia.robot.core.JointTarget.position(0, 0.4),
      materia.robot.core.JointTarget.velocity(1, -0.25),
      materia.robot.core.JointTarget.effort(2, 3.5)
    ];
    final recording = RobotRecording();
    recording.recordCommand(RobotCommand.JointTargets(source, null), "batch-robot");
    source[0] = materia.robot.core.JointTarget.position(0, 9.0);
    source.pop();
    final recorded = recording.commands[0];
    switch recorded {
      case JointTargets(targets, _):
        equal(targets.length, 3, "recording owns the full command batch");
        equal(targets[0].target, 0.4, "recording copies immutable target values");
        equal('${targets[1].mode}',
          '${materia.robot.core.JointTargetMode.Velocity}',
          "recording preserves velocity interpretation");
        equal('${targets[2].mode}',
          '${materia.robot.core.JointTargetMode.Effort}',
          "recording preserves effort interpretation");
      case _:
        check(false, "recording retains a joint target batch");
    }

    final decoded = roundTripRecording(recording.entries[0]);
    switch decoded.event {
      case Command(JointTargets(targets, _)):
        equal(targets.length, 3, "recording codec round-trips every target in a batch");
        equal('${targets[0].mode}',
          '${materia.robot.core.JointTargetMode.Position}',
          "recording codec preserves position mode");
        equal(targets[1].target, -0.25, "recording codec preserves velocity values");
        equal(targets[2].target, 3.5, "recording codec preserves effort values");
      case _:
        check(false, "recording codec decodes a command batch");
    }

    final replay = ReplayRobot("batch-robot", recording);
    replay.submit(RobotCommand.JointTargets([
      materia.robot.core.JointTarget.position(0, -0.1),
      materia.robot.core.JointTarget.velocity(1, 0.5)
    ],
      null));
    switch replay.generatedCommands.commands[0] {
      case JointTargets(targets, _):
        equal(targets.length, 2, "replay captures generated commands as one batch");
        equal('${targets[1].mode}',
          '${materia.robot.core.JointTargetMode.Velocity}',
          "replay preserves generated target modes");
      case _:
        check(false, "replay generated command keeps batch form");
    }
    replay.close();
    throws(() -> materia.robot.core.JointTarget.copyBatch([
      materia.robot.core.JointTarget.position(0, 0.0),
      materia.robot.core.JointTarget.effort(0, 1.0)
    ]),
      "duplicate joints rejected within one atomic batch");
  }

  static function testMcapRoundTrip():Void {
    final path = '/tmp/robotkit-${std.process.Environment.id()}-roundtrip.mcap';
    final writer = McapRobotRecording(path, 1024 * 1024);
    final sensor = SensorFrame("lidar/front", "lidar", "frame/front", Int64.parseString("9007199254740993"),
      Int64.parseString("9223372036854775000"), [
        1.25,
        2.5
      ], {
        receivedTimestampNs: Int64.parseString("9223372036854775001"),
        linkId: "link/base",
        mountPosition: [0.1, 0.2, 0.3],
        mountRotation: [0.0, 0.0, 0.0, 1.0],
        sourceClockId: "robot-a.reset-2",
        receivedClockId: "host.monotonic"
      });
    final cameraBytes = std.bytes.Bytes.alloc(6);
    for (index in 0...6) cameraBytes.set(index, index + 1);
    final camera = SensorFrame("camera/front", "camera", "frame/camera-front", Int64.ofInt(9), Int64.ofInt(150), [], {
      receivedTimestampNs: Int64.ofInt(160),
      linkId: "link/base",
      mountPosition: [0.2, 0.0, 0.8],
      mountRotation: [0.0, 0.0, 0.0, 1.0],
      sourceClockId: "robot-a.reset-2",
      receivedClockId: "host.monotonic",
      image: CameraImage(2, 1, "rgb8", cameraBytes)
    });
    final corruptSensor = materia.robot.recording.RobotRecordingCodec.sensor(camera, "robot-a");
    corruptSensor.mountPosition = [0.0, 0.0];
    var decodeError = "";
    try materia.robot.recording.RobotRecordingCodec.readSensor(corruptSensor) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.contains("mount dimensions"), "recorded sensor mount position requires three finite values");
    corruptSensor.mountPosition = [0.0, 0.0, 0.0];
    corruptSensor.mountRotation = [0.0, 0.0, 0.0, 2.0];
    decodeError = "";
    try materia.robot.recording.RobotRecordingCodec.readSensor(corruptSensor) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.contains("unit quaternion"), "recorded sensor mount rotation requires unit length");
    final first = RobotSnapshot("robot-a", Int64.parseString("9007199254740995"),
      Int64.parseString("9223372036854775000"), {
        positions: [0.5],
        velocities: [0.25],
        efforts: [0.125]
      }, 1, 0, {
        receivedTimestampNs: Int64.parseString("9223372036854775002"),
        sensors: [sensor, camera],
        sourceClockId: "robot-a.reset-2",
        receivedClockId: "host.monotonic",
        safety: RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
      });
    final corruptSnapshot = materia.robot.recording.RobotRecordingCodec.snapshot(first);
    corruptSnapshot.positions = [Math.sqrt(-1.0)];
    decodeError = "";
    try materia.robot.recording.RobotRecordingCodec.readSnapshot(corruptSnapshot) catch (error:Exception) decodeError =
      '$error';
    check(decodeError.contains("not finite"), "recorded snapshot rejects non-finite joint values");
    final second = RobotSnapshot("robot-b", Int64.ofInt(3), Int64.ofInt(10), {
      positions: [0.75],
      velocities: [],
      efforts: []
    }, 1, 0, {
      receivedTimestampNs: Int64.ofInt(20),
      sensors: [],
      sourceClockId: "robot-b.boot-1",
      receivedClockId: "host.monotonic"
    });
    writer.recordCommand(RobotCommand.JointTargets([
      materia.robot.core.JointTarget.position(0, 0.75),
      materia.robot.core.JointTarget.velocity(1, -0.25),
      materia.robot.core.JointTarget.effort(2, 3.5)
    ],
      Int64.parseString("9223372036854775003")),
      "robot-a");
    writer.recordSnapshot(first);
    writer.recordSensor("robot-a", sensor);
    writer.recordSensor("robot-a", camera);
    writer.recordFault(RobotFault("robot-b", 42, "recorded fault", false));
    final robots = Map<RobotId, RobotSnapshot>();
    robots.set(first.id, first);
    robots.set(second.id, second);
    writer.recordWorld(materia.robot.world.WorldSnapshot(7, 2, Int64.ofInt(0), robots, Int64.ofInt(50)));
    writer.recordEvent(RobotWorldEvent.RobotChanged("robot-a"));
    writer.recordProcessEvent("robot-a",
      FiredProcessEvent(Int64.ofInt(91),
      "sprayer.flow",
      ProcessEventValue.Analog(1.25),
      Int64.ofInt(300),
      Int64.ofInt(310),
      RobotKitRuntimeConstants.RK_EVENT_SCHEDULED));
    writer.close();

    final loaded = McapRecordingReader.load(path);
    var v5Path = std.fs.Files.workingDirectory().toString() + "/robotics/robot/tests/fixtures/recording-v5.mcap";
    if (!std.fs.Files.metadata(v5Path).isOk()) {
      v5Path = std.fs.Files.workingDirectory().toString()
        + "/fixtures/recording-v5.mcap";
    }
    var v5Error = "";
    try McapRecordingReader.load(v5Path) catch (error:Exception) v5Error = '$error';
    check(v5Error.contains("schema version is not 9"), "Haxe reader rejects a pre-v7 MCAP file");
    final v5Parts = v5Path.splitOnceLast("/");
    final fixtureRoot = v5Parts == null ? "" : v5Parts.before + "/";
    final mismatchPath = fixtureRoot + "recording-schema-mismatch.mcap";
    var mismatch = McapRecordingReader(mismatchPath, null, true);
    var schemaError = "";
    try mismatch.next() catch (error:Exception) schemaError = '$error';
    mismatch.close();
    check(schemaError.contains("schema mismatch"), "strict Haxe reader rejects an embedded schema mismatch");
    mismatch = McapRecordingReader(mismatchPath);
    check(mismatch.next() == null && mismatch.skippedUnknown == 1,
      "non-strict Haxe reader counts an embedded schema mismatch");
    mismatch.close();
    final foreignPath = fixtureRoot + "recording-foreign.mcap";
    final foreign = McapRecordingReader(foreignPath);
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
          '${materia.robot.core.JointTargetMode.Velocity}',
          "MCAP preserves velocity mode");
        equal(targets[2].target, 3.5, "MCAP preserves effort target value");
        equal(expiry, Int64.parseString("9223372036854775003"), "MCAP preserves command deadline integer");
      case _:
        check(false, "MCAP preserves command batch variant");
    }
    final recordedFrames:Array<SensorFrame> = [];
    for (event in loaded.events) {
      if (event is Sensor(_, frame)) {
        recordedFrames.push(frame);
      }
    }
    equal(loaded.snapshots[0].sourceTimestampNs, first.sourceTimestampNs, "MCAP preserves exact 64-bit timestamps");
    equal(loaded.snapshots[0].sourceSequence, first.sourceSequence, "MCAP preserves exact 64-bit sequences");
    equal(loaded.snapshots[0].sourceClockId, "robot-a.reset-2", "MCAP preserves reset clock identity");
    equal(loaded.snapshots[0].safety, first.safety, "MCAP preserves robot safety state");
    equal(recordedFrames[0].frameId, "frame/front", "MCAP preserves sensor frame identity");
    equal(recordedFrames[0].mountPosition.get(2), 0.3, "MCAP preserves sensor mount");
    final recordedCamera:CameraImage = recordedFrames[1].image ?? throw Exception("Missing recorded camera");
    check(recordedCamera != null && recordedCamera.width == 2
      && recordedCamera.encoding == "rgb8" && recordedCamera.bytes().get(0) == 1 && recordedCamera.bytes().get(5) == 6,
      "MCAP preserves camera dimensions, encoding, and pixels");
    equal(loaded.worlds[0].robotIds().length, 2, "MCAP preserves multiple robots");
    for (index in 0...loaded.entries.length) {
      equal(loaded.entries[index].ordinal,
        Int64.ofInt(index),
        "MCAP uses arrival ordinals");
    }
    final replay = ReplayRobot("robot-a", loaded);
    final behavior = WorldBehaviorRunner(HoldJointBehavior(0, 0.25));
    equal(behavior.update(replay), 1, "reloaded observations use unchanged behavior APIs");
    replay.close();
    if (std.process.Environment.variable("ROBOTKIT_KEEP_MCAP") == null) std.fs.Files.delete(path).unwrap();
    else println('RobotKit MCAP fixture: $path');
    for (compression in ["none", "lz4"]) {
      final variantPath = '/tmp/robotkit-${std.process.Environment.id()}-$compression-v7.mcap';
      final channels = RecordingChannels();
      channels.register(TestRecordingChannel());
      final pixels = std.bytes.Bytes.alloc(512 * 1024 * 3);
      for (index in 0...pixels.length) pixels.set(index, index % 251);
      final variant = McapRobotRecording(variantPath, 2 * 1024 * 1024, false, compression, channels);
      variant.recordSensor("camera-robot",
        SensorFrame("camera", "camera", "optical", Int64.ofInt(1), Int64.ofInt(2), [], {
          receivedTimestampNs: Int64.ofInt(3),
          linkId: "mount",
          sourceClockId: "clock",
          receivedClockId: "host",
          image: CameraImage(512, 1024, "rgb8", pixels)
        }));
      final custom = TestRecordingPayload {robotId = "camera-robot", value = 42};
      variant.recordChannel("camera-robot", "custom", custom);
      variant.close();
      final known = McapRecordingReader(variantPath);
      final sensorEntry = known.next();
      check(sensorEntry != null, "camera event round-trips with " + compression);
      final decoded = McapRecordingReader.load(variantPath);
      switch decoded.entries[0].event {
        case Sensor(_, frame):
          final image:CameraImage = frame.image ?? throw Exception("Missing image");
          check(image.bytes().length == pixels.length && image.bytes().get(1001) == pixels.get(1001),
            "large raw camera image round-trips with " + compression);
        case _:
          throw "Expected camera event";
      }
      equal(known.next(), null, "unknown custom channel is skipped");
      equal(known.skippedUnknown, 1, "unknown custom channel is counted");
      known.close();
      final strict = McapRecordingReader(variantPath, null, true);
      strict.next();
      throws(() -> strict.next(), "strict reader rejects unknown custom channel");
      strict.close();
      final customReader = McapRecordingReader(variantPath, channels);
      customReader.next();
      final customEntry = customReader.next();
      if (customEntry == null) throw "Expected custom channel event";
      switch customEntry.event {
        case Channel(robotId, "custom", payload):
          final value = cast(payload, TestRecordingPayload);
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
    final longPath = '/tmp/robotkit-${std.process.Environment.id()}-long.mcap';
    final writer = McapRobotRecording(longPath, 16 * 1024 * 1024, false);
    equal(writer.memory, null, "file-only recording disables in-memory retention");
    for (index in 0...1000) {
      writer.recordSnapshot(RobotSnapshot("long", Int64.ofInt(index), Int64.ofInt(index), {
        positions: [index],
        velocities: [],
        efforts: []
      }, 1, 0, {
        receivedTimestampNs: Int64.ofInt(index),
        sensors: [],
        sourceClockId: "long.clock",
        receivedClockId: "host"
      }));
    }
    writer.close();
    final terminal = McapRecordingReader.status(longPath);
    check(terminal != null, "terminal recording status survives close");
    final terminalValue:McapRecordingStatus = terminal ?? throw Exception("Missing terminal status");
    equal(terminalValue.written, Int64.ofInt(1000), "persisted status retains write count");
    final cursor = McapRecordingReader(longPath);
    var count = 0;
    var firstTime = Int64.ofInt(0);
    while (true) {
      final entry = cursor.next();
      if (entry == null) break;
      final entryValue:RobotRecordingEntry = entry ?? throw Exception("Missing entry");
      if (count == 0) firstTime = entryValue.recordingTimestampNs;
      count++;
    }
    cursor.close();
    equal(count, 1000, "incremental reader traverses a long recording");
    check(Int64.compare(firstTime, Int64.ofInt(0)) > 0, "recording timestamp is captured independently");
    std.fs.Files.delete(longPath).unwrap();
    std.fs.Files.delete(longPath + ".incomplete.status").unwrap();

    final overflowPath = '/tmp/robotkit-${std.process.Environment.id()}-overflow.mcap';
    final overflow = McapRobotRecording(overflowPath, 1, false);
    throws(() -> overflow.recordSnapshot(RobotSnapshot("overflow", Int64.ofInt(1), Int64.ofInt(1), {
      positions: [1.0],
      velocities: [],
      efforts: []
    }, 1, 0)),
      "byte-bounded queue reports oversized payload overflow");
    throws(overflow.close, "close reports prior recording drop");
    final overflowStatus = McapRecordingReader.status(overflowPath);
    final overflowStatusValue:McapRecordingStatus = overflowStatus ?? throw Exception("Missing overflow status");
    check(overflowStatus != null && Int64.compare(overflowStatusValue.dropped, Int64.ofInt(1)) == 0,
      "drop status survives reopening");
    std.fs.Files.delete(overflowPath).unwrap();
    std.fs.Files.delete(overflowPath + ".incomplete.status").unwrap();

    final failurePath = '/tmp/robotkit-${std.process.Environment.id()}-write-failure';
    std.fs.Files.createDirectory(failurePath).unwrap();
    throws(() -> McapRobotRecording(failurePath, 1024, false),
      "MCAP writer creation reports output open failure synchronously");
    check(!std.fs.Files.metadata(failurePath + ".incomplete").isOk(),
      "failed writer creation removes its incomplete marker");
    std.fs.Files.delete(failurePath).unwrap();

  }
}
