package machinekit.operator;
import std.bytes.Bytes;
/** The single saved operator profile format. Other schema versions are rejected. */
class OperatorProfileCodec {
  static final FIELDS:Array<String> = [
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
    .write(toRecord(profile)));
  public static function decode(bytes:Bytes):OperatorProfile return fromRecord(cadkit.parametric.DocumentCodec
    .parseJson(bytes.toString()));

  public static function toRecord(p:OperatorProfile):Dynamic {
    if (p == null) throw "Operator profile is required";
    return {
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
    };
  }

  public static function fromRecord(value:Dynamic):OperatorProfile {
    var record = materia.casting.CastingRecordCodec.asObject(value);
    var version = record == null ? null : record.field("schemaVersion");
    var validVersion = version != null && switch version {
      case Integer(v):
        v == OperatorProfile.CURRENT_VERSION;
      case Number(v):
        v == OperatorProfile.CURRENT_VERSION;
      default:
        false;
    };
    if (!validVersion) throw "Unsupported OperatorProfile schema version";
    if (record == null) throw "Unsupported OperatorProfile schema version";
    for (entry in record) if (!FIELDS.contains(entry.name)) throw 'Invalid OperatorProfile field ${entry.name}';
    var pendant:Array<Null<String>> = [];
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
    return new OperatorProfile(text(record, "name"),
      [for (a in list(record, "axes")) new OperatorAxis(text(a, "id"), text(a, "label"))],
      pendant,
      [for (k in list(record, "keys")) new OperatorKey(readAction(text2(k, "action")), text2(k, "label"))],
      [for (m in list(record, "modes")) readMode(name(m))],
      flag(record, "hasSpindle"),
      flag(record, "hasDoor"),
      [for (r in list(record, "jogRules")) new JogRule(text(r, "axis"),
      readCondition(text(r, "blockedWhen")),
      text(r, "reason"))]);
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

  static function name(value:std.json.JsonValue):String {
    var text = materia.casting.CastingRecordCodec.asString(value);
    if (text == null) throw "Invalid OperatorProfile name";
    return text;
  }
  static function required(value:Dynamic, name:String):std.json.JsonValue {
    var obj = materia.casting.CastingRecordCodec.asObject(value);
    if (obj == null || !obj.has(name)) throw 'Missing OperatorProfile field $name';
    var field = obj.field(name);
    return field == null ? std.json.JsonValue.Null : field;
  }
  static function list(value:Dynamic, name:String):Array<std.json.JsonValue> {
    var result = required(value, name);
    return switch result {
      case List(items):
        items;
      default:
        throw 'Invalid OperatorProfile field $name';
    };
  }
  static function text(value:Dynamic, name:String):String {
    var result = materia.casting.CastingRecordCodec.asString(required(value, name));
    if (result == null || result.trim().length == 0) throw 'Invalid OperatorProfile field $name';
    return result;
  }
  /** Like `text` but allows the empty string, which an unused key's label is. */
  static function text2(value:Dynamic, name:String):String {
    var result = materia.casting.CastingRecordCodec.asString(required(value, name));
    if (result == null) throw 'Invalid OperatorProfile field $name';
    return result;
  }
  static function number(value:Dynamic, name:String):Float {
    var result = materia.casting.CastingRecordCodec.asNumber(required(value, name));
    if (result == null) throw 'Invalid OperatorProfile field $name';
    return result;
  }
  static function flag(value:Dynamic, name:String):Bool {
    var result = materia.casting.CastingRecordCodec.asBool(required(value, name));
    if (result == null) throw 'Invalid OperatorProfile field $name';
    return result;
  }
}
