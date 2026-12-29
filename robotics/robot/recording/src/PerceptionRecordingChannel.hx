package materia.robot.recording;

import materia.robot.core.RobotEvent;
import materia.robot.core.RobotId;
import std.wire.WireFailure;

import materia.robot.protocol.ImageDetectionObservationMsg;
import std.Int64;
import std.bytes.Bytes;
import std.wire.MessagePack;

/** The same wire value is stored in MCAP and sent over RKF1. */
class PerceptionRecordingChannel implements RecordingChannel<ImageDetectionObservationMsg> {
  public function new() {}
  public function name():String return "perception.image_detections";
  public function wireClass():String return "ImageDetectionObservationMsg";
  public function schemaData():String return RecordingSchemas.forChannel(name());
  public function toWire(entry:RobotRecordingEntry):ImageDetectionObservationMsg return switch entry.event {
    case Channel(_, "perception.image_detections", payload):
      final event = payload as? RobotEvent
        ?? throw Exception("Expected RobotEvent payload for perception.image_detections");
      switch event {
        case Observation(ordinal, observation):
          final value = ImageDetectionObservationMsg.fromObservation(Int64.ofInt(0), ordinal, observation);
          value.logicalRobotId = entry.robotId;
          value;
        case Overflow(_, _):
          throw "Overflow is not a detection observation";
      }
    case _:
      throw "Recording event is not a perception observation";
  };
  public function fromWire(value:ImageDetectionObservationMsg):RobotRecordingEvent return Channel(value.logicalRobotId,
    name(),
    RobotEvent.Observation(value.ordinal, value.toObservation()));
  public function robotId(value:ImageDetectionObservationMsg):RobotId return value.logicalRobotId;
  public function encode(value:ImageDetectionObservationMsg):Bytes return MessagePack.encode(value);
  public function decode(bytes:Bytes):ImageDetectionObservationMsg return switch MessagePack.decode<ImageDetectionObservationMsg>(bytes) {
    case Ok(value): value;
    case Err(error): throw WireFailure(error);
  };
}
