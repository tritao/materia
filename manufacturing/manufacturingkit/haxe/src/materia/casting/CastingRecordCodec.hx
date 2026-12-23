package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.CanonicalJson;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

class CastingRecordCodec {
  /** Parse JSON text into plain Haxe values using `std.json.Json`. */
  public static function parseJson(text:String):Null<Any> return fromJson(Json.parse(text).unwrap());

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

  /** An optional finite number field of a `JsonObject`. */
  public static function jsonOptionalNumber(obj:JsonObject, name:String):Null<Float>
    return jsonField(obj, name) == null ? null : jsonNumber(obj, name);

  /** A required integer field of a `JsonObject`. */
  public static function jsonInteger(obj:JsonObject, name:String):Int {
    var n = jsonNumber(obj, name);
    if (n != Math.floor(n)) throw "Invalid casting integer: " + name;
    return n.toInt();
  }

  /** A required string field of a `JsonObject`. */
  public static function jsonString(obj:JsonObject, name:String):String {
    var s = obj.string(name);
    if (s == null) throw "Invalid casting text: " + name;
    return s;
  }

  /** An optional string field of a `JsonObject`. */
  public static function jsonOptionalString(obj:JsonObject, name:String):Null<String>
    return jsonField(obj, name) == null ? null : jsonString(obj, name);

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

  /** An optional boolean field of a `JsonObject`. */
  public static function jsonOptionalBool(obj:JsonObject, name:String):Null<Bool> return obj.bool(name);

  /** Require a `JsonValue` to be an array. */
  public static function requireArray(value:JsonValue, label:String = "casting record"):Array<JsonValue> {
    var list = value.asList();
    if (list == null) throw 'Invalid $label';
    return list;
  }

  /** Require exact field names on a `JsonObject`. */
  public static function jsonFields(obj:JsonObject, names:Array<String>):Void {
    if (obj.length != names.length) throw "Unexpected casting record fields";
    for (name in names) if (!obj.has(name)) throw "Missing casting field: " + name;
  }

  /** Require a sorted bounded list of unique casting identifier strings. */
  public static function jsonIdentifiers(obj:JsonObject, name:String, maximum:Int = 512):Array<String> {
    var values:Array<String> = [];
    var raw = jsonArray(obj, name);
    if (raw.length > maximum) throw "Too many casting references: " + name;
    for (value in raw) {
      var id = value.asText();
      if (id == null) throw "Invalid casting reference: " + name;
      CastingFeatureCodec.identifier(id);
      if (values.indexOf(id) >= 0) throw "Duplicate casting reference: " + name;
      values.push(id);
    }
    std.Comparison.sort(values);
    return values;
  }

  /** Return a copy of `obj` with field `name` set to `value`. */
  public static function jsonWithField(obj:JsonObject, name:String, value:JsonValue):JsonValue {
    var fields:Array<JsonField> = [];
    var replaced = false;
    for (entry in obj) {
      if (entry.name == name) {
        fields.push(new JsonField(name, value));
        replaced = true;
      } else fields.push(entry);
    }
    if (!replaced) fields.push(new JsonField(name, value));
    return JsonValue.Object(JsonObject.of(fields));
  }

  /** Return a copy of `obj` without field `name`. */
  public static function jsonWithoutField(obj:JsonObject, name:String):JsonValue
    return JsonValue.Object(JsonObject.of([for (entry in obj) if (entry.name != name) entry]));

  /** Validate and decode a frame from a `JsonValue`. */
  public static function jsonFrame(raw:Null<JsonValue>):AssemblyFrame {
    if (raw == null) throw "Expected casting frame object";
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

  /** Validate and return a required `JsonValue` field as a `JsonObject`. */
  public static function requireFieldObject(obj:JsonObject, name:String, label:String = "casting record"):JsonObject {
    var value = jsonField(obj, name);
    if (value == null) throw 'Invalid $label';
    return requireObject(value, label);
  }

  /** Project a `JsonValue` tree into plain Haxe values for record validators. */
  public static function fromJson(value:JsonValue):Null<Any> return switch value {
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
      var result:Any = {};
      for (entry in obj) runtime.DynamicAccess.setField(result, entry.name, fromJson(entry.value));
      result;
  };

  public static function asObject(raw:Null<Any>):Null<JsonObject> {
    if (raw == null || (raw is Bool) || (raw is Int) || (raw is Float) || (raw is String) || (raw is Array))
      return null;
    if ((raw is JsonObject)) return cast(raw, JsonObject);
    if ((raw is JsonValue)) return (cast raw:JsonValue).asObject();
    return CanonicalJson.toJsonValue(raw).asObject();
  }

  public static function asList(raw:Null<Any>):Null<Array<Any>> {
    if (raw == null) return null;
    if ((raw is Array)) return (cast raw:Array<Any>);
    if ((raw is JsonValue)) {
      var list = (cast raw:JsonValue).asList();
      return list == null ? null : [for (item in list)(item:Any)];
    }
    return null;
  }

  public static function has(raw:Null<Any>, name:String):Bool {
    var obj = asObject(raw);
    return obj != null && obj.has(name);
  }

  public static function field(raw:Null<Any>, name:String):Null<JsonValue> {
    var obj = asObject(raw);
    var v = obj == null ? null : obj.field(name);
    return v == null || v == JsonValue.Null ? null : v;
  }

  public static function rawField(raw:Null<Any>, name:String):Null<JsonValue> {
    var obj = asObject(raw);
    return obj == null ? null : obj.field(name);
  }

  public static function withField(raw:Null<Any>, name:String, value:Null<Any>):JsonValue {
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

  public static function withoutField(raw:Null<Any>, name:String):JsonValue {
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

  public static function number(raw:Null<Any>, name:String):Float {
    var obj = asObject(raw);
    var n = obj == null ? null : obj.number(name);
    if (n == null) throw "Invalid casting number: " + name;
    if (!Math.isFinite(n)) throw "Nonfinite casting number: " + name;
    return n;
  }

  public static function optionalNumber(raw:Null<Any>, name:String):Null<Float>
    return field(raw, name) == null ? null : number(raw, name);

  public static function optionalBool(raw:Null<Any>, name:String):Null<Bool> {
    var obj = asObject(raw);
    return obj == null ? null : obj.bool(name);
  }

  public static function string(raw:Null<Any>, name:String):String {
    var obj = asObject(raw);
    var s = obj == null ? null : obj.string(name);
    if (s == null) throw "Invalid casting text: " + name;
    return s;
  }

  public static function array(raw:Null<Any>, name:String):Array<Any> {
    var obj = asObject(raw);
    var list = obj == null ? null : obj.array(name);
    if (list == null) throw "Invalid casting array: " + name;
    return [for (item in list)(item:Any)];
  }

  public static function frame(raw:Null<Any>):AssemblyFrame {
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
