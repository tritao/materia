package materia.casting;

import std.json.JsonObject;
import std.json.JsonValue;

/** An input is either supplied or explicitly unresolved. Design-rule limits
 * remain ordinary numbers; this type carries missing accuracy/evidence inputs.
 */
@:wire enum CastingInput {
  @:id(1) Known(value:Float);
  @:id(2) Unresolved(reason:String);
}

/** Text evidence uses the same states, with a concrete wire-safe value type. */
@:wire enum CastingTextInput {
  @:id(1) Known(value:String);
  @:id(2) Unresolved(reason:String);
}

class CastingInputs {
  public static function require(input:CastingInput):Float return switch input {
    case Known(value):
      value;
    case Unresolved(reason):
      throw "Unresolved casting input: " + reason;
  };

  public static function isKnown(input:CastingInput):Bool return switch input {
    case Known(_):
      true;
    case Unresolved(_):
      false;
  };

  public static function missing(inputs:Array<CastingInput>):Array<String> {
    final result:Array<String> = [];
    for (input in inputs) {
      if (input is Unresolved(reason)) {
        if (!result.contains(reason)) result.push(reason);
      }
    }
    return result;
  }

  public static function record(input:CastingInput):JsonValue return switch input {
    case Known(value):
      materia.project.CanonicalJson.toJsonValue({kind: "known", value: value});
    case Unresolved(reason):
      materia.project.CanonicalJson.toJsonValue({kind: "unresolved", reason: reason});
  };

  public static function requireText(input:CastingTextInput):String return switch input {
    case Known(value):
      value;
    case Unresolved(reason):
      throw "Unresolved casting input: " + reason;
  };
  public static function textIsKnown(input:CastingTextInput):Bool return switch input {
    case Known(_):
      true;
    case Unresolved(_):
      false;
  };
  public static function textRecord(input:CastingTextInput):JsonValue return switch input {
    case Known(value):
      materia.project.CanonicalJson.toJsonValue({kind: "known", value: value});
    case Unresolved(reason):
      materia.project.CanonicalJson.toJsonValue({kind: "unresolved", reason: reason});
  };

  static function reason(obj:JsonObject):String {
    CastingRecordCodec.jsonFields(obj, ["kind", "reason"]);
    final value = CastingRecordCodec.jsonString(obj, "reason");
    if (value.trim() == "") throw "Missing unresolved casting input reason";
    for (code in value.codePoints()) {
      if (code == 0) throw "Invalid unresolved casting input reason";
    }
    return value;
  }

  public static function number(raw:JsonValue):CastingInput {
    final obj = CastingRecordCodec.requireObject(raw, "casting input");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "known":
        CastingRecordCodec.jsonFields(obj, ["kind", "value"]);
        Known(CastingRecordCodec.jsonNumber(obj, "value"));
      case "unresolved":
        Unresolved(reason(obj));
      default:
        throw "Unknown casting input state";
    };
  }

  public static function text(raw:JsonValue):CastingTextInput {
    final obj = CastingRecordCodec.requireObject(raw, "casting input");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "known":
        CastingRecordCodec.jsonFields(obj, ["kind", "value"]);
        final value = CastingRecordCodec.jsonString(obj, "value");
        if (value.trim() == "") throw "Empty known casting input";
        for (code in value.codePoints()) {
          if (code == 0) throw "Invalid known casting input text";
        }
        CastingTextInput.Known(value);
      case "unresolved":
        CastingTextInput.Unresolved(reason(obj));
      default:
        throw "Unknown casting input state";
    };
  }
}
