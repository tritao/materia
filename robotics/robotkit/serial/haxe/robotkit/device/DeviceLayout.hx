package robotkit.device;

import robotkit.model.RobotModel;
import robotkit.model.Transmission;
import std.Int64;
import std.bytes.Bytes;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Physical-channel mapping and driver wiring, kept separate from the semantic RobotModel. Each
 * wired channel names a model actuator and its direction; DeviceBinding joins them.
 */
class DeviceLayout {
  public final channels:Array<DeviceChannel>;
  public final inputs:Array<DeviceInput>;

  public function new(channels:Array<DeviceChannel>, ?inputs:Array<DeviceInput>) {
    this.channels = channels;
    this.inputs = inputs ?? [];
  }

  public static inline final VERSION:Int = 1;

  /** One channel per actuator; dual drives inherit their leader's stated racking tolerance. */
  public static function forActuators(model:RobotModel, directionSetupTicks:Int = 0):DeviceLayout {
    if (model == null) throw "Device layout requires a model";
    var mappings = [for (actuator in model.actuators) DeviceTransmission.of(model, actuator)];
    var channels:Array<DeviceChannel> = [];
    for (index in 0...model.actuators.length) {
      var mapping = mappings[index];
      var peers = 0;
      if (mapping.singleLeader) {
        for (candidate in mappings) {
          if (candidate.singleLeader
            && candidate.jointIndex == mapping.jointIndex) {
            peers++;
          }
        }
      }
      var bound = 0.0;
      if (peers > 1) {
        var leader = model.joints[mapping.jointIndex];
        var limits = leader.mechanicalLimits ?? leader.limits;
        bound = limits.rackingTolerance;
        if (!Math.isFinite(bound) || bound < 0) throw "Device racking tolerance must be finite and non-negative";
      }
      channels.push(new DeviceChannel(index, model.actuators[index].id, 1, directionSetupTicks, bound));
    }
    return new DeviceLayout(channels);
  }

  /**
   * `forActuators`, plus one input per model switch, wired beside the motor on the switch's side of its axis: the one
   * turning its drive joint, or with no drive joint the one moving its axis. A switch no single motor answers for, such
   * as a CoreXY axis's, cannot be wired this way and is refused.
   */
  public static function withSwitchInputs(model:RobotModel, directionSetupTicks:Int = 0):DeviceLayout {
    var inputs:Array<DeviceInput> = [];
    for (contact in model.switches) {
      var matches:Array<String> = [];
      for (actuator in model.actuators) {
        var shaft = switch actuator.transmission {
          case SimpleTransmission(joint, _, _): joint;
        };
        var moves = contact.driveJoint != null ? shaft
          == contact.driveJoint : model.joints[DeviceTransmission.of(model, actuator).jointIndex].id == contact.joint;
        if (moves) matches.push(actuator.id);
      }
      if (matches.length != 1)
        throw 'Switch ${contact.id} needs exactly one motor on its side of the axis, found ${matches.length}';
      inputs.push(new DeviceInput(inputs.length, contact.id, matches[0], false));
    }
    return new DeviceLayout(forActuators(model, directionSetupTicks).channels, inputs);
  }

  public static function encode(layout:DeviceLayout):Bytes {
    var bytes = Bytes.ofString(Json.print(JsonValue.Object(JsonObject.of([
      new JsonField("schemaVersion", JsonValue.Integer(Int64.ofInt(VERSION))),
      new JsonField("channels", JsonValue.List([for (channel in layout.channels) JsonValue.Object(JsonObject.of([
        new JsonField("index", JsonValue.Integer(Int64.ofInt(channel.index))),
        new JsonField("actuator", JsonValue.Text(channel.actuator)),
        new JsonField("direction", JsonValue.Integer(Int64.ofInt(channel.direction))),
        new JsonField("direction_setup_ticks", JsonValue.Integer(Int64.ofInt(channel.directionSetupTicks))),
        new JsonField("skew_bound", JsonValue.Number(channel.skewBound))
      ]))])),
      new JsonField("inputs", JsonValue.List([for (input in layout.inputs) JsonValue.Object(JsonObject.of([
        new JsonField("index", JsonValue.Integer(Int64.ofInt(input.index))),
        new JsonField("switch_id", JsonValue.Text(input.switchId)),
        new JsonField("actuator", JsonValue.Text(input.actuator)),
        new JsonField("active_high", JsonValue.Bool(input.activeHigh)),
        new JsonField("pin", JsonValue.Text(input.pin))
      ]))]))
    ]))));
    decode(bytes);
    return bytes;
  }

  /** Pulse channels cover only steppers; servo limits remain in their motor/driver model. */
  public static function forSteppers(model:RobotModel, directionSetupTicks:Int = 0):DeviceLayout {
    var channels:Array<DeviceChannel> = [];
    for (actuator in model.actuators) {
      if (actuator.fullStepsPerRevolution > 0) {
        channels.push(new DeviceChannel(channels.length, actuator.id, 1, directionSetupTicks));
      }
    }
    return new DeviceLayout(channels);
  }

  /** Load a device layout from disk, dispatching `.hxon` (Haxeon Document) and `.json`. */
  public static function load(path:String):DeviceLayout {
    if (path.toLowerCase().endsWith(".hxon")) {
      return switch DeviceLayoutHxon.loadFile(path) {
        case Ok(document): document.layout;
        case Err(error): throw new Exception('robotd: device layout $path: $error');
      };
    }
    return switch std.fs.Files.read(path) {
      case Ok(content): decode(content);
      case Err(error): throw new Exception('robotd: could not read device layout $path: ${error.describe()}');
    };
  }

  public static function decode(bytes:Bytes):DeviceLayout {
    var root:Null<JsonObject> = switch Json.parse(bytes.toString()) {
      case Ok(value):
        value.asObject();
      case Err(_):
        throw "robotd: malformed device layout JSON";
    };
    if (root == null) throw "robotd: malformed device layout JSON";
    var versionField = root.field("schemaVersion");
    var version = root.int("schemaVersion");
    if (version != VERSION) {
      var label = versionField == null ? "null" : Json.print(versionField);
      throw 'schema v$label is unsupported; expected v$VERSION';
    }
    var channelRecords = root.array("channels");
    if (channelRecords == null) throw "robotd: device layout requires channels";
    var channels:Array<DeviceChannel> = [];
    for (rawRecord in channelRecords) {
      var record = rawRecord.asObject();
      if (record == null) throw "robotd: device layout channel requires an integer index and an actuator ID";
      var index = record.int("index");
      var actuator = record.string("actuator");
      if (index == null || actuator == null || actuator.trim()
        == "") {
        throw "robotd: device layout channel requires an integer index and an actuator ID";
      }
      if (record.has("joint") || record.has("microsteps"))
        throw "robotd: device layout channels contain wiring only; driver settings belong to actuators";
      var directionField = record.field("direction");
      var direction = directionField == null || directionField == JsonValue.Null ? 1 : record.int("direction");
      if (direction == null
        || (direction != 1 && direction != -1)) {
        throw 'robotd: device layout channel $index direction must be 1 or -1';
      }
      var setupField = record.field("direction_setup_ticks");
      var setup = setupField == null || setupField == JsonValue.Null ? 0 : record.int("direction_setup_ticks");
      if (setup == null || setup < 0 || setup
        > 65535) {
        throw 'robotd: device layout channel $index direction_setup_ticks must be an integer from 0 to 65535';
      }
      var skewField = record.field("skew_bound");
      var skew = skewField == null || skewField == JsonValue.Null ? 0.0 : record.number("skew_bound");
      if (skew == null || !Math.isFinite(skew)
        || skew < 0) {
        throw 'robotd: device layout channel $index skew_bound must be a finite nonnegative number';
      }
      channels.push(new DeviceChannel(index, actuator, direction, setup, skew));
    }
    var inputs:Array<DeviceInput> = [];
    var inputsField = root.field("inputs");
    if (inputsField != null && inputsField != JsonValue.Null) {
      var records = inputsField.asList();
      if (records == null) throw "robotd: device layout inputs must be an array";
      if (records.length > 64) throw "robotd: device layout supports at most 64 inputs";
      var switches = new Map<String, Bool>();
      var pins = new Map<String, Bool>();
      for (rawRecord in records) {
        var record = rawRecord.asObject();
        if (record == null)
          throw "robotd: device input requires ordered index, switch ID, actuator ID and electrical polarity";
        var index = record.int("index");
        var id = record.string("switch_id");
        var actuator = record.string("actuator");
        var polarity = record.bool("active_high");
        var pinField = record.field("pin");
        var pin = pinField == null || pinField == JsonValue.Null ? "" : record.string("pin");
        if (index == null || index != inputs.length || id == null || id.trim() == ""
          || actuator == null || actuator.trim() == "" || polarity == null || pin == null) {
          throw "robotd: device input requires ordered index, switch ID, actuator ID and electrical polarity";
        }
        if (switches.exists(id)) throw "robotd: duplicate switch input";
        if (pin != "" && pins.exists(pin)) throw "robotd: duplicate input pin";
        switches.set(id, true);
        if (pin != "") pins.set(pin, true);
        inputs.push(new DeviceInput(index, id, actuator, polarity, pin));
      }
    }
    return new DeviceLayout(channels, inputs);
  }

}
