package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.CanonicalJson;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class CastingRecordCodec {
  /** Parse JSON text into plain Haxe values using `std.json.Json`. */
  public static function parseJson(text:String):Dynamic return fromJson(Json.parse(text).unwrap());

  /** Parse JSON text directly into a `JsonValue`. */
  public static function parseJsonValue(text:String):JsonValue return Json.parse(text).unwrap();

  /** Parse JSON text directly into a `JsonObject`. */
  public static function parseJsonObject(text:String):JsonObject {
    var obj = parseJsonValue(text).asObject();
    if (obj == null) throw "Expected casting record object";
    return obj;
  }

  /** Require a `JsonValue` to be an object. */
  public static function requireObject(value:JsonValue, label:String = "casting record"):JsonObject {
    var obj = value.asObject();
    if (obj == null) throw 'Expected $label object';
    return obj;
  }

  /** Convert an arbitrary record value at a codec boundary into a `JsonObject`. */
  public static function boundaryObject(raw:Dynamic, label:String = "casting record"):JsonObject {
    var obj = asObject(raw);
    if (obj == null) throw 'Expected $label object';
    return obj;
  }

  /** A non-null `JsonValue` field of a `JsonObject`, or null when absent or JSON null. */
  public static function jsonField(obj:JsonObject, name:String):Null<JsonValue> {
    var v = obj.field(name);
    return v == null || v == JsonValue.Null ? null : v;
  }

  /** A required finite number field of a `JsonObject`. */
  public static function jsonNumber(obj:JsonObject, name:String):Float {
    var n = obj.number(name);
    if (n == null) throw "Invalid casting number: " + name;
    if (!Math.isFinite(n)) throw "Nonfinite casting number: " + name;
    return n;
  }

  /** A required string field of a `JsonObject`. */
  public static function jsonString(obj:JsonObject, name:String):String {
    var s = obj.string(name);
    if (s == null) throw "Invalid casting text: " + name;
    return s;
  }

  /** A required array field of a `JsonObject`. */
  public static function jsonArray(obj:JsonObject, name:String):Array<JsonValue> {
    var list = obj.array(name);
    if (list == null) throw "Invalid casting array: " + name;
    return list;
  }

  /** A required boolean field of a `JsonObject`. */
  public static function jsonBool(obj:JsonObject, name:String):Bool {
    var b = obj.bool(name);
    if (b == null) throw "Invalid casting boolean: " + name;
    return b;
  }

  /** Validate and decode a frame from a `JsonValue`. */
  public static function jsonFrame(raw:JsonValue):AssemblyFrame {
    var obj = requireObject(raw, "casting frame");
    if (obj.length != 7) throw "Unexpected casting record fields";
    for (name in ["x", "y", "z", "qx", "qy", "qz", "qw"]) if (!obj.has(name)) throw "Missing casting field: " + name;
    var f:AssemblyFrame = {
      x: jsonNumber(obj, "x"),
      y: jsonNumber(obj, "y"),
      z: jsonNumber(obj, "z"),
      qx: jsonNumber(obj, "qx"),
      qy: jsonNumber(obj, "qy"),
      qz: jsonNumber(obj, "qz"),
      qw: jsonNumber(obj, "qw")
    };
    materia.assembly.AssemblyCodec.validateFrame(f);
    return f;
  }

  /** Project a `JsonValue` tree into plain Haxe values for record validators. */
  public static function fromJson(value:JsonValue):Dynamic return switch value {
    case Null:
      null;
    case Bool(b):
      b;
    case Integer(v):
      v >= -2147483648 && v <= 2147483647 ? v.toInt() : v.toFloat();
    case Number(v):
      v;
    case Text(s):
      s;
    case List(items):
      [for (item in items) fromJson(item)];
    case Object(obj):
      var result:Dynamic = {};
      for (entry in obj) runtime.DynamicAccess.setField(result, entry.name, fromJson(entry.value));
      result;
  };

  public static function asObject(raw:Dynamic):Null<JsonObject> {
    if (raw == null || (raw is Bool) || (raw is Int) || (raw is Float) || (raw is String) || (raw is Array))
      return null;
    if ((raw is JsonObject)) return cast raw;
    if ((raw is JsonValue)) return (cast raw:JsonValue).asObject();
    return CanonicalJson.toJsonValue(raw).asObject();
  }

  public static function asList(raw:Dynamic):Null<Array<Dynamic>> {
    if (raw == null) return null;
    if ((raw is Array)) return cast raw;
    if ((raw is JsonValue)) {
      var list = (cast raw:JsonValue).asList();
      return list == null ? null : [for (item in list)(item:Dynamic)];
    }
    return null;
  }

  public static function asString(raw:Dynamic):Null<String> {
    if ((raw is String)) return cast raw;
    if ((raw is JsonValue)) return (cast raw:JsonValue).asText();
    return null;
  }

  public static function asNumber(raw:Dynamic):Null<Float> {
    if ((raw is Int) || (raw is Float)) return cast raw;
    if ((raw is JsonValue)) return (cast raw:JsonValue).asNumber();
    return null;
  }

  public static function asBool(raw:Dynamic):Null<Bool> {
    if ((raw is Bool)) return cast raw;
    if ((raw is JsonValue)) return (cast raw:JsonValue).asBool();
    return null;
  }

  public static function isObject(raw:Dynamic):Bool return asObject(raw) != null;

  public static function has(raw:Dynamic, name:String):Bool {
    var obj = asObject(raw);
    return obj != null && obj.has(name);
  }

  public static function field(raw:Dynamic, name:String):Null<JsonValue> {
    var obj = asObject(raw);
    var v = obj == null ? null : obj.field(name);
    return v == null || v == JsonValue.Null ? null : v;
  }

  public static function rawField(raw:Dynamic, name:String):Null<JsonValue> {
    var obj = asObject(raw);
    return obj == null ? null : obj.field(name);
  }

  public static function withField(raw:Dynamic, name:String, value:Dynamic):JsonValue {
    var obj = asObject(raw);
    if (obj == null) throw "Expected casting record object";
    var encoded = CanonicalJson.toJsonValue(value);
    var fields:Array<JsonField> = [];
    var replaced = false;
    for (entry in obj) {
      if (entry.name == name) {
        fields.push(new JsonField(name, encoded));
        replaced = true;
      } else fields.push(entry);
    }
    if (!replaced) fields.push(new JsonField(name, encoded));
    return JsonValue.Object(JsonObject.of(fields));
  }

  public static function withoutField(raw:Dynamic, name:String):JsonValue {
    var obj = asObject(raw);
    if (obj == null) throw "Expected casting record object";
    return JsonValue.Object(JsonObject.of([for (entry in obj) if (entry.name != name) entry]));
  }

  /** Assembly instance paths qualify local IDs without allowing empty or parent segments. */
  public static function referencePath(value:String):Void {
    if (value == null || value.length == 0) throw "Invalid casting reference path";
    for (segment in value.split("/")) {
      if (segment == "." || segment == "..") throw "Invalid casting reference path";
      CastingFeatureCodec.identifier(segment);
    }
  }

  public static function number(raw:Dynamic, name:String):Float {
    var obj = asObject(raw);
    var n = obj == null ? null : obj.number(name);
    if (n == null) throw "Invalid casting number: " + name;
    if (!Math.isFinite(n)) throw "Nonfinite casting number: " + name;
    return n;
  }

  public static function optionalNumber(raw:Dynamic, name:String):Null<Float>
    return field(raw, name) == null ? null : number(raw, name);

  public static function integer(raw:Dynamic, name:String):Int {
    var n = number(raw, name);
    if (n != Math.floor(n)) throw "Invalid casting integer: " + name;
    return n.toInt();
  }

  public static function bool(raw:Dynamic, name:String):Bool {
    var obj = asObject(raw);
    var b = obj == null ? null : obj.bool(name);
    if (b == null) throw "Invalid casting boolean: " + name;
    return b;
  }

  public static function optionalBool(raw:Dynamic, name:String):Null<Bool> {
    var obj = asObject(raw);
    return obj == null ? null : obj.bool(name);
  }

  public static function string(raw:Dynamic, name:String):String {
    var obj = asObject(raw);
    var s = obj == null ? null : obj.string(name);
    if (s == null) throw "Invalid casting text: " + name;
    return s;
  }

  public static function optionalString(raw:Dynamic,
      name:String):Null<String> return field(raw, name) == null ? null : string(raw, name);

  public static function array(raw:Dynamic, name:String):Array<Dynamic> {
    var obj = asObject(raw);
    var list = obj == null ? null : obj.array(name);
    if (list == null) throw "Invalid casting array: " + name;
    return [for (item in list)(item:Dynamic)];
  }

  public static function identifiers(row:Dynamic, field:String, maximum:Int = 512):Array<String> {
    var values:Array<String> = [];
    var raw = CastingRecordCodec.array(row, field);
    if (raw.length > maximum) throw "Too many casting references: " + field;
    for (value in raw) {
      var id = asString(value);
      if (id == null) throw "Invalid casting reference: " + field;
      CastingFeatureCodec.identifier(id);
      if (values.indexOf(id) >= 0) throw "Duplicate casting reference: " + field;
      values.push(id);
    }
    std.Comparison.sort(values);
    return values;
  }

  public static function frame(raw:Dynamic):AssemblyFrame {
    CastingFeatureCodec.fields(raw, ["x", "y", "z", "qx", "qy", "qz", "qw"]);
    var f = {
      x: number(raw, "x"),
      y: number(raw, "y"),
      z: number(raw, "z"),
      qx: number(raw, "qx"),
      qy: number(raw, "qy"),
      qz: number(raw, "qz"),
      qw: number(raw, "qw")
    };
    materia.assembly.AssemblyCodec.validateFrame(f);
    return f;
  }
}
