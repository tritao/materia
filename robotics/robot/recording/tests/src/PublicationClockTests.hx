import materia.robot.core.RobotCommand;
import materia.robot.execution.ExecutionPlanSubmission;
import materia.robot.execution.PathClockPolicy;
import materia.robot.execution.TrajectorySegment;
import materia.robot.protocol.PlanSubmission;
import materia.robot.protocol.RecordingCommandMsg;
import materia.robot.recording.RobotRecordingCodec;
import std.Int64;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.wire.MessagePack;
import std.wire.MessagePackReader;
import std.wire.MessagePackWriter;

class PublicationClockTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function omitField(bytes:Bytes, field:Int):Bytes {
    final reader = MessagePackReader(bytes);
    final count = reader.readMapHeader();
    final kept:Array<Bytes> = [];
    for (_ in 0...count) {
      final start = reader.position();
      final key = reader.readInt();
      reader.skip();
      if (key != field) kept.push(bytes.sub(start, reader.position() - start));
    }
    final header = MessagePackWriter();
    header.writeMapHeader(kept.length);
    final buffer = BytesBuffer();
    buffer.add(header.getBytes());
    for (part in kept) buffer.add(part);
    return buffer.getBytes();
  }
  static function main():Void {
    for (restart in [false, true]) {
      final plan = ExecutionPlanSubmission(Int64.ofInt(2), Int64.ofInt(1), Int64.ofInt(1), 0, {
        position: [0.0],
        velocity: [0.0],
        acceleration: [0.0]
      }, [TrajectorySegment(Int64.ofInt(0), Int64.ofInt(100000000), [[0.0]])], {
        replaceAfterPlanId: restart ? Int64.ofInt(1) : null,
        endsAtRest: true,
        jerkUnchecked: false,
        purpose: materia.robot.execution.ExecutionPlanPurpose.Program,
        pathClock: PathClockPolicy(20, Int64.ofInt(50000000), 0.001, restart)
      });
      final encoded = MessagePack.encode(PlanSubmission.fromWorld(Int64.ofInt(1), plan));
      var oldPayloadRejected = false;
      switch MessagePack.decode<PlanSubmission>(omitField(encoded, 18)) {
        case Ok(missing):
          try missing.toWorld() catch (_:Exception) oldPayloadRejected = true;
        case Err(_):
          oldPayloadRejected = true;
      }
      check(oldPayloadRejected, "old remote payload without required policy field admitted");
      final decoded = MessagePack.decode<PlanSubmission>(encoded).unwrap();
      final copy = decoded.toWorld();
      final clock = copy.pathClock;
      if (clock == null) throw "remote policy lost";
      check(clock.widthPeriods == 20, "remote width lost");
      check(clock.primaryDurationNs == Int64.ofInt(50000000), "remote duration lost");
      check(clock.derivativeMargin == 0.001 && clock.restartFromHeld == restart, "remote reserve/restart lost");
      decoded.pathClock = null;
      var refused = false;
      try decoded.toWorld() catch (_:Exception) refused = true;
      check(refused, "missing mandatory policy admitted");
      final command = RobotRecordingCodec.command(RobotCommand.ExecutionPlan(plan), "clock-test");
      final recording = MessagePack.decode<RecordingCommandMsg>(MessagePack.encode(command)).unwrap();
      switch RobotRecordingCodec.readCommand(recording) {
        case ExecutionPlan(value):
          final recordedClock = value.pathClock;
          if (recordedClock == null) throw "recording policy lost";
          check(recordedClock.widthPeriods == 20, "recording width lost");
          check(recordedClock.primaryDurationNs == Int64.ofInt(50000000), "recording duration lost");
          check(recordedClock.derivativeMargin == 0.001 && recordedClock.restartFromHeld == restart,
            "recording reserve/restart lost");
        case _:
          throw "recording command changed";
      }
    }
    for (scale in [0.05, 0.5, 1.0, 2.0]) {
      final request = materia.robot.protocol.PathControl(Int64.ofInt(1), 4, scale);
      final decoded = MessagePack.decode<materia.robot.protocol.PathControl>(MessagePack.encode(request)).unwrap();
      check(decoded.action == 4 && decoded.feedScale == scale, "remote feed override changed");
      final msg = RobotRecordingCodec.command(RobotCommand.FeedOverride(scale), "clock-test");
      final encoded = MessagePack.decode<RecordingCommandMsg>(MessagePack.encode(msg)).unwrap();
      switch RobotRecordingCodec.readCommand(encoded) {
        case FeedOverride(value):
          check(value == scale, "recorded feed override changed");
        case _:
          throw "recorded feed override command changed";
      }
      encoded.feedScale = 0;
      var rejected = false;
      try RobotRecordingCodec.readCommand(encoded) catch (_:Exception) rejected = true;
      check(rejected, "zero recorded feed override admitted");
    }
    println('Publication clock transport tests passed ($assertions assertions)');
  }
}
