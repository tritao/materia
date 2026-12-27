package processkit.session;

import materia.project.CanonicalJson;
import std.Int64;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** A document-owned, time-based position track for one simulated robot joint. */
class RobotMotionTrack {
  public final robotId:String;
  /** Joint index in the robot model; resolved from `jointId` when the track names its joint. */
  public final joint:Int;
  /** Joint name, for tracks authored against a generated model whose joint order is not fixed. */
  public final jointId:Null<String>;
  public final loop:Bool;
  public final keys:Array<{time:Float, position:Float}>;

  public function new(robotId:String, joint:Int, loop:Bool, keys:Array<{time:Float, position:Float}>, ?jointId:String) {
    this.robotId = robotId;
    this.joint = joint;
    this.jointId = jointId;
    this.loop = loop;
    this.keys = keys;
  }

  public function sample(seconds:Float):Float {
    var duration = keys[keys.length - 1].time;
    var time = loop && duration > 0 ? seconds % duration : Math.min(seconds, duration);
    if (time <= keys[0].time) return keys[0].position;
    for (i in 1...keys.length) {
      if (time <= keys[i].time) {
        var left = keys[i - 1], right = keys[i];
        var fraction = (time - left.time) / (right.time - left.time);
        return left.position + fraction * (right.position - left.position);
      }
    }
    return keys[keys.length - 1].position;
  }

  public function record():JsonValue {
    var recordFields:Array<JsonField> = [
      new JsonField("version", JsonValue.Integer(Int64.ofInt(1))),
      new JsonField("robotId", JsonValue.Text(robotId)),
      new JsonField("joint", JsonValue.Integer(Int64.ofInt(joint))),
      new JsonField("loop", JsonValue.Bool(loop)),
      new JsonField("keys", JsonValue.List([
        for (key in keys) JsonValue.Object(JsonObject.of([
          new JsonField("time", JsonValue.Number(key.time)),
          new JsonField("position", JsonValue.Number(key.position))
        ]))
      ]))
    ];
    if (jointId != null) recordFields.push(new JsonField("jointId", JsonValue.Text(jointId)));
    return JsonValue.Object(JsonObject.of(recordFields));
  }

  public static function decode(raw:Null<Any>):Array<RobotMotionTrack> {
    var value = CanonicalJson.toJsonValue(raw);
    if (value == JsonValue.Null) return [];
    var items = value.asList();
    if (items == null) throw "Robot motions must be an array";
    var result:Array<RobotMotionTrack> = [];
    var seen = new Map<String, Bool>();
    for (itemValue in items) {
      var item = objectFields(itemValue, ["version", "robotId", "joint", "jointId", "loop", "keys"]);
      if (item.int("version") != 1) throw "Unsupported robot motion version";
      var robotId = item.string("robotId");
      var jointIdValue = item.field("jointId");
      var jointId:Null<String> = null;
      if (jointIdValue != null && jointIdValue != JsonValue.Null) {
        jointId = jointIdValue.asText();
        if (jointId == null || jointId == "") throw "Invalid robot motion header";
      }
      var jointField = item.field("joint");
      var joint:Null<Int> = jointField == null || jointField == JsonValue.Null
        ? (jointId != null ? 0 : null) : item.int("joint");
      var loop = item.bool("loop");
      var rawKeys = item.array("keys");
      if (robotId == null || robotId == "" || joint == null || joint < 0 || joint >= 64 || loop == null
        || rawKeys == null) {
        throw "Invalid robot motion header";
      }
      var identity = robotId + ":" + (jointId ?? '$joint');
      if (seen.exists(identity)) throw 'Duplicate robot motion "$identity"';
      seen.set(identity, true);
      var keys:Array<{time:Float, position:Float}> = [];
      for (rawKeyValue in rawKeys) {
        var rawKey = objectFields(rawKeyValue, ["time", "position"]);
        var time = rawKey.number("time");
        var position = rawKey.number("position");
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
      result.push(new RobotMotionTrack(robotId, joint, loop, keys, jointId));
    }
    return result;
  }

  static function objectFields(value:JsonValue, allowed:Array<String>):JsonObject {
    var obj = value.asObject();
    if (obj == null) throw "Robot motion needs an object";
    for (entry in obj) {
      if (!allowed.contains(entry.name)) throw 'Unknown robot motion field "${entry.name}"';
    }
    return obj;
  }
}
