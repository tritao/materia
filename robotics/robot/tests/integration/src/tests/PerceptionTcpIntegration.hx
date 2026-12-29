package tests;

import haxeon.platform.app.Runtime;
import materia.robot.behavior.WorldBehavior;
import materia.robot.behavior.WorldBehaviorContext;
import materia.robot.behavior.WorldBehaviorRunner;
import materia.robot.core.RobotEvent;
import materia.robot.core.RobotEventRing;
import materia.robot.recording.RecordingRobot;
import materia.robot.recording.ReplayRobot;
import materia.robot.recording.RobotRecording;
import materia.robot.worldd.WorldHost;
import std.Int64;

private class DetectionBehavior implements WorldBehavior {
  public var count:Int = 0;
  public function new() {}
  public function update(context:WorldBehaviorContext):Void for (event in context.events) switch event {
    case Observation(_, value):
      if (value.detections.length > 0) count++;
    case Overflow(_, _):
      // A late subscriber sees the gap before retained observations.
  }
}

class PerceptionTcpIntegration {
  public static function run(host:String, port:Int):Void {
    final runtime = Runtime.start();
    final worldHost = WorldHost();
    final remote = worldHost.addRemoteRobot("tcp-perception", false, null, IntegrationCredentials.controller());
    remote.enableCamera();
    remote.enableObservations();
    var failure:Null<Exception> = null;
    try {
      remote.connect(host, port, runtime.events);
      final recording = RobotRecording();
      final recorded = RecordingRobot(remote, recording);
      final behavior = DetectionBehavior();
      final runner = WorldBehaviorRunner(behavior);
      var event:Null<RobotEvent> = null;
      for (tick in 0...500) {
        while (runtime.events.poll()) {}
        worldHost.step(Int64.fromFloat((tick + 1) * 10000000.0));
        runner.update(recorded);
        final available = remote.events(Int64.ofInt(0), 8);
        for (candidate in available) {
          switch candidate {
            case Observation(_, _) if (event == null):
              event = candidate;
            case Observation(_, _):
            case Overflow(_, _):
          }
        }
        if (event != null && behavior.count > 0) break;
        runtime.events.wait(0.01);
      }
      if (event == null) throw "robotd detection did not reach RemoteRobot over TCP";
      final observation = switch event {
        case Observation(_, value):
          value;
        case _:
          throw "unexpected event";
      };
      if (observation.detections.length != 1
        || observation.sourceFrameId == "") {
        throw "TCP detection lost image boxes or provenance";
      }
      if (behavior.count < 1) throw "World behavior did not receive TCP observation";
      final replay = ReplayRobot(remote.id(), recording);
      while (replay.advance()) {}
      final liveEvents = remote.events(Int64.ofInt(0), 256);
      final replayed = replay.events(Int64.ofInt(0), 256);
      if (liveEvents.length != replayed.length) throw "Replay changed event count";
      for (index in 0...liveEvents.length) {
        if (Int64.compare(RobotEventRing.ordinalOf(liveEvents[index]),
          RobotEventRing.ordinalOf(replayed[index])) != 0) {
          throw "Replay changed event order";
        }
        switch [liveEvents[index], replayed[index]] {
          case [Observation(_, live), Observation(_, copy)]:
            if (live.producerId != copy.producerId
              || live.sequence != copy.sequence || live.sourceFrameId != copy.sourceFrameId
              || live.detections.length != copy.detections.length) {
              throw "Replay changed observation payload";
            }
          case [Overflow(_, liveCount), Overflow(_, copyCount)]:
            if (liveCount != copyCount) throw "Replay changed overflow gap";
          case _:
            throw "Replay changed event kind";
        }
      }
      replay.close();
      println("robotd perception reached RemoteRobot, behavior, recording and replay");
    } catch (error:Exception) failure = error;
    worldHost.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }
}
