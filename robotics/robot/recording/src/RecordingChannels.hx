package materia.robot.recording;

import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;

import materia.robot.recording.CoreRecordingChannels.CoreCommandChannel;
import materia.robot.recording.CoreRecordingChannels.CoreFaultChannel;
import materia.robot.recording.CoreRecordingChannels.CoreProcessEventChannel;
import materia.robot.recording.CoreRecordingChannels.CoreSensorChannel;
import materia.robot.recording.CoreRecordingChannels.CoreSnapshotChannel;
import materia.robot.recording.CoreRecordingChannels.CoreWorldChannel;
import materia.robot.recording.CoreRecordingChannels.CoreWorldEventChannel;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;

class DecodedRecordingPayload {
  public function new(public final robotId:RobotId, public final event:RobotRecordingEvent) {}
}

class RegisteredChannel {
  public function new(public final name:String,
      public final wireClass:String,
      public final schemaData:String,
      final encoder:(RobotRecordingEntry) -> Bytes,
      final decoder:(Bytes) -> DecodedRecordingPayload) {}
  public function encode(entry:RobotRecordingEntry):Bytes return encoder(entry);
  public function decode(bytes:Bytes):DecodedRecordingPayload return decoder(bytes);
}

/** Heterogeneous registry with a typed codec at each registration site. */
class RecordingChannels {
  final byName:Map<String, RegisteredChannel> = Map<String, RegisteredChannel>();
  final ordered:Array<RegisteredChannel> = [];

  public function new() {
    register(CoreCommandChannel());
    register(CoreSnapshotChannel());
    register(CoreSensorChannel());
    register(CoreFaultChannel());
    register(CoreWorldChannel());
    register(CoreWorldEventChannel());
    register(CoreProcessEventChannel());
    register(PerceptionRecordingChannel());
  }

  public function register<T>(channel:RecordingChannel<T>):Void {
    if (channel == null || channel.name() == null || channel.name() == "" || channel.wireClass() == null
      || channel.wireClass() == "" || channel.schemaData() == null || channel.schemaData() == ""
      || byName.exists(channel.name())) {
      throw "Invalid or duplicate recording channel";
    }
    final entry = RegisteredChannel(channel.name(), channel.wireClass(),
      channel.schemaData(), value -> channel.encode(channel.toWire(value)), bytes -> {
        final value = channel.decode(bytes);
        return DecodedRecordingPayload(channel.robotId(value), channel.fromWire(value));
      });
    byName.set(entry.name, entry);
    ordered.push(entry);
  }

  public function get(name:String):Null<RegisteredChannel> return byName.get(name);
  public function channels():ReadonlyArray<RegisteredChannel> return ordered;

  public static function nameOf(event:RobotRecordingEvent):String return switch event {
    case Command(_):
      "command";
    case RobotSnapshot(_):
      "snapshot";
    case Sensor(_, _):
      "sensor";
    case Fault(_):
      "fault";
    case World(_):
      "world";
    case WorldEvent(_):
      "world_event";
    case ProcessEvent(_):
      "process_event";
    case Channel(_, name, _):
      name;
  };
}
