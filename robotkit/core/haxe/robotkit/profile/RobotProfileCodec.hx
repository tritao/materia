package robotkit.profile;

import materia.project.CanonicalJson;
import std.Int64;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
/** The single saved profile format. Binding to mechanical IDs is checked by the compiler. */
class RobotProfileCodec {
  public static function encode(profile:RobotProfile):Bytes return Bytes.ofString(Json.print(toJson(profile)));
  public static function decode(bytes:Bytes):RobotProfile return fromJson(Json.parse(bytes.toString()).unwrap());
  public static function toJson(profile:RobotProfile):JsonValue {
    if (profile == null) throw "Robot profile is required";
    var result = JsonValue.Object(JsonObject.of([
      new JsonField("schemaVersion", JsonValue.Integer(Int64.ofInt(RobotProfile.CURRENT_VERSION))),
      new JsonField("mobileBase", profile.mobileBase == null ? JsonValue.Null : mobileJson(profile.mobileBase)),
      new JsonField("forkMechanism", profile.forkMechanism == null ? JsonValue.Null : forkJson(profile.forkMechanism))
    ]));
    fromJson(result);
    return result;
  }
  public static function fromJson(value:Null<JsonValue>):RobotProfile {
    var root = value == null ? null : value.asObject();
    if (root == null) throw "Unsupported RobotProfile schema version";
    var version = root.int("schemaVersion");
    if (version != RobotProfile.CURRENT_VERSION) throw "Unsupported RobotProfile schema version";
    for (entry in root) if (entry.name != "schemaVersion"
      && entry.name != "mobileBase" && entry.name != "forkMechanism") throw "Invalid RobotProfile field";
    var mobile = requiredJson(root, "mobileBase"), fork = requiredJson(root, "forkMechanism");
    return new RobotProfile(mobile == JsonValue.Null ? null : readMobileJson(mobile),
      fork == JsonValue.Null ? null : readForkJson(fork));
  }
  public static function toRecord(profile:RobotProfile):Dynamic return toJson(profile);

  public static function fromRecord(value:Dynamic):RobotProfile {
    if (value == null) return fromJson(null);
    return fromJson((value is JsonValue) ? cast value : CanonicalJson.toJsonValue(value));
  }

  static function mobileJson(value:RobotMobileConfiguration):JsonValue return JsonValue.Object(JsonObject.of([
    new JsonField("drive", driveJson(value.drive)),
    new JsonField("maxLinearSpeed", JsonValue.Number(value.maxLinearSpeed)),
    new JsonField("maxAngularSpeed", JsonValue.Number(value.maxAngularSpeed)),
    new JsonField("maxLinearAcceleration", JsonValue.Number(value.maxLinearAcceleration)),
    new JsonField("maxAngularAcceleration", JsonValue.Number(value.maxAngularAcceleration)),
    new JsonField("footprintLength",
      value.footprintLength == null ? JsonValue.Null : JsonValue.Number(value.footprintLength)),
    new JsonField("footprintWidth",
      value.footprintWidth == null ? JsonValue.Null : JsonValue.Number(value.footprintWidth))
  ]));

  static function driveJson(value:RobotDriveConfiguration):JsonValue return switch value {
    case Differential(left, right, radius, track):
      JsonValue.Object(JsonObject.of([
        new JsonField("kind", JsonValue.Text("differential")),
        new JsonField("leftWheelJoint", JsonValue.Text(left)),
        new JsonField("rightWheelJoint", JsonValue.Text(right)),
        new JsonField("wheelRadius", JsonValue.Number(radius)),
        new JsonField("trackWidth", JsonValue.Number(track))
      ]));
    case Ackermann(steering, drive, wheelBase, radius, angle):
      JsonValue.Object(JsonObject.of([
        new JsonField("kind", JsonValue.Text("ackermann")),
        new JsonField("steeringJoint", JsonValue.Text(steering)),
        new JsonField("driveWheelJoint", JsonValue.Text(drive)),
        new JsonField("wheelBase", JsonValue.Number(wheelBase)),
        new JsonField("wheelRadius", JsonValue.Number(radius)),
        new JsonField("maxSteeringAngle", JsonValue.Number(angle))
      ]));
    case Holonomic(wheels, radius, baseRadius):
      JsonValue.Object(JsonObject.of([
        new JsonField("kind", JsonValue.Text("holonomic")),
        new JsonField("wheelJointIds", JsonValue.List([for (wheel in wheels) JsonValue.Text(wheel)])),
        new JsonField("wheelRadius", JsonValue.Number(radius)),
        new JsonField("baseRadius", JsonValue.Number(baseRadius))
      ]));
    case _:
      throw "Invalid RobotProfile drive";
  };

  static function readMobileJson(value:JsonValue):RobotMobileConfiguration {
    var root = value.asObject();
    if (root == null) throw "Missing RobotProfile field";
    var source = requiredJson(root, "drive").asObject();
    if (source == null) throw "Missing RobotProfile field";
    var drive:RobotDriveConfiguration = switch textJson(source, "kind") {
      case "differential":
        Differential(textJson(source, "leftWheelJoint"),
          textJson(source, "rightWheelJoint"),
          positiveJson(source, "wheelRadius"),
          positiveJson(source, "trackWidth"));
      case "ackermann":
        Ackermann(textJson(source, "steeringJoint"),
          textJson(source, "driveWheelJoint"),
          positiveJson(source, "wheelBase"),
          positiveJson(source, "wheelRadius"),
          positiveJson(source, "maxSteeringAngle"));
      case "holonomic":
        var raw = requiredJson(source, "wheelJointIds").asList();
        if (raw == null) throw "Invalid RobotProfile wheels";
        var wheels:Array<String> = [];
        for (item in raw) {
          var id = item.asText();
          if (id == null || id.trim().length == 0
            || wheels.contains(id)) throw "Invalid RobotProfile wheels";
          wheels.push(id);
        }
        if (wheels.length != 3) throw "Invalid RobotProfile wheels";
        Holonomic(wheels, positiveJson(source, "wheelRadius"), positiveJson(source, "baseRadius"));
      case _:
        throw "Invalid RobotProfile drive";
    };
    var length = optionalPositiveJson(root, "footprintLength"), width = optionalPositiveJson(root, "footprintWidth");
    if ((length == null) != (width == null)) throw "Invalid RobotProfile footprint";
    return new RobotMobileConfiguration(drive,
      positiveJson(root, "maxLinearSpeed"),
      positiveJson(root, "maxAngularSpeed"),
      positiveJson(root, "maxLinearAcceleration"),
      positiveJson(root, "maxAngularAcceleration"),
      length,
      width);
  }

  static function forkJson(value:RobotForkConfiguration):JsonValue return JsonValue.Object(JsonObject.of([
    new JsonField("liftJoint", JsonValue.Text(value.liftJointId)),
    new JsonField("tiltJoint", value.tiltJointId == null ? JsonValue.Null : JsonValue.Text(value.tiltJointId)),
    new JsonField("spreadJoint", value.spreadJointId == null ? JsonValue.Null : JsonValue.Text(value.spreadJointId)),
    new JsonField("maxMassKg", JsonValue.Number(value.maxMassKg)),
    new JsonField("maxLoadMomentKgMeters", JsonValue.Number(value.maxLoadMomentKgMeters)),
    new JsonField("maxLiftHeightMeters", JsonValue.Number(value.maxLiftHeightMeters))
  ]));

  static function readForkJson(value:JsonValue):RobotForkConfiguration {
    var root = value.asObject();
    if (root == null) throw "Missing RobotProfile field";
    return new RobotForkConfiguration(textJson(root, "liftJoint"),
      positiveJson(root, "maxMassKg"),
      positiveJson(root, "maxLoadMomentKgMeters"),
      positiveJson(root, "maxLiftHeightMeters"),
      optionalTextJson(root, "tiltJoint"),
      optionalTextJson(root, "spreadJoint"));
  }

  static function requiredJson(object:JsonObject, name:String):JsonValue {
    var value = object.field(name);
    if (value == null) throw "Missing RobotProfile field";
    return value;
  }

  static function textJson(object:JsonObject, name:String):String {
    var result = requiredJson(object, name).asText();
    if (result == null || result.trim().length == 0) throw "Invalid RobotProfile field";
    return result;
  }

  static function optionalTextJson(object:JsonObject, name:String):Null<String> return requiredJson(object,
    name) == JsonValue.Null ? null : textJson(object, name);

  static function positiveJson(object:JsonObject, name:String):Float {
    var result = requiredJson(object, name).asNumber();
    if (result == null || !Math.isFinite(result) || result <= 0.0) throw "Invalid RobotProfile value";
    return result;
  }

  static function optionalPositiveJson(object:JsonObject, name:String):Null<Float> return requiredJson(object,
    name) == JsonValue.Null ? null : positiveJson(object, name);
}
