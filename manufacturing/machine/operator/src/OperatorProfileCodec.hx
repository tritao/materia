package materia.machine.operator;
import materia.project.JsonText;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** The single saved operator profile format. Other schema versions are rejected. */
class OperatorProfileCodec {
  static final FIELDS:ReadonlyArray<String> = [
    "schemaVersion",
    "name",
    "axes",
    "pendantAxes",
    "keys",
    "modes",
    "hasSpindle",
    "hasDoor",
    "jogRules"
  ];

  public static function encode(profile:OperatorProfile):Bytes return Bytes.ofString(materia.project.CanonicalJson
    .writeJson(toRecord(profile)));
  public static function decode(bytes:Bytes):OperatorProfile return fromRecord(JsonText.parse(bytes.toString(),
    "operator profile"));

  public static function toRecord(p:OperatorProfile):JsonValue {
    if (p == null) throw "Operator profile is required";
    return materia.project.CanonicalJson.toJsonValue({
      schemaVersion: OperatorProfile.CURRENT_VERSION,
      name: p.name,
      axes: [for (a in p.axes) {
        id: a.id, label: a.label
      }],
      pendantAxes: p.pendantAxes.copy(),
      keys: [for (k in p.keys) {
        action: actionName(k.action), label: k.label
      }],
      modes: [for (m in p.modes) modeName(m)],
      hasSpindle: p.hasSpindle,
      hasDoor: p.hasDoor,
      jogRules: [for (r in p.jogRules) {
        axis: r.axis, blockedWhen: conditionName(r.blockedWhen), reason: r.reason
      }]
    });
  }

  public static function fromRecord(value:JsonValue):OperatorProfile {
    final record = value.asObject();
    final version = record?.field("schemaVersion");
    final validVersion = version != null && switch version {
      case Integer(v):
        v == OperatorProfile.CURRENT_VERSION;
      case Number(v):
        v == OperatorProfile.CURRENT_VERSION;
      default:
        false;
    };
    if (!validVersion) throw "Unsupported OperatorProfile schema version";
    if (record == null) throw "Unsupported OperatorProfile schema version";
    for (entry in record) {
      if (!FIELDS.contains(entry.name)) throw 'Invalid OperatorProfile field ${entry.name}';
    }
    final pendant:Array<Null<String>> = [];
    for (item in list(record, "pendantAxes")) {
      switch item {
        case Null:
          pendant.push(null);
        case Text(s):
          pendant.push(s);
        default:
          throw "Invalid OperatorProfile pendant axis";
      }
    }
    return OperatorProfile(text(record, "name"), {
      axes: [for (a in list(record, "axes")) OperatorAxis(text(requireObj(a, "axes"), "id"),
        text(requireObj(a, "axes"), "label"))],
      pendantAxes: pendant,
      keys: [for (k in list(record, "keys")) OperatorKey(readAction(text2(requireObj(k, "keys"), "action")),
        text2(requireObj(k, "keys"), "label"))],
      modes: [for (m in list(record, "modes")) readMode(name(m))],
      hasSpindle: flag(record, "hasSpindle"),
      hasDoor: flag(record, "hasDoor"),
      jogRules: [for (r in list(record, "jogRules")) JogRule(text(requireObj(r, "jogRules"), "axis"),
        readCondition(text(requireObj(r, "jogRules"), "blockedWhen")),
        text(requireObj(r, "jogRules"), "reason"))]
    });
  }

  static function actionName(a:KeyAction):String return switch a {
    case Unused:
      "unused";
    case DoorToggle:
      "door-toggle";
    case SpindleJog:
      "spindle-jog";
    case WorkLight:
      "work-light";
    case Mist:
      "mist";
    case Vacuum:
      "vacuum";
  };
  static function readAction(s:String):KeyAction return switch s {
    case "unused":
      Unused;
    case "door-toggle":
      DoorToggle;
    case "spindle-jog":
      SpindleJog;
    case "work-light":
      WorkLight;
    case "mist":
      Mist;
    case "vacuum":
      Vacuum;
    case _:
      throw "Invalid OperatorProfile key action";
  };
  static function conditionName(c:OperatorCondition):String return switch c {
    case GearboxEngaged:
      "gearbox-engaged";
    case DoorOpen:
      "door-open";
    case SpindleRunning:
      "spindle-running";
    case ProgramRunning:
      "program-running";
  };
  static function readCondition(s:String):OperatorCondition return switch s {
    case "gearbox-engaged":
      GearboxEngaged;
    case "door-open":
      DoorOpen;
    case "spindle-running":
      SpindleRunning;
    case "program-running":
      ProgramRunning;
    case _:
      throw "Invalid OperatorProfile condition";
  };
  static function modeName(m:OperatorMode):String return switch m {
    case Auto:
      "auto";
    case Mdi:
      "mdi";
    case Jog:
      "jog";
  };
  static function readMode(s:String):OperatorMode return switch s {
    case "auto":
      Auto;
    case "mdi":
      Mdi;
    case "jog":
      Jog;
    case _:
      throw "Invalid OperatorProfile mode";
  };

  static function name(value:JsonValue):String {
    final text = value.asText();
    if (text == null) throw "Invalid OperatorProfile name";
    return text;
  }
  static function requireObj(value:JsonValue, fieldName:String):JsonObject {
    final obj = value.asObject();
    if (obj == null) throw 'Invalid OperatorProfile field $fieldName';
    return obj;
  }
  static function required(obj:JsonObject, name:String):JsonValue {
    if (!obj.has(name)) throw 'Missing OperatorProfile field $name';
    final field = obj.field(name);
    return field ?? JsonValue.Null;
  }
  static function list(obj:JsonObject, name:String):Array<JsonValue> {
    final result = required(obj, name);
    return switch result {
      case List(items):
        items;
      default:
        throw 'Invalid OperatorProfile field $name';
    };
  }
  static function text(obj:JsonObject, name:String):String {
    final result = required(obj, name).asText();
    if (result == null || result.trim() == "") throw 'Invalid OperatorProfile field $name';
    return result;
  }
  /** Like `text` but allows the empty string, which an unused key's label is. */
  static function text2(obj:JsonObject, name:String):String {
    final result = required(obj, name).asText();
    if (result == null) throw 'Invalid OperatorProfile field $name';
    return result;
  }
  static function flag(obj:JsonObject, name:String):Bool {
    final result = required(obj, name).asBool();
    if (result == null) throw 'Invalid OperatorProfile field $name';
    return result;
  }
}
