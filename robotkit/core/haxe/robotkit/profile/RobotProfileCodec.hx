package robotkit.profile;

import materia.project.CanonicalJson;
import robotkit.profile.RobotProfileWire;
import std.Int64;
import std.bytes.Bytes;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.wire.JsonWire;
import std.wire.MessagePack;
import std.wire.WireError;

/** Typed decode failures returned by `RobotProfileCodec.tryDecode` and `tryDecodeBinary`. */
enum RobotProfileCodecError {
  CorruptWire(error:WireError);
  UnsupportedVersion(found:Int, expected:Int);
  ValidationFailed(message:String);
}

/** Canonical, versioned `@:wire` codec (`JsonWire` + `MessagePack`) for a saved `RobotProfile`.
    `toJson` / `fromJson` / `toRecord` / `fromRecord` retain the raw JSON fixture format while
    sharing the same `RobotProfileWire` validation path. */
class RobotProfileCodec {
  public static function formatError(error:RobotProfileCodecError):String return switch error {
    case CorruptWire(wireError): 'Malformed RobotProfile artifact: $wireError';
    case UnsupportedVersion(_, _): "Unsupported RobotProfile schema version";
    case ValidationFailed(message): message;
  };

  public static function encode(profile:RobotProfile):Bytes
    return Bytes.ofString(JsonWire.encode(toWire(profile)));

  public static function encodeBinary(profile:RobotProfile):Bytes
    return MessagePack.encode(toWire(profile));

  public static function tryDecode(bytes:Bytes):Result<RobotProfile, RobotProfileCodecError> {
    if (bytes == null) return Err(ValidationFailed("Robot profile is required"));
    var wire:RobotProfileWire = switch JsonWire.decode<RobotProfileWire>(bytes.toString()) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryFromWire(wire);
  }

  public static function tryDecodeBinary(bytes:Bytes):Result<RobotProfile, RobotProfileCodecError> {
    if (bytes == null) return Err(ValidationFailed("Robot profile is required"));
    var wire:RobotProfileWire = switch MessagePack.decode<RobotProfileWire>(bytes) {
      case Ok(value): value;
      case Err(error): return Err(CorruptWire(error));
    };
    return tryFromWire(wire);
  }

  public static function decode(bytes:Bytes):RobotProfile return switch tryDecode(bytes) {
    case Ok(profile): profile;
    case Err(error): throw formatError(error);
  };

  public static function decodeBinary(bytes:Bytes):RobotProfile return switch tryDecodeBinary(bytes) {
    case Ok(profile): profile;
    case Err(error): throw formatError(error);
  };

  public static function toWire(profile:RobotProfile):RobotProfileWire {
    if (profile == null) throw "Robot profile is required";
    var wire:RobotProfileWire = {
      schemaVersion: RobotProfile.CURRENT_VERSION,
      mobileBase: profile.mobileBase == null ? null : mobileToWire(profile.mobileBase),
      forkMechanism: profile.forkMechanism == null ? null : forkToWire(profile.forkMechanism)
    };
    switch tryFromWire(wire) {
      case Ok(_): return wire;
      case Err(error): throw formatError(error);
    }
  }

  public static function tryFromWire(wire:RobotProfileWire):Result<RobotProfile, RobotProfileCodecError> {
    if (wire.schemaVersion != RobotProfile.CURRENT_VERSION)
      return Err(UnsupportedVersion(wire.schemaVersion, RobotProfile.CURRENT_VERSION));
    try {
      var mobile = wire.mobileBase == null ? null : readMobileWire(wire.mobileBase);
      var fork = wire.forkMechanism == null ? null : readForkWire(wire.forkMechanism);
      return Ok(new RobotProfile(mobile, fork));
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  public static function toJson(profile:RobotProfile):JsonValue {
    var wire = toWire(profile);
    return JsonValue.Object(JsonObject.of([
      new JsonField("schemaVersion", JsonValue.Integer(Int64.ofInt(wire.schemaVersion))),
      new JsonField("mobileBase", wire.mobileBase == null ? JsonValue.Null : mobileJson(wire.mobileBase)),
      new JsonField("forkMechanism", wire.forkMechanism == null ? JsonValue.Null : forkJson(wire.forkMechanism))
    ]));
  }

  public static function fromJson(value:Null<JsonValue>):RobotProfile return switch tryFromJson(value) {
    case Ok(profile): profile;
    case Err(error): throw formatError(error);
  };

  public static function tryFromJson(value:Null<JsonValue>):Result<RobotProfile, RobotProfileCodecError> {
    var root = value == null ? null : value.asObject();
    if (root == null) return Err(UnsupportedVersion(-1, RobotProfile.CURRENT_VERSION));
    var versionField = root.field("schemaVersion");
    if (versionField == null) return Err(UnsupportedVersion(-1, RobotProfile.CURRENT_VERSION));
    var version = root.int("schemaVersion");
    if (version == null) return Err(UnsupportedVersion(-1, RobotProfile.CURRENT_VERSION));
    if (version != RobotProfile.CURRENT_VERSION)
      return Err(UnsupportedVersion(version, RobotProfile.CURRENT_VERSION));
    for (entry in root) if (entry.name != "schemaVersion"
      && entry.name != "mobileBase" && entry.name != "forkMechanism")
      return Err(ValidationFailed("Invalid RobotProfile field"));
    try {
      var mobileJsonValue = requiredJson(root, "mobileBase");
      var forkJsonValue = requiredJson(root, "forkMechanism");
      var wire:RobotProfileWire = {
        schemaVersion: version,
        mobileBase: mobileJsonValue == JsonValue.Null ? null : readMobileJson(mobileJsonValue),
        forkMechanism: forkJsonValue == JsonValue.Null ? null : readForkJson(forkJsonValue)
      };
      return tryFromWire(wire);
    } catch (error:Exception) {
      return Err(ValidationFailed(error.message));
    }
  }

  public static function toRecord(profile:RobotProfile):JsonValue return toJson(profile);

  public static function fromRecord(value:Dynamic):RobotProfile {
    if (value == null) return fromJson(null);
    return fromJson((value is JsonValue) ? cast(value, JsonValue) : CanonicalJson.toJsonValue(value));
  }

  static function mobileToWire(value:RobotMobileConfiguration):RobotMobileWire {
    return {
      drive: driveToWire(value.drive),
      maxLinearSpeed: value.maxLinearSpeed,
      maxAngularSpeed: value.maxAngularSpeed,
      maxLinearAcceleration: value.maxLinearAcceleration,
      maxAngularAcceleration: value.maxAngularAcceleration,
      footprintLength: value.footprintLength,
      footprintWidth: value.footprintWidth
    };
  }

  static function driveToWire(value:RobotDriveConfiguration):RobotDriveWire return switch value {
    case Differential(left, right, radius, track):
      RobotDriveWire.Differential(left, right, radius, track);
    case Ackermann(steering, drive, wheelBase, radius, angle):
      RobotDriveWire.Ackermann(steering, drive, wheelBase, radius, angle);
    case Holonomic(wheels, radius, baseRadius):
      RobotDriveWire.Holonomic(wheels.copy(), radius, baseRadius);
    case _:
      throw "Invalid RobotProfile drive";
  };

  static function forkToWire(value:RobotForkConfiguration):RobotForkWire {
    return {
      liftJoint: value.liftJointId,
      tiltJoint: value.tiltJointId,
      spreadJoint: value.spreadJointId,
      maxMassKg: value.maxMassKg,
      maxLoadMomentKgMeters: value.maxLoadMomentKgMeters,
      maxLiftHeightMeters: value.maxLiftHeightMeters
    };
  }

  static function readMobileWire(value:RobotMobileWire):RobotMobileConfiguration {
    var drive:RobotDriveConfiguration = switch value.drive {
      case Differential(left, right, radius, track):
        Differential(requireText(left), requireText(right), requirePositive(radius), requirePositive(track));
      case Ackermann(steering, driveWheel, wheelBase, radius, angle):
        Ackermann(requireText(steering),
          requireText(driveWheel),
          requirePositive(wheelBase),
          requirePositive(radius),
          requirePositive(angle));
      case Holonomic(rawWheels, radius, baseRadius):
        if (rawWheels == null) throw "Invalid RobotProfile wheels";
        var wheels:Array<String> = [];
        for (item in rawWheels) {
          if (item == null || item.trim().length == 0 || wheels.contains(item))
            throw "Invalid RobotProfile wheels";
          wheels.push(item);
        }
        if (wheels.length != 3) throw "Invalid RobotProfile wheels";
        Holonomic(wheels, requirePositive(radius), requirePositive(baseRadius));
    };
    var length = optionalPositiveValue(value.footprintLength);
    var width = optionalPositiveValue(value.footprintWidth);
    if ((length == null) != (width == null)) throw "Invalid RobotProfile footprint";
    return new RobotMobileConfiguration(drive,
      requirePositive(value.maxLinearSpeed),
      requirePositive(value.maxAngularSpeed),
      requirePositive(value.maxLinearAcceleration),
      requirePositive(value.maxAngularAcceleration),
      length,
      width);
  }

  static function readForkWire(value:RobotForkWire):RobotForkConfiguration
    return new RobotForkConfiguration(requireText(value.liftJoint),
      requirePositive(value.maxMassKg),
      requirePositive(value.maxLoadMomentKgMeters),
      requirePositive(value.maxLiftHeightMeters),
      value.tiltJoint == null ? null : requireText(value.tiltJoint),
      value.spreadJoint == null ? null : requireText(value.spreadJoint));

  static function mobileJson(value:RobotMobileWire):JsonValue return JsonValue.Object(JsonObject.of([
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

  static function driveJson(value:RobotDriveWire):JsonValue return switch value {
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
  };

  static function readMobileJson(value:JsonValue):RobotMobileWire {
    var root = value.asObject();
    if (root == null) throw "Missing RobotProfile field";
    var source = requiredJson(root, "drive").asObject();
    if (source == null) throw "Missing RobotProfile field";
    var drive:RobotDriveWire = switch textJson(source, "kind") {
      case "differential":
        RobotDriveWire.Differential(textJson(source, "leftWheelJoint"),
          textJson(source, "rightWheelJoint"),
          positiveJson(source, "wheelRadius"),
          positiveJson(source, "trackWidth"));
      case "ackermann":
        RobotDriveWire.Ackermann(textJson(source, "steeringJoint"),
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
          if (id == null) throw "Invalid RobotProfile wheels";
          wheels.push(id);
        }
        RobotDriveWire.Holonomic(wheels, positiveJson(source, "wheelRadius"), positiveJson(source, "baseRadius"));
      case _:
        throw "Invalid RobotProfile drive";
    };
    var maxLinearSpeed = positiveJson(root, "maxLinearSpeed");
    var maxAngularSpeed = positiveJson(root, "maxAngularSpeed");
    var maxLinearAcceleration = positiveJson(root, "maxLinearAcceleration");
    var maxAngularAcceleration = positiveJson(root, "maxAngularAcceleration");
    var length = optionalPositiveJson(root, "footprintLength");
    var width = optionalPositiveJson(root, "footprintWidth");
    return {
      drive: drive,
      maxLinearSpeed: maxLinearSpeed,
      maxAngularSpeed: maxAngularSpeed,
      maxLinearAcceleration: maxLinearAcceleration,
      maxAngularAcceleration: maxAngularAcceleration,
      footprintLength: length,
      footprintWidth: width
    };
  }

  static function forkJson(value:RobotForkWire):JsonValue return JsonValue.Object(JsonObject.of([
    new JsonField("liftJoint", JsonValue.Text(value.liftJoint)),
    new JsonField("tiltJoint", value.tiltJoint == null ? JsonValue.Null : JsonValue.Text(value.tiltJoint)),
    new JsonField("spreadJoint", value.spreadJoint == null ? JsonValue.Null : JsonValue.Text(value.spreadJoint)),
    new JsonField("maxMassKg", JsonValue.Number(value.maxMassKg)),
    new JsonField("maxLoadMomentKgMeters", JsonValue.Number(value.maxLoadMomentKgMeters)),
    new JsonField("maxLiftHeightMeters", JsonValue.Number(value.maxLiftHeightMeters))
  ]));

  static function readForkJson(value:JsonValue):RobotForkWire {
    var root = value.asObject();
    if (root == null) throw "Missing RobotProfile field";
    var liftJoint = textJson(root, "liftJoint");
    var maxMassKg = positiveJson(root, "maxMassKg");
    var maxLoadMomentKgMeters = positiveJson(root, "maxLoadMomentKgMeters");
    var maxLiftHeightMeters = positiveJson(root, "maxLiftHeightMeters");
    var tilt = optionalTextJson(root, "tiltJoint");
    var spread = optionalTextJson(root, "spreadJoint");
    return {
      liftJoint: liftJoint,
      tiltJoint: tilt,
      spreadJoint: spread,
      maxMassKg: maxMassKg,
      maxLoadMomentKgMeters: maxLoadMomentKgMeters,
      maxLiftHeightMeters: maxLiftHeightMeters
    };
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

  static function requireText(value:Null<String>):String {
    if (value == null || value.trim().length == 0) throw "Invalid RobotProfile field";
    return value;
  }

  static function requirePositive(value:Float):Float {
    if (!Math.isFinite(value) || value <= 0.0) throw "Invalid RobotProfile value";
    return value;
  }

  static function optionalPositiveValue(value:Null<Float>):Null<Float>
    return value == null ? null : requirePositive(value);
}
