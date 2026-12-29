package tests;

import materia.robot.behavior.WorldBehavior;
import materia.robot.behavior.WorldBehaviorContext;
import materia.robot.behavior.WorldBehaviorRunner;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.protocol.ImageDetectionObservationMsg;
import materia.robot.protocol.RobotMessageType;
import materia.robot.protocol.RobotProtocol;
import materia.robot.recording.McapRecordingReader;
import materia.robot.recording.McapRobotRecording;
import materia.robot.recording.RecordingChannels;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.remote.RemoteRobot;
import materia.robot.streams.ImageDetection;
import materia.robot.streams.ImageDetectionObservation;
import std.Int64;

private class EventBehavior implements WorldBehavior {
  public var seen:Int = 0;
  public function new() {}
  public function update(context:WorldBehaviorContext):Void seen += context.events.length;
}

private class LocalEventBehavior implements materia.robot.behavior.RobotBehavior {
  public var observations:Int = 0;
  public function new() {}
  public function update(context:materia.robot.behavior.RobotContext):Void for (event in context.events)
    if (event is Observation(_, _)) {
    observations++;
  }
}

@:access(materia.robot.remote.RemoteRobot) class RobotEventTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function observation(sequence:Int):ImageDetectionObservation return ImageDetectionObservation({
    producerId: "robotd/front",
    pipelineId: "front",
    sensorId: "camera",
    modelId: "model",
    modelDigest: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    sourceFrameId: "frame/camera"
  },
    {
      sequence: Int64.ofInt(sequence),
      sourceTimestampNs: Int64.ofInt(10),
      receivedTimestampNs: Int64.ofInt(20),
      sourceClockId: "camera.clock",
      receivedClockId: "host.clock",
      completedTimestampNs: Int64.ofInt(30),
      completedClockId: "host.clock"
    },
    [ImageDetection("box", 0.9, 1, 2, 3, 4)],
    0);

  public static function run():Int {
    final ring = RobotEventRing(2);
    for (index in 1...4) ring.publish(observation(index));
    final first = ring.events(Int64.ofInt(0), 1);
    check(first.length == 1 && switch first[0] {
      case Overflow(ordinal, count):
        Int64.compare(ordinal, Int64.ofInt(1)) == 0 && count == 1;
      case _:
        false;
    }, "slow consumer receives one overflow marker");
    final retained = ring.events(RobotEventRing.ordinalOf(first[0]), 4);
    check(retained.length == 2 && Int64.compare(RobotEventRing.ordinalOf(retained[1]), Int64.ofInt(3)) == 0,
      "retained event order is monotonic");

    final message = ImageDetectionObservationMsg.fromObservation(Int64.ofInt(42), Int64.ofInt(9), observation(7));
    final frame = RobotProtocol.imageDetectionObservation(message);
    check(frame.messageType == RobotMessageType.ImageDetectionObservation, "detection uses message type 19");
    final decoded = RobotProtocol.decodeImageDetectionObservation(frame);
    check(decoded.ordinal == message.ordinal && decoded.toObservation().detections[0].width == 3,
      "wire round trip keeps ordinal and pixel box");

    final remote = RemoteRobot("robot-events");
    final wireRemote = RemoteRobot("wire-events");
    wireRemote.onImageDetection(ImageDetectionObservationMsg.fromObservation(Int64.ofInt(42),
      Int64.ofInt(1),
      observation(1)));
    wireRemote.onImageDetection(ImageDetectionObservationMsg.fromObservation(Int64.ofInt(42),
      Int64.ofInt(3),
      observation(3)));
    final wireGap = wireRemote.events(Int64.ofInt(1), 10);
    check(wireGap.length == 2 && switch wireGap[0] {
      case Overflow(ordinal, count):
        Int64.compare(ordinal, Int64.ofInt(2)) == 0 && count == 1;
      case _:
        false;
    }
      && switch wireGap[1] {
      case Observation(ordinal, _):
        Int64.compare(ordinal, Int64.ofInt(3)) == 0;
      case _:
        false;
    }, "wire observation gaps become overflow events");
    wireRemote.close();
    final memory = RobotRecording();
    memory.recordSnapshot(remote.snapshot());
    final recording = RecordingRobot(remote, memory);
    remote.publishObservation(observation(7));
    final behavior = EventBehavior();
    final runner = WorldBehaviorRunner(behavior);
    runner.update(recording);
    runner.update(recording);
    check(behavior.seen == 1, "behavior receives event once even without a new snapshot");
    check(memory.entries.length >= 3, "recording captures observation alongside snapshot");
    final channel = RecordingChannels().get("perception.image_detections");
    check(channel != null, "perception recording channel is registered");
    if (channel != null) {
      final encoded = channel.encode(memory.entries[1]);
      final decodedEntry = channel.decode(encoded);
      check(decodedEntry.robotId == "robot-events" && switch decodedEntry.event {
        case Channel(_, _, payload):
          final event = cast(payload, RobotEvent);
          Int64.compare(RobotEventRing.ordinalOf(event), Int64.ofInt(1)) == 0;
        case _:
          false;
      }, "MCAP channel keeps logical robot and event ordinal");
    }
    final path = '/tmp/robotkit-perception-${std.process.Environment.id()}.mcap';
    final writer = McapRobotRecording(path);
    writer.recordSnapshot(remote.snapshot());
    writer.recordRobotEvent(remote.id(), RobotEvent.Observation(Int64.ofInt(1), observation(7)));
    writer.close();
    final persisted = McapRecordingReader.load(path);
    check(persisted.entries.length == 2 && switch persisted.entries[1].event {
      case Channel(id, name, payload):
        id == "robot-events" && name == "perception.image_detections"
          && Int64.compare(RobotEventRing.ordinalOf(cast(payload, RobotEvent)),
          Int64.ofInt(1)) == 0;
      case _:
        false;
    }, "MCAP persists the typed detection channel and ordinal");
    std.fs.Files.delete(path).unwrap();
    final replay = ReplayRobot("robot-events", memory);
    check(replay.events(Int64.ofInt(0), 10).length == 0, "replay waits for recorded event");
    check(replay.advance(), "replay advances to event");
    final replayed = replay.events(Int64.ofInt(0), 10);
    check(replayed.length == 1 && Int64.compare(RobotEventRing.ordinalOf(replayed[0]), Int64.ofInt(1)) == 0,
      "replay restores original event ordinal");
    replay.close();
    recording.close();
    final gapRecording = RobotRecording();
    gapRecording.recordRobotEvent("robot-events", RobotEvent.Observation(Int64.ofInt(1), observation(1)));
    gapRecording.recordRobotEvent("robot-events", RobotEvent.Observation(Int64.ofInt(3), observation(3)));
    final gapReplay = ReplayRobot("robot-events", gapRecording);
    check(gapReplay.advance(), "replay advances over the ordinal gap");
    final gapEvents = gapReplay.events(Int64.ofInt(1), 10);
    check(gapEvents.length == 2 && switch gapEvents[0] {
      case Overflow(ordinal, count):
        Int64.compare(ordinal, Int64.ofInt(2)) == 0 && count == 1;
      case _:
        false;
    }
      && switch gapEvents[1] {
      case Observation(ordinal, _):
        Int64.compare(ordinal, Int64.ofInt(3)) == 0;
      case _:
        false;
    }, "replay emits the same overflow gap as the live ring");
    gapReplay.close();
    final localBehavior = LocalEventBehavior();
    final localRunner = materia.robot.behavior.RobotBehaviorRunner(localBehavior);
    final runtimeSnapshot = materia.robot.runtime.RobotSnapshot(Int64.ofInt(1), Int64.ofInt(1), Int64.ofInt(10), {
      mode: 1,
      safety: 0,
      endpoint: 0,
      faultCode: 0
    }, {
      q: [],
      dq: [],
      effort: []
    }, {receivedTimestampNs: Int64.ofInt(20)});
    localRunner.update(runtimeSnapshot, Int64.ofInt(20));
    localRunner.offerEvent(RobotEvent.Observation(Int64.ofInt(1), observation(1)));
    localRunner.update(runtimeSnapshot, Int64.ofInt(21));
    check(localBehavior.observations == 1, "local robotd behavior receives observation without a new snapshot");
    println('RobotKit robot event tests passed ($assertions assertions)');
    return assertions;
  }
}
