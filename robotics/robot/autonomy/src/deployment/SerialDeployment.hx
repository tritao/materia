package materia.robot.deployment;

import materia.robot.core.HexDigits;
import materia.robot.device.DeviceBinding;
import materia.robot.device.DeviceLayout;
import materia.robot.execution.ProcessChannelDeclaration;
import materia.robot.execution.ProcessEventValue;
import materia.robot.model.RobotModel;
import materia.robot.model.RobotModelCodec;
import materia.robot.perception.PerceptionPipelineRegistry;
import materia.vision.CameraCalibration;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/**
 * A canonical semantic robot model plus its physical device configuration: which board it is for
 * (`controller`) and how its channels are wired (`binding`, derived from the model and the layout).
 */
class SerialDeployment {
  public final robot:RobotModel;
  public final profile:materia.robot.profile.RobotProfile;
  /** The channel layout derived from the model and the wiring, with the tightened model to plan on. */
  public final binding:DeviceBinding;
  public final layout:DeviceLayout;
  public final serialPath:String;
  public final baud:Int;
  /** Unique id of the board this deployment is for: 32 lowercase hex digits. */
  public final controller:String;
  public final targetError:Float;
  public final ownerPeriodNs:Int64;
  public final processingAllowanceNs:Int64;
  public final protocol:String;
  public final stepTickHz:Int;
  public final linkLossTimeoutNs:Int64;
  public final clockSyncBoundNs:Int64;
  public final channels:Array<ProcessChannelDeclaration>;
  public final cameras:Map<String, CameraCalibration>;
  public final perception:Array<PerceptionPipelineConfig>;

  public function openRobot(id:materia.robot.core.RobotId):materia.robot.serial.SerialRobot return materia.robot
    .serial.SerialRobot(id,
    robot,
    profile,
    {
      devicePath: serialPath,
      controllerHex: controller,
      layout: layout,
      maxTargetError: targetError
    },
    {
      baud: baud,
      ownerPeriodNs: ownerPeriodNs,
      processingAllowanceNs: processingAllowanceNs,
      channels: channels,
      stepTickHz: stepTickHz,
      linkLossTimeoutNs: linkLossTimeoutNs,
      clockSyncBoundNs: clockSyncBoundNs
    });

  public function new(path:String) {
    final directory = ({final _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    });
    final config = (switch Json.parse(readText(path)) {
      case Ok(value): value.asObject();
      case Err(error): throw Exception('robotd: deployment $path is not valid JSON: $error');
    });
    if (config == null || config.int("schemaVersion") != 6) throw "Unsupported robot deployment schema version";
    final modelPath = std.fs.Path.of(directory).join(requiredString(config, "model")).toString();
    robot = RobotModelCodec.decode(readFile(modelPath));
    profile = materia.robot.profile.RobotProfileCodec.fromJson(config.field("profile"));
    cameras = Map();
    final cameraField = config.field("cameras");
    if (cameraField != null && cameraField != JsonValue.Null) {
      final cameraRows = cameraField.asList();
      if (cameraRows == null) throw "robotd: deployment cameras must be an array";
      for (rawEntry in cameraRows) {
        final entry = rawEntry.asObject();
        if (entry == null) throw "robotd: deployment camera cannot be null";
        exactKeys(entry, ["sensorId", "calibration", "sha256"], "camera");
        final sensorId = requiredString(entry, "sensorId");
        if (cameras.exists(sensorId)) throw 'robotd: duplicate camera $sensorId';
        var sensor:Null<materia.robot.model.Sensor> = null;
        for (candidate in robot.sensors) {
          if (candidate.id == sensorId) sensor = candidate;
        }
        if (sensor == null || sensor.kind != "camera") throw 'robotd: camera $sensorId must name a camera sensor';
        final hash = requiredString(entry, "sha256");
        if (!HexDigits.isLower(hash, 64))
          throw 'robotd: camera $sensorId requires lowercase SHA-256';
        final calibrationName = requiredString(entry, "calibration");
        final normalizedName = calibrationName.replace("\\", "/");
        if (normalizedName.startsWith("/") || hasDriveLetter(normalizedName)
          || normalizedName.split("/").contains("..")) {
          throw 'robotd: camera $sensorId calibration must stay within the deployment directory';
        }
        final calibrationPath = std.fs.Path.of(directory).join(calibrationName).toString();
        final deploymentDirectory = canonical(directory);
        final resolvedCalibration = canonical(calibrationPath);
        final directoryPrefix = deploymentDirectory.endsWith("/") ? deploymentDirectory : deploymentDirectory + "/";
        if (!resolvedCalibration.startsWith(directoryPrefix))
          throw 'robotd: camera $sensorId calibration resolves outside the deployment directory';
        final bytes:std.bytes.Bytes = switch std.fs.Files.read(calibrationPath) {
          case Ok(value): value;
          case Err(_): throw 'robotd: camera $sensorId calibration file cannot be read';
        };
        if (sha256Hex(bytes) != hash) throw 'robotd: camera $sensorId calibration SHA-256 mismatch';
        var parsedCalibration:CameraCalibration;
        try parsedCalibration = CameraCalibration.fromJson(bytes.toString()) catch (_:Exception)
          throw 'robotd: camera $sensorId calibration JSON is invalid';
        cameras.set(sensorId, parsedCalibration);
      }
    }
    perception = [];
    final configuredField = config.field("perception");
    if (configuredField != null && configuredField != JsonValue.Null) {
      final rows = configuredField.asList();
      if (rows == null) throw "robotd: perception must be an array";
      for (rawEntry in rows) {
        final entry = rawEntry.asObject();
        if (entry == null) throw "robotd: perception entry cannot be null";
        exactKeys(entry,
          ["id", "input", "pipeline", "model", "modelSha256", "host", "consumers", "options"],
          "perception");
        final id = requiredString(entry, "id");
        for (existing in perception) {
          if (existing.id == id) throw 'robotd: duplicate perception id $id';
        }
        final input = requiredString(entry, "input");
        var sensor:Null<materia.robot.model.Sensor> = null;
        for (candidate in robot.sensors) {
          if (candidate.id == input) sensor = candidate;
        }
        if (sensor == null || sensor.kind != "camera"
          || sensor.frame == null) {
          throw 'robotd: perception input $input must name a camera with an existing frame';
        }
        final pipeline = requiredString(entry, "pipeline");
        if (!PerceptionPipelineRegistry.supports(pipeline)) throw 'robotd: unknown perception pipeline $pipeline';
        final modelFile = std.fs.Path.of(directory).join(requiredString(entry, "model")).toString();
        final digest = requiredString(entry, "modelSha256").toLowerCase();
        if (!HexDigits.isLower(digest, 64)
          || sha256Hex(readFile(modelFile))
          != digest) {
          throw 'robotd: perception model SHA-256 mismatch for $id';
        }
        final host = requiredString(entry, "host");
        if (host != "robotd" && host != "worldd") throw 'robotd: unsupported perception host $host';
        final consumerRows = entry.array("consumers");
        if (consumerRows == null) throw 'robotd: perception consumers for $id must be an array';
        if (consumerRows.length == 0) throw 'robotd: perception $id needs consumers';
        final consumers:Array<String> = [];
        for (rawConsumer in consumerRows) {
          final consumer = rawConsumer.asText();
          if (consumer == null || (consumer != "local" && consumer != "worldd"))
            throw 'robotd: unsupported perception consumer $consumer';
          if (consumers.contains(consumer)) throw 'robotd: duplicate perception consumer $consumer';
          consumers.push(consumer);
        }
        if (host == "worldd" && consumers.contains("local"))
          throw 'robotd: worldd perception cannot serve a local consumer without a network round trip';
        final optionsField = entry.field("options");
        final options = optionsField == null || optionsField == JsonValue.Null ? JsonObject.of([])
          : optionsField.asObject();
        if (options == null) throw 'robotd: perception options for $id must be an object';
        exactKeys(options,
          ["scoreThreshold", "maxRateHz", "iouThreshold", "threads", "dynamicWidth", "dynamicHeight"],
          "perception options");
        final score = optionalNumber(options, "scoreThreshold", 0.4);
        final rate = optionalNumber(options, "maxRateHz", 0.0);
        final iou = optionalNumber(options, "iouThreshold", 0.5);
        final threads = optionalNumber(options, "threads", 1);
        final dynamicWidth = optionalNumber(options, "dynamicWidth", 0);
        final dynamicHeight = optionalNumber(options, "dynamicHeight", 0);
        if (score < 0
          || score > 1 || iou < 0 || iou > 1 || rate < 0) {
          throw 'robotd: perception options for $id are out of range';
        }
        if (threads < 1 || threads > 64 || threads != Math.floor(threads) || dynamicWidth < 0 || dynamicWidth > 8192
          || dynamicWidth != Math.floor(dynamicWidth) || dynamicHeight < 0 || dynamicHeight > 8192 || dynamicHeight
          != Math.floor(dynamicHeight)) {
          throw 'robotd: inference dimensions or threads for $id are invalid';
        }
        perception.push(PerceptionPipelineConfig(id, input, pipeline, {path: modelFile, sha256: digest}, {
          host: host,
          consumers: consumers
        }, {
          scoreThreshold: score,
          maxRateHz: rate,
          iouThreshold: iou,
          threads: threads.toInt(),
          dynamicWidth: dynamicWidth.toInt(),
          dynamicHeight: dynamicHeight.toInt()
        }));
      }
    }
    channels = [];
    final declaredField = config.field("channels");
    if (declaredField != null && declaredField != JsonValue.Null) {
      final channelRows = declaredField.asList();
      if (channelRows == null) throw "robotd: deployment channels must be an array";
      for (rawEntry in channelRows) {
        final entry = rawEntry.asObject();
        if (entry == null) throw "robotd: deployment channel cannot be null";
        final id = requiredString(entry, "id");
        for (existing in channels) {
          if (existing.id == id) throw 'robotd: duplicate channel $id';
        }
        final safe = entry.object("safeValue");
        if (safe == null) throw 'robotd: channel $id needs a safe value';
        final kind = requiredString(safe, "kind");
        final value:ProcessEventValue = switch kind {
          case "digital":
            final digital = safe.bool("digital");
            if (digital == null) throw 'robotd: channel $id safe digital must be a bool';
            ProcessEventValue.Digital(digital);
          case "analog":
            final analog = safe.number("analog");
            if (analog == null) throw 'robotd: channel $id safe analog must be a number';
            ProcessEventValue.Analog(analog);
          case "process":
            final argument = safe.number("argument");
            if (argument == null) throw 'robotd: channel $id safe process argument must be a number';
            ProcessEventValue.Process(requiredString(safe, "command"), argument);
          default:
            throw 'robotd: unsupported channel kind $kind';
        };
        final keepField = entry.field("keepOnStop");
        var keep = false;
        if (keepField != null && keepField != JsonValue.Null) {
          final parsedKeep = keepField.asBool();
          if (parsedKeep == null) throw 'robotd: channel $id keepOnStop must be a bool';
          keep = parsedKeep;
        }
        channels.push(ProcessChannelDeclaration(id, value, keep));
      }
    }
    final device = config.object("device");
    if (device == null) throw "robotd: deployment requires device";
    final protocolField = device.field("protocol");
    if (protocolField != null
      && protocolField != JsonValue.Null) {
      throw "robotd: deployment must omit protocol (RKD6 is implied)";
    }
    final fingerprintField = device.field("fingerprint");
    if (fingerprintField != null && fingerprintField != JsonValue.Null)
      throw "robotd: device.fingerprint is gone; name the board with device.controller (see `robotd identify`)";
    protocol = "rkd6";
    final stepRate = device.int("step_tick_hz");
    if (stepRate == null || stepRate <= 0) throw "robotd: deployment step_tick_hz must be a positive integer";
    stepTickHz = stepRate;
    linkLossTimeoutNs = requiredNanoseconds(device, "link_loss_timeout_ns");
    clockSyncBoundNs = requiredNanoseconds(device, "clock_sync_bound_ns");
    serialPath = requiredString(device, "path");
    final baudValue = device.int("baud");
    if (baudValue == null) throw "robotd: deployment baud must be an integer";
    baud = baudValue;
    if ((switch baud {
      case 115200 | 230400 | 460800 | 921600: false;
      default: true;
    })) {
      throw "robotd: deployment baud is unsupported";
    }
    final declaredController = requiredString(device, "controller");
    if (!HexDigits.matches(declaredController, 32)
      || declaredController.toLowerCase()
      == "00000000000000000000000000000000") {
      throw "robotd: deployment requires a nonzero 32-digit controller id";
    }
    controller = declaredController.toLowerCase();
    final errorValue = device.number("target_error");
    if (errorValue == null) throw "robotd: deployment target_error must be a number";
    targetError = errorValue;
    if (!Math.isFinite(targetError)
      || targetError < 0) {
      throw "robotd: deployment target_error must be finite and nonnegative";
    }
    ownerPeriodNs = requiredNanoseconds(device, "owner_period_ns");
    processingAllowanceNs = requiredNanoseconds(device, "processing_allowance_ns");

    final layoutPath = std.fs.Path.of(directory).join(requiredString(device, "layout")).toString();
    layout = DeviceLayout.decode(readFile(layoutPath));
    binding = DeviceBinding.bind(robot, layout, stepTickHz);
  }

  static function requiredString(value:JsonObject, field:String):String {
    final result = value.string(field);
    if (result == null || result.trim() == "") throw 'robotd: deployment requires $field';
    return result;
  }

  static function readText(path:String):String return switch std.fs.Files.readText(path) {
    case Ok(text): text;
    case Err(error): throw Exception('robotd: could not read $path: ${error.describe()}');
  };

  static function readFile(path:String):std.bytes.Bytes return switch std.fs.Files.read(path) {
    case Ok(content): content;
    case Err(error): throw Exception('robotd: could not read $path: ${error.describe()}');
  };

  static function canonical(path:String):String return switch std.fs.Files.canonical(path) {
    case Ok(resolved): resolved.toString();
    case Err(error): throw Exception('robotd: could not resolve $path: ${error.describe()}');
  };

  /** Whether `path` starts with a Windows drive, such as `C:`. */
  static function hasDriveLetter(path:String):Bool {
    final bytes = path.utf8Bytes();
    if (bytes.length < 2 || bytes.get(1) != ":".code) return false;
    final letter = bytes.get(0);
    return (letter >= "a".code && letter <= "z".code) || (letter >= "A".code && letter <= "Z".code);
  }

  static function sha256Hex(bytes:std.bytes.Bytes):String {
    final digest = Sha256.digest(bytes);
    final result = StringBuilder();
    for (i in 0...digest.length) result.append(std.text.Format.hex(digest.get(i), 2));
    return result.toString();
  }

  static function requiredNanoseconds(value:JsonObject, field:String):Int64 {
    final source = value.int(field);
    if (source == null || source <= 0) throw 'robotd: deployment $field must be a positive integer nanosecond count';
    return std.Int64.ofInt(source);
  }

  static function exactKeys(value:JsonObject, allowed:Array<String>, section:String):Void {
    for (entry in value) {
      if (!allowed.contains(entry.name)) throw 'robotd: unknown $section key ${entry.name}';
    }
  }

  static function optionalNumber(value:JsonObject, field:String, fallback:Float):Float {
    final raw = value.field(field);
    if (raw == null || raw == JsonValue.Null) return fallback;
    final source = raw.asNumber();
    if (source == null || !Math.isFinite(source)) throw 'robotd: perception $field must be a finite number';
    return source;
  }
}
