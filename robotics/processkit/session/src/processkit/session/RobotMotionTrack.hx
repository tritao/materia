package processkit.session;

import materia.project.CanonicalJson;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** A document-owned, time-based position track for one simulated robot joint. */
class RobotMotionTrack {
  /** Joint index in the robot model; resolved from `jointId` when the track names its joint. */
  public final joint:Int;
  /** Joint name, for tracks authored against a generated model whose joint order is not fixed. */
  public final jointId:Null<String>;
  public final keys:Array<{time:Float, position:Float}>;

  public function new(public final robotId:String, joint:Int, public final loop:Bool, keys:Array<{
    time:Float,
    position:Float
  }>, ?jointId:String) {
    this.joint = joint;
    this.jointId = jointId;
    this.keys = keys;
  }

  public function sample(seconds:Float):Float {
    final duration = keys[keys.length - 1].time;
    final time = loop && duration > 0 ? seconds % duration : Math.min(seconds, duration);
    if (time <= keys[0].time) return keys[0].position;
    for (i in 1...keys.length) {
      if (time <= keys[i].time) {
        final left = keys[i - 1];
        final right = keys[i];
        final fraction = (time - left.time) / (right.time - left.time);
        return left.position + fraction * (right.position - left.position);
      }
    }
    return keys[keys.length - 1].position;
  }

  public function record():JsonValue {
    final recordFields:Array<JsonField> = [
      JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
      JsonField("robotId", JsonValue.Text(robotId)),
      JsonField("joint", JsonValue.Integer(Int64.ofInt(joint))),
      JsonField("loop", JsonValue.Bool(loop)),
      JsonField("keys", JsonValue.List([
        for (key in keys) JsonValue.Object(JsonObject.of([
          JsonField("time", JsonValue.Number(key.time)),
          JsonField("position", JsonValue.Number(key.position))
        ]))
      ]))
    ];
    if (jointId != null) recordFields.push(JsonField("jointId", JsonValue.Text(jointId)));
    return JsonValue.Object(JsonObject.of(recordFields));
  }

  public static function decode(raw:Null<Any>):Array<RobotMotionTrack> {
    final value = CanonicalJson.toJsonValue(raw);
    if (value == JsonValue.Null) return [];
    final items = value.asList();
    if (items == null) throw "Robot motions must be an array";
    final result:Array<RobotMotionTrack> = [];
    final seen = Map<String, Bool>();
    for (itemValue in items) {
      final item = objectFields(itemValue, ["version", "robotId", "joint", "jointId", "loop", "keys"]);
      if (item.int("version") != 1) throw "Unsupported robot motion version";
      final robotId = item.string("robotId");
      final jointIdValue = item.field("jointId");
      var jointId:Null<String> = null;
      if (jointIdValue != null && jointIdValue != JsonValue.Null) {
        jointId = jointIdValue.asText();
        if (jointId == null || jointId == "") throw "Invalid robot motion header";
      }
      final jointField = item.field("joint");
      final joint:Null<Int> = if (jointField == null
        || jointField == JsonValue.Null)(if (jointId != null) 0 else null) else item.int("joint");
      final loop = item.bool("loop");
      final rawKeys = item.array("keys");
      if (robotId == null || robotId == "" || joint == null || joint < 0 || joint >= 64 || loop == null
        || rawKeys == null) {
        throw "Invalid robot motion header";
      }
      final identity = robotId + ":" + (jointId ?? '$joint');
      if (seen.exists(identity)) throw 'Duplicate robot motion "$identity"';
      seen.set(identity, true);
      final keys:Array<{time:Float, position:Float}> = [];
      for (rawKeyValue in rawKeys) {
        final rawKey = objectFields(rawKeyValue, ["time", "position"]);
        final time = rawKey.number("time");
        final position = rawKey.number("position");
        if (time == null || position == null)
          throw "Robot motion keys need numeric time and position";
        if (!Math.isFinite(time) || !Math.isFinite(position)
          || time < 0 || (keys.length == 0 && time != 0) || (keys.length > 0 && time <= keys[keys.length
          - 1].time)) {
          throw "Robot motion keys need finite positions and increasing times starting at zero";
        }
        keys.push({time: time, position: position});
      }
      if (keys.length < 2 || keys.length > 10000
        || keys[keys.length - 1].time <= 0) {
        throw "Robot motion needs 2..10000 keys and positive duration";
      }
      if (loop && Math.abs(keys[0].position - keys[keys.length - 1].position)
        > 1e-9) {
        throw "Looping robot motion must end at its starting position";
      }
      result.push(RobotMotionTrack(robotId, joint, loop, keys, jointId));
    }
    return result;
  }

  static function objectFields(value:JsonValue, allowed:Array<String>):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw "Robot motion needs an object";
    for (entry in obj) {
      if (!allowed.contains(entry.name)) throw 'Unknown robot motion field "${entry.name}"';
    }
    return obj;
  }
}
