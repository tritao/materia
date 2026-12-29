package materia.robot.recording;

import materia.robot.core.RobotSnapshot;

import RobotKitRuntime;
import std.Int64;

/** Incremental v9 MCAP cursor. Unknown channels can be skipped or rejected. */
class McapRecordingReader implements std.Disposable {
  final owner:Ownedrk_recording_reader_handle;
  public final channels:RecordingChannels;
  public private(set) var skippedUnknown:Int = 0;
  var previous:Int64 = Int64.ofInt(0);
  var hasPrevious:Bool = false;
  var closed:Bool = false;

  public function new(path:String, ?channels:RecordingChannels, public final strict:Bool = false) {
    this.channels = channels ?? RecordingChannels();
    final opened = RobotKitRuntime.rk_recording_reader_open(path);
    if (opened.status == RobotKitRuntimeConstants.RK_ERROR_UNSUPPORTED) throw "Recording schema version is not 9";
    if (opened.status
      != RobotKitRuntimeConstants.RK_OK) {
      throw 'Open recording failed with RobotKit status ${opened.status}';
    }
    owner = opened.out_reader;
  }

  public function next():Null<RobotRecordingEntry> {
    if (closed) throw "Recording reader is closed";
    while (true) {
      final message = new rk_recording_message();
      message.set_struct_size(rk_recording_message.byteSize());
      final result = RobotKitRuntime.rk_recording_reader_next(owner.borrow(), message);
      if (result.status == RobotKitRuntimeConstants.RK_ERROR_STALE_STATE) return null;
      if (result.status
        != RobotKitRuntimeConstants.RK_OK) {
        throw 'Read recording failed with RobotKit status ${result.status}';
      }
      if (message.get_schema_version() != RobotRecordingEntry.VERSION) throw "Recording schema version is not 9";
      if (hasPrevious && Int64.compare(message.get_ordinal(),
        previous) <= 0) {
        throw "Recording ordinals are not strictly increasing";
      }
      previous = message.get_ordinal();
      hasPrevious = true;
      final name = topicName(message);
      final channel = channels.get(name);
      if (channel == null) {
        if (strict) throw 'Unknown recording channel $name';
        skippedUnknown++;
        continue;
      }
      final schema = RobotKitRuntime.rk_recording_reader_schema(owner.borrow());
      if (schema.status
        != RobotKitRuntimeConstants.RK_OK) {
        throw 'Read recording schema failed with RobotKit status ${schema.status}';
      }
      final encoded = schema.schema.toString();
      final split = encoded.splitOnce("\n");
      if (split == null || split.before != channel.wireClass || split.after != channel.schemaData) {
        if (strict) throw 'Recording schema mismatch for channel $name';
        skippedUnknown++;
        continue;
      }
      final decoded = channel.decode(result.payload);
      var sourceSequence = Int64.ofInt(0);
      var sourceTimestampNs = Int64.ofInt(0);
      var sourceClockId = "unspecified";
      switch decoded.event {
        case RobotSnapshot(value):
          sourceSequence = value.sourceSequence;
          sourceTimestampNs = value.sourceTimestampNs;
          sourceClockId = value.sourceClockId;
        case Sensor(_, value):
          sourceSequence = value.sequence;
          sourceTimestampNs = value.sourceTimestampNs;
          sourceClockId = value.sourceClockId;
        case ProcessEvent(value):
          sourceTimestampNs = value.appliedOwnerTimeNs;
          sourceClockId = "runtime-owner";
        case _:
      }
      return RobotRecordingEntry(message.get_ordinal(),
        decoded.robotId,
        decoded.event,
        {
          sourceSequence: sourceSequence,
          sourceTimestampNs: sourceTimestampNs,
          sourceClockId: sourceClockId,
          recordingTimestampNs: message.get_recording_timestamp_ns(),
          schemaVersion: RobotRecordingEntry.VERSION
        });
    }
  }

  static function topicName(message:rk_recording_message):String {
    var length = 0;
    for (index in 0...128) {
      final code = message.get_topic(index);
      if (code == 0) break;
      length++;
    }
    final bytes = std.bytes.Bytes.alloc(length);
    for (index in 0...length) bytes.set(index, message.get_topic(index));
    final topic = bytes.toString();
    if (!topic.startsWith("robotkit/") || topic == "robotkit/") return topic;
    return topic.removePrefix("robotkit/");
  }

  public function close():Void {
    if (!closed) {
      owner.close();
      closed = true;
    }
  }

  public function dispose():Void {
    close();
  }

  public static function load(path:String, ?channels:RecordingChannels, strict:Bool = false):RobotRecording {
    final reader = McapRecordingReader(path, channels, strict);
    final recording = RobotRecording();
    {
      defer reader.close();
      while (true) {
        final entry = reader.next();
        if (entry == null) break;
        recording.ingest(entry);
      }
    }
    return recording;
  }

  /** Terminal writer status survives process restart in a companion status record. */
  public static function status(path:String):Null<McapRecordingStatus> {
    final statusPath = path + ".incomplete.status";
    if (!std.fs.Files.metadata(statusPath).isOk()) return null;
    final fields = Map<String, String>();
    final status = switch std.fs.Files.readText(statusPath) {
      case Ok(text): text;
      case Err(error): throw Exception('Could not read recording status $statusPath: ${error.describe()}');
    };
    for (line in status.split("\n")) {
      final split = line.splitOnce("=");
      if (split != null && split.before != "") fields.set(split.before, split.after);
    }
    return McapRecordingStatus(parseInt(fields, "state"),
      parseWide(fields, "accepted"),
      parseWide(fields, "written"),
      parseWide(fields, "dropped"),
      parseWide(fields, "queued"),
      parseWide(fields, "queued_bytes"),
      fields.exists("error") ? fields.get("error") : "");
  }
  static function parseWide(fields:Map<String, String>, name:String):Int64 return fields.exists(name)
    ? Int64.parseString(fields.get(name)) : Int64.ofInt(0);
  static function parseInt(fields:Map<String, String>, name:String):Int {
    final raw = fields.get(name);
    return raw == null ? 0 : Int.parse(raw.trim()).unwrapOr(0);
  }
}
