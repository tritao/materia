package componentkit;

import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor.InputSpec;
import runtime.TypeInfo;
import std.Int64;
import std.expression.Value;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.TextCursor;

/** Bounds on a numeric component parameter struct field. */
@:annotation struct Range {
  public var min:Null<Float> = null;
  public var max:Null<Float> = null;
}

/** Physical quantity dimension and default HXON unit suffix (e.g. "length", "mm"). */
@:annotation struct Quantity {
  public var dimension:String;
  public var unit:String;
}

/** Comma-separated allowed choices for a String parameter field. */
@:annotation struct Choice {
  public var values:String;
}

/** Marks a field whose choices are backed by a catalog / `describe()`. */
@:annotation struct Catalog {
  public var enabled:Bool = true;
}

/** Human-readable inspector description for a parameter field. */
@:annotation struct Doc {
  public var text:String;
}

/** Derives ComponentDescriptor `InputSpec`s from a Haxeon struct's `typeInfo<T>()`
    and encodes resolved `Map<String, Value>` into JSON for `Json.decode<T>()`. */
class StructDescriptor {
  public static function inputsFrom(info:TypeInfo):Result<Array<InputSpec>, String> {
    if (info.sourceKind != "struct") return Err('Expected a struct for "${info.name}", got ${info.sourceKind}');
    final specs:Array<InputSpec> = [];
    for (field in info.fields) {
      var min:Null<Float> = null;
      var max:Null<Float> = null;
      var dimension:Null<String> = null;
      var unit:Null<String> = null;
      var choices:Array<String> = [];
      var catalog = false;
      var doc = "";

      for (ann in field.annotationValues) {
        final shortName = shortAnnotationName(ann.name);
        switch shortName {
          case "Range":
            for (arg in ann.arguments) {
              if (arg.name == "min" && arg.value != null) min = toFloat(arg.value);
              if (arg.name == "max" && arg.value != null) max = toFloat(arg.value);
            }
          case "Quantity":
            for (arg in ann.arguments) {
              if (arg.name == "dimension" && arg.value != null) dimension = '${arg.value}';
              if (arg.name == "unit" && arg.value != null) unit = '${arg.value}';
            }
          case "Choice":
            for (arg in ann.arguments) {
              if (arg.name == "values" && arg.value != null) {
                choices = [for (part in ('${arg.value}').split(",")) if (part.trim() != "") part.trim()];
              }
            }
          case "Catalog":
            catalog = true;
            for (arg in ann.arguments) {
              if (arg.name == "enabled" && arg.value != null) catalog = arg.value == true;
            }
          case "Doc":
            for (arg in ann.arguments) {
              if (arg.name == "text" && arg.value != null) doc = '${arg.value}';
            }
          default:
        }
      }

      final cursor = new TextCursor(field.type);
      final nullable = cursor.skipText("Null<") && field.type.endsWith(">");
      final inner =
        nullable ? field.type.slice(cursor.index(), field.type.indexBefore(field.type.endIndex())) : field.type;
      final hxonBase = switch inner {
        case "Float", "Float64", "Float32": dimension != null ? "quantity:" + dimension : "Float";
        case "Int", "Int32", "Int64": dimension != null ? "quantity:" + dimension : "Int";
        case "String": "String";
        case "Bool": "Bool";
        default: return Err('Unsupported parameter field type "${field.type}" on ${info.name}.${field.name}');
      };
      final hxonType = nullable ? 'Null<$hxonBase>' : hxonBase;
      final defaultVal = decodeDefault(field.defaultValue, dimension ?? "");
      final required = !nullable && field.defaultValue == null;
      final hints = new ParameterHints(choices, min, max, catalog);
      specs.push(new InputSpec(field.name, hxonType, defaultVal, unit, hints, doc, required));
    }
    return Ok(specs);
  }

  /** Encode resolved component values as plain JSON suitable for `Json.decode<YourStruct>()`. */
  public static function valuesToJson(values:Map<String, Value>):Result<String, String> {
    final keys = [for (k in values.keys()) k];
    keys.sort((a, b) -> std.Comparison.compare(a, b));
    final fields:Array<JsonField> = [];
    for (key in keys) {
      final value = values.get(key);
      if (value == null) continue;
      fields.push(new JsonField(key, try toJsonValue(value)));
    }
    return Ok(Json.print(Object(JsonObject.of(fields))));
  }

  static function toJsonValue(value:Value):Result<JsonValue, String> {
    return switch value {
      case Number(amount, _) if (Math.isFinite(amount)):
        if (Math.floor(amount) == amount && Math.abs(amount) <= 9007199254740991.0)
          Ok(JsonValue.Integer(Int64.fromFloat(amount)))
            else Ok(JsonValue.Number(amount));
      case Number(_, _): Err("Cannot encode non-finite number");
      case Text(s): Ok(JsonValue.Text(s));
      case Boolean(b): Ok(JsonValue.Bool(b));
      case Nil: Ok(JsonValue.Null);
      case List(items):
        final list:Array<JsonValue> = [];
        for (item in items) list.push(try toJsonValue(item));
        Ok(JsonValue.List(list));
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> std.Comparison.compare(a, b));
        final out:Array<JsonField> = [];
        for (key in keys) {
          final v = fields.get(key);
          if (v != null) out.push(new JsonField(key, try toJsonValue(v)));
        }
        Ok(JsonValue.Object(JsonObject.of(out)));
    };
  }

  static function decodeDefault(def:Null<TypeInfoDefault>, dimension:String):Null<Value> {
    if (def == null) return null;
    return switch def.type {
      case "Int", "Float": Number(toFloat(def.value), dimension);
      case "String": Text('${def.value}');
      case "Bool": Boolean(def.value == true);
      case "Null": Nil;
      default: null;
    };
  }

  static function toFloat<T>(v:T):Float return Float.parse('$v').unwrapOr(0.0);

  static function shortAnnotationName(name:String):String {
    final dot = name.findLast(".");
    return dot == null ? name : name.slice(name.indexAfter(dot));
  }
}
