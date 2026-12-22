package materia.project;

import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/**
 * The one JSON text Materia hashes into a persistent identity: a document id, a certificate's fingerprint, a content
 * key.
 *
 * Ordinary JSON writers emit what they are given in an order and spelling of their own (object keys in source or
 * insertion order, absent and null fields as the value happened to hold them), and a toolchain may change that. An
 * identity taken from that text changes with it, so every identity is taken from `encode` instead, whose text depends
 * only on the value:
 *
 * - object keys in ascending order of their character codes; no whitespace;
 * - an object field that is null, or a number that is not finite, is left out, the same as a field that is absent, so
 *   `{a: 1, b: null}` and `{a: 1}` are one value; inside an array a null keeps its place and is written `null`;
 * - a number as the shortest digits that read back as the same double (ECMAScript's `Number.prototype.toString`,
 *   which string interpolation writes), so an Int and the Float of the same value read alike, and -0 is `0`;
 * - strings escaped as JSON requires and no further: `"`, `\`, and the controls below U+0020, as `\b`, `\t`, `\n`,
 *   `\f`, `\r` or `\u00xx`.
 *
 * `write` is the same text with null fields written: for a file whose format spells every field, read back by a
 * strict reader. It is never hashed.
 */
class CanonicalJson {
  /** `value` (a JSON value: null, Bool, number, String, Array, anonymous object or `JsonValue`) as its identity text. */
  public static function encode(value:Dynamic):String {
    var out = new StringBuilder();
    put(out, value, false);
    return out.toString();
  }

  /** `value` as its identity text. */
  public static function encodeJson(value:JsonValue):String {
    var out = new StringBuilder();
    putJson(out, value, false);
    return out.toString();
  }

  /** The identity text of the value JSON `text` holds, however it was written. */
  public static function encodeText(text:String):String return encodeJson(parse(text));

  /** The lowercase hex SHA-256 of `encode(value)`'s UTF-8 bytes. */
  public static function digest(value:Dynamic):String return Sha256.digest(Bytes.ofString(encode(value))).toHex();

  /** The lowercase hex SHA-256 of `encodeJson(value)`'s UTF-8 bytes. */
  public static function digestJson(value:JsonValue):String
    return Sha256.digest(Bytes.ofString(encodeJson(value))).toHex();

  /** The `digest` of the value JSON `text` holds, however it was written. */
  public static function digestText(text:String):String return digestJson(parse(text));

  /** `encode` for a file read back field by field: the same text, with each null field written as `null`. */
  public static function write(value:Dynamic):String {
    var out = new StringBuilder();
    put(out, value, true);
    return out.toString();
  }

  /** `write` for a `JsonValue`. */
  public static function writeJson(value:JsonValue):String {
    var out = new StringBuilder();
    putJson(out, value, true);
    return out.toString();
  }

  /** Converts a `JsonValue`, `JsonObject`, or dynamic record value into a `JsonValue`. */
  public static function toJsonValue(value:Dynamic):JsonValue {
    if (value == null) return JsonValue.Null;
    if ((value is JsonValue)) return cast value;
    if ((value is JsonObject)) return JsonValue.Object(cast value);
    if ((value is Bool)) {
      var flag:Bool = value;
      return JsonValue.Bool(flag);
    }
    if ((value is Int)) {
      var intValue:Int = value;
      return JsonValue.Integer(Int64.ofInt(intValue));
    }
    if ((value is Float)) {
      var floatValue:Float = value;
      return JsonValue.Number(floatValue);
    }
    if ((value is String)) {
      var text:String = value;
      return JsonValue.Text(text);
    }
    if ((value is Array)) return JsonValue.List([for (item in (cast value:Array<Dynamic>))
      toJsonValue(item)]);
    if (runtime.DynamicAccess.isFunction(value)) throw "A function has no JSON form";
    return JsonValue.Object(JsonObject.of([for (key in runtime.DynamicAccess.fields(value))
      new JsonField(key, toJsonValue(runtime.DynamicAccess.field(value, key)))]));
  }

  static function parse(text:String):JsonValue return switch Json.parse(text) {
    case Ok(value): value;
    case Err(error): throw 'Invalid JSON: $error';
  };

  static function putJson(out:StringBuilder, value:JsonValue, nulls:Bool):Void {
    switch value {
      case Null:
        out.append("null");
      case Bool(flag):
        out.append(flag ? "true" : "false");
      case Integer(intValue):
        out.append('$intValue');
      case Number(floatValue):
        out.append(Math.isFinite(floatValue) ? '$floatValue' : "null");
      case Text(text):
        quote(out, text);
      case List(items):
        out.append("[");
        for (index in 0...items.length) {
          if (index > 0) out.append(",");
          putJson(out, items[index], nulls);
        }
        out.append("]");
      case Object(fields):
        var kept:Array<JsonField> = [];
        for (entry in fields) if (nulls || !absentJson(entry.value)) kept.push(entry);
        kept.sort((a, b) -> compareKeys(a.name, b.name));
        out.append("{");
        for (index in 0...kept.length) {
          if (index > 0) out.append(",");
          quote(out, kept[index].name);
          out.append(":");
          putJson(out, kept[index].value, nulls);
        }
        out.append("}");
    }
  }

  static function absentJson(value:JsonValue):Bool return switch value {
    case Null: true;
    case Number(floatValue): !Math.isFinite(floatValue);
    case _: false;
  };

  static function put(out:StringBuilder, value:Dynamic, nulls:Bool):Void {
    if ((value is JsonValue)) {
      putJson(out, cast value, nulls);
    } else if ((value is JsonObject)) {
      putJson(out, JsonValue.Object(cast value), nulls);
    } else if (absent(value)) {
      out.append("null");
    } else if ((value is String)) {
      quote(out, value);
    } else if ((value is Bool)) {
      out.append((value:Bool) ? "true" : "false");
    } else if ((value is Float)) {
      out.append('${(value:Float)}');
    } else if ((value is Array)) {
      var items:Array<Dynamic> = cast value;
      out.append("[");
      for (index in 0...items.length) {
        if (index > 0) out.append(",");
        put(out, items[index], nulls);
      }
      out.append("]");
    } else if (runtime.DynamicAccess.isFunction(value)) {
      throw "A function has no JSON form";
    } else {
      var keys = runtime.DynamicAccess.fields(value);
      keys.sort(compareKeys);
      out.append("{");
      var first = true;
      for (key in keys) {
        var field:Dynamic = runtime.DynamicAccess.field(value, key);
        if (!nulls && ((field is JsonValue) ? absentJson(cast field) : absent(field))) continue;
        if (!first) out.append(",");
        first = false;
        quote(out, key);
        out.append(":");
        put(out, field, nulls);
      }
      out.append("}");
    }
  }

  /** Whether `value` is written as null: null itself, or a number with no JSON form. */
  static function absent(value:Dynamic):Bool
    return value == null
      || ((value is Float) && !(value is Int) && !Math.isFinite((value:Float)));

  /** Keys in ascending order of their character codes. */
  static function compareKeys(a:String, b:String):Int {
    var length = a.length < b.length ? a.length : b.length;
    for (index in 0...length) {
      var difference = a.charCodeAt(index) - b.charCodeAt(index);
      if (difference != 0) return difference;
    }
    return a.length - b.length;
  }

  static function quote(out:StringBuilder, text:String):Void {
    out.append('"');
    var start = 0;
    for (index in 0...text.length) {
      var code = text.charCodeAt(index);
      var escaped:Null<String> = switch code {
        case '"'.code: '\\"';
        case '\\'.code: '\\\\';
        case 8: '\\b';
        case 9: '\\t';
        case 10: '\\n';
        case 12: '\\f';
        case 13: '\\r';
        default: code < 32 ? '\\u00' + std.text.Format.hex(code, 2) : null;
      };
      if (escaped == null) continue;
      out.appendSub(text, start, index - start);
      out.append(escaped);
      start = index + 1;
    }
    out.appendSub(text, start, text.length - start);
    out.append('"');
  }
}
