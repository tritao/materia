package robotkit.recording;

import robotkit.core.RobotSnapshot;

import RobotKitRuntime;
import std.Int64;

/** Incremental v9 MCAP cursor. Unknown channels can be skipped or rejected. */
class McapRecordingReader implements std.Disposable {
  final owner:Ownedrk_recording_reader_handle;
  public final channels:RecordingChannels;
  public final strict:Bool;
  public private(set) var skippedUnknown:Int = 0;
  var previous:Int64 = Int64.ofInt(0);
  var hasPrevious:Bool = false;
  var closed:Bool = false;

  public function new(path:String, ?channels:RecordingChannels, ?strict:Bool = false) {
    this.channels = channels == null ? new RecordingChannels() : channels;
    this.strict = strict;
    var opened = RobotKitRuntime.rk_recording_reader_open(path);
    if (opened.status == RobotKitRuntimeConstants.RK_ERROR_UNSUPPORTED) throw "Recording schema version is not 9";
    if (opened.status
      != RobotKitRuntimeConstants.RK_OK) throw 'Open recording failed with RobotKit status ${opened.status}';
    owner = opened.out_reader;
  }

  public function next():Null<RobotRecordingEntry> {
    if (closed) throw "Recording reader is closed";
    while (true) {
      var message = new rk_recording_message();
      message.set_struct_size(rk_recording_message.byteSize());
      var result = RobotKitRuntime.rk_recording_reader_next(owner.borrow(), message);
      if (result.status == RobotKitRuntimeConstants.RK_ERROR_STALE_STATE) return null;
      if (result.status
        != RobotKitRuntimeConstants.RK_OK) throw 'Read recording failed with RobotKit status ${result.status}';
      if (message.get_schema_version() != RobotRecordingEntry.VERSION) throw "Recording schema version is not 9";
      if (hasPrevious && Int64.compare(message.get_ordinal(),
        previous) <= 0) throw "Recording ordinals are not strictly increasing";
      previous = message.get_ordinal();
      hasPrevious = true;
      var name = topicName(message);
      var channel = channels.get(name);
      if (channel == null) {
        if (strict) throw 'Unknown recording channel $name';
        skippedUnknown++;
        continue;
      }
      var schema = RobotKitRuntime.rk_recording_reader_schema(owner.borrow());
      if (schema.status
        != RobotKitRuntimeConstants.RK_OK) throw 'Read recording schema failed with RobotKit status ${schema.status}';
      var encoded = schema.schema.toString();
      var separator = encoded.find("\n");
      var data = separator == null ? "" : encoded.slice(encoded.indexAfter(separator));
      var compatible = data == channel.schemaData;
      if (separator == null || encoded.slice(encoded.startIndex(), separator) != channel.wireClass || !compatible) {
        if (strict) throw 'Recording schema mismatch for channel $name';
        skippedUnknown++;
        continue;
      }
      var decoded = channel.decode(result.payload);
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
      return new RobotRecordingEntry(message.get_ordinal(),
        decoded.robotId,
        decoded.event,
        sourceSequence,
        sourceTimestampNs,
        sourceClockId,
        message.get_recording_timestamp_ns(),
        RobotRecordingEntry.VERSION);
    }
  }

  static function topicName(message:rk_recording_message):String {
    var length = 0;
    for (index in 0...128) {
      var code = message.get_topic(index);
      if (code == 0) break;
      length++;
    }
    var bytes = std.bytes.Bytes.alloc(length);
    for (index in 0...length) bytes.set(index, message.get_topic(index));
    var topic = bytes.toString();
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

  public static function load(path:String, ?channels:RecordingChannels, ?strict:Bool = false):RobotRecording {
    var reader = new McapRecordingReader(path, channels, strict);
    var recording = new RobotRecording();
    {
      defer reader.close();
      while (true) {
        var entry = reader.next();
        if (entry == null) break;
        recording.ingest(entry);
      }
    }
    return recording;
  }

  /** Terminal writer status survives process restart in a companion status record. */
  public static function status(path:String):Null<McapRecordingStatus> {
    var statusPath = path + ".incomplete.status";
    if (!std.fs.Files.metadata(statusPath).isOk()) return null;
    var fields = new Map<String, String>();
    var status = switch std.fs.Files.readText(statusPath) {
      case Ok(text): text;
      case Err(error): throw new Exception('Could not read recording status $statusPath: ${error.describe()}');
    };
    for (line in status.split("\n")) {
      var separator = line.find("=");
      if (separator != null && line.startIndex().isBefore(separator))
        fields.set(line.slice(line.startIndex(), separator), line.slice(line.indexAfter(separator)));
    }
    return new McapRecordingStatus(parseInt(fields, "state"),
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
    var raw = fields.get(name);
    return raw == null ? 0 : Int.parse(raw.trim()).unwrapOr(0);
  }
}
