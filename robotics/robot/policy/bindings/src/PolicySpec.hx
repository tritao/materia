package materia.robot.policy;

import materia.robot.policy.VelocityReference.VelocityCommand;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** One term of the observation vector, in the order the policy was trained on. */
enum ObservationTerm {
  /** Base angular velocity from the gyroscope, rad/s in the base frame. 3 values. */
  AngularVelocity(scale:Array<Float>);
  /** Unit down vector in the base frame, estimated from the IMU. 3 values. */
  ProjectedGravity(scale:Array<Float>);
  /** The velocity reference: forward, lateral, yaw rate. 3 values. */
  VelocityCommand(scale:Array<Float>);
  /** Joint positions from the encoders, minus the default pose. One value per policy joint. */
  JointPosition(scale:Array<Float>);
  /** Joint velocities from the encoders. One value per policy joint. */
  JointVelocity(scale:Array<Float>);
  /** The previous action, as the policy output it. One value per policy joint. */
  LastAction(scale:Array<Float>);
  /** sin and cos of a gait clock with the given period in seconds. 2 values. */
  GaitPhase(period:Float);
}

/** A tensor the policy carries from one call to the next, e.g. an LSTM's h and c, zero at the start. */
typedef RecurrentState = {input:String, output:String};

/** Where the IMU the observation reads is mounted, when the model does not already have one. */
typedef ImuSpec = {id:String, link:String, position:Array<Float>, rotation:Array<Float>};

/** Gains for the joints the policy does not drive: they hold a pose. */
typedef HoldSpec = {kp:Float, kd:Float, pose:Map<String, Float>};

/** Limits and deadline handling for the velocity command. */
typedef CommandSpec = {limit:Array<Float>, acceleration:Array<Float>};

/**
 * Everything a controller needs to run a learned policy on a robot, apart from
 * the network itself: what the network sees and how its output becomes joint
 * servo targets. It is authored beside the model as JSON (`policy.json`).
 *
 * Observation terms are scaled element-wise, as in training; a scale is one
 * number or one per element.
 */
class PolicySpec {
  public static inline final VERSION = 1;

  public final name:String;
  /** Free-form provenance: where the policy came from and under which licence. */
  public final source:Map<String, String>;
  /** ONNX file, relative to the spec file. */
  public final model:String;
  /** Seconds between policy evaluations. */
  public final controlPeriod:Float;
  /** Observations stacked into the input, newest last; 1 means no history. */
  public final historyLength:Int;
  /** RobotModel joint IDs the policy drives, in the order of its observation and action. */
  public final joints:Array<String>;
  public final defaultPose:Array<Float>;
  public final kp:Array<Float>;
  public final kd:Array<Float>;
  /** target = default + actionScale * action. */
  public final actionScale:Float;
  public final observation:Array<ObservationTerm>;
  public final observationInput:String;
  public final actionOutput:String;
  public final recurrent:Array<RecurrentState>;
  public final imu:ImuSpec;
  public final hold:Null<HoldSpec>;
  public final command:CommandSpec;

  public function new(fields:{
    name:String,
    source:Map<String, String>,
    model:String,
    controlPeriod:Float,
    historyLength:Int,
    joints:Array<String>,
    defaultPose:Array<Float>,
    kp:Array<Float>,
    kd:Array<Float>,
    actionScale:Float,
    observation:Array<ObservationTerm>,
    observationInput:String,
    actionOutput:String,
    recurrent:Array<RecurrentState>,
    imu:ImuSpec,
    hold:Null<HoldSpec>,
    command:CommandSpec
  }) {
    name = fields.name;
    source = fields.source;
    model = fields.model;
    controlPeriod = fields.controlPeriod;
    historyLength = fields.historyLength;
    joints = fields.joints;
    defaultPose = fields.defaultPose;
    kp = fields.kp;
    kd = fields.kd;
    actionScale = fields.actionScale;
    observation = fields.observation;
    observationInput = fields.observationInput;
    actionOutput = fields.actionOutput;
    recurrent = fields.recurrent;
    imu = fields.imu;
    hold = fields.hold;
    command = fields.command;
    validate();
  }

  /** Number of values in one (unstacked) observation. */
  public function observationSize():Int {
    var size = 0;
    for (term in observation) size += termSize(term);
    return size;
  }

  public function termSize(term:ObservationTerm):Int return switch term {
    case AngularVelocity(_) | ProjectedGravity(_) | VelocityCommand(_):
      3;
    case JointPosition(_) | JointVelocity(_) | LastAction(_):
      joints.length;
    case GaitPhase(_):
      2;
  };

  function validate():Void {
    final n = joints.length;
    if (n == 0) throw 'policy spec "$name": no joints';
    if (defaultPose.length != n || kp.length != n
      || kd.length != n) {
      throw 'policy spec "$name": defaultPose, kp and kd need one value per joint ($n)';
    }
    if (!(controlPeriod > 0.0)
      || !Math.isFinite(controlPeriod)) {
      throw 'policy spec "$name": controlPeriod must be positive';
    }
    if (historyLength < 1) throw 'policy spec "$name": historyLength must be at least 1';
    for (i in 0...n) {
      if (!Math.isFinite(defaultPose[i]) || !(kp[i] >= 0.0)
        || !(kd[i] >= 0.0)) {
        throw 'policy spec "$name": joint ${joints[i]} has a non-finite pose or a negative gain';
      }
    }
    if (observation.length == 0) throw 'policy spec "$name": no observation terms';
    for (term in observation) {
      final scale = switch term {
        case AngularVelocity(s)
          | ProjectedGravity(s) | VelocityCommand(s) | JointPosition(s) | JointVelocity(s) | LastAction(s):
          s;
        case GaitPhase(period):
          if (!(period > 0.0)) throw 'policy spec "$name": gait period must be positive';
          [1.0];
      };
      final size = termSize(term);
      if (scale.length != 1
        && scale.length != size) {
        throw 'policy spec "$name": a scale needs 1 or $size values, got ${scale.length}';
      }
    }
  }

  // ---- Loading & JSON ---------------------------------------------------

  /** Load a policy specification from disk, dispatching `.hxon` (Haxeon Document) and `.json`. */
  public static function load(path:String):PolicySpec {
    final text = switch std.fs.Files.readText(path) {
      case Ok(content): content;
      case Err(error): throw Exception('policy spec: could not read $path: ${error.describe()}');
    };
    if (path.toLowerCase().endsWith(".hxon")) {
      return switch PolicySpecHxon.parse(text) {
        case Ok(document): document.spec;
        case Err(error): throw Exception('policy spec $path: $error');
      };
    }
    return parse(text);
  }

  public static function parse(text:String):PolicySpec {
    final root = switch Json.parse(text) {
      case Ok(value): value.asObject();
      case Err(error): throw Exception('policy spec: invalid JSON: $error');
    };
    if (root == null) throw "policy spec: root must be an object";
    final version = optionalInt(root, "version", -1);
    if (version != VERSION) throw 'policy spec version $version is not supported (expected $VERSION)';
    final source = Map<String, String>();
    final sourceFields = root.object("source");
    if (sourceFields != null) {
      for (entry in sourceFields) {
        final str = entry.value.asText();
        source.set(entry.name, str ?? Json.print(entry.value));
      }
    }
    final io = requireObject(root, "io");
    final observation = requireArray(root, "observation");
    final recurrent = root.array("recurrent");
    final imu = requireObject(root, "imu");
    final hold = root.object("hold");
    final command = requireObject(root, "command");
    return PolicySpec({name: requireString(root, "name"),
      source: source,
      model: requireString(root, "model"),
      controlPeriod: requireNumber(root, "controlPeriod"),
      historyLength: optionalInt(root, "historyLength", 1),
      joints: strings(require(root, "joints")),
      defaultPose: floats(require(root, "defaultPose")),
      kp: floats(require(root, "kp")),
      kd: floats(require(root, "kd")),
      actionScale: requireNumber(root, "actionScale"),
      observation: [for (term in observation) parseTerm(term)],
      observationInput: requireString(io, "observation"),
      actionOutput: requireString(io, "action"),
      recurrent: recurrent == null ? [] : [for (item in recurrent) {
        final entry = asObject(item, "recurrent item");
        {
          input: requireString(entry, "input"), output: requireString(entry, "output")
        };
      }],
        imu: {
          id: requireString(imu, "id"),
          link: requireString(imu, "link"),
          position: imu.has("position") ? floats(require(imu, "position")) : [0.0, 0.0, 0.0],
          rotation: imu.has("rotation") ? floats(require(imu, "rotation")) : [0.0, 0.0, 0.0, 1.0]
        },
        hold: hold == null ? null : {kp: requireNumber(hold, "kp"),
        kd: requireNumber(hold, "kd"),
        pose: {final pose = Map<String, Float>();
    final poseFields = hold.object("pose");
    if (poseFields != null) {
      for (entry in poseFields) {
        final num = entry.value.asNumber();
        if (num == null) throw 'policy spec: hold pose "${entry.name}" must be a number';
        pose.set(entry.name, num);
      }
    }
    pose;
    }},
      command: {
        limit: floats(require(command, "limit")),
        acceleration: floats(require(command, "acceleration"))
      }});
  }

  static function parseTerm(raw:JsonValue):ObservationTerm {
    final term = asObject(raw, "observation term");
    final kind = requireString(term, "term");
    final scaleField = term.field("scale");
    final scale = scaleField != null ? floats(scaleField) : [1.0];
    return switch kind {
      case "angularVelocity":
        AngularVelocity(scale);
      case "projectedGravity":
        ProjectedGravity(scale);
      case "velocityCommand":
        VelocityCommand(scale);
      case "jointPosition":
        JointPosition(scale);
      case "jointVelocity":
        JointVelocity(scale);
      case "lastAction":
        LastAction(scale);
      case "gaitPhase":
        GaitPhase(requireNumber(term, "period"));
      case _:
        throw 'unknown observation term "$kind"';
    };
  }

  static function asObject(value:JsonValue, label:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw 'policy spec: $label must be an object';
    return obj;
  }

  static function require(object:JsonObject, name:String):JsonValue {
    final value = object.field(name);
    if (value == null) throw 'policy spec: missing "$name"';
    return value;
  }

  static function requireObject(object:JsonObject, name:String):JsonObject {
    final value = require(object, name).asObject();
    if (value == null) throw 'policy spec: "$name" must be an object';
    return value;
  }

  static function requireArray(object:JsonObject, name:String):Array<JsonValue> {
    final value = require(object, name).asList();
    if (value == null) throw 'policy spec: "$name" must be an array';
    return value;
  }

  static function requireString(object:JsonObject, name:String):String {
    final value = require(object, name).asText();
    if (value == null) throw 'policy spec: "$name" must be a string';
    return value;
  }

  static function requireNumber(object:JsonObject, name:String):Float {
    final value = require(object, name).asNumber();
    if (value == null) throw 'policy spec: "$name" must be a number';
    return value;
  }

  static function optionalInt(object:JsonObject, name:String, fallback:Int):Int {
    final value = object.field(name);
    if (value == null) return fallback;
    final result = object.int(name);
    return result ?? fallback;
  }

  /** A JSON number or array of numbers. */
  static function floats(value:JsonValue):Array<Float> {
    final list = value.asList();
    if (list != null) {
      return [for (item in list) {
        final n = item.asNumber();
        if (n == null) throw "policy spec: expected number";
        n;
      }];
    }
    final n = value.asNumber();
    if (n == null) throw "policy spec: expected number or array of numbers";
    return [n];
  }

  static function strings(value:JsonValue):Array<String> {
    final list = value.asList();
    if (list == null) throw "policy spec: expected array of strings";
    return [for (item in list) {
      final s = item.asText();
      if (s == null) throw "policy spec: expected string";
      s;
    }];
  }
}
