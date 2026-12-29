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
  public static function encode(value:Null<Any>):String return encodeJson(toJsonValue(value));

  /** `value` as its identity text. */
  public static function encodeJson(value:JsonValue):String {
    final out = StringBuilder();
    putJson(out, value, false);
    return out.toString();
  }

  /** The identity text of the value JSON `text` holds, however it was written. */
  public static function encodeText(text:String):String return encodeJson(parse(text));

  /** The lowercase hex SHA-256 of `encode(value)`'s UTF-8 bytes. */
  public static function digest(value:Null<Any>):String return digestJson(toJsonValue(value));

  /** The lowercase hex SHA-256 of `encodeJson(value)`'s UTF-8 bytes. */
  public static function digestJson(value:JsonValue):String
    return Sha256.digest(Bytes.ofString(encodeJson(value))).toHex();

  /** The `digest` of the value JSON `text` holds, however it was written. */
  public static function digestText(text:String):String return digestJson(parse(text));

  /** `encode` for a file read back field by field: the same text, with each null field written as `null`. */
  public static function write(value:Null<Any>):String return writeJson(toJsonValue(value));

  /** `write` for a `JsonValue`. */
  public static function writeJson(value:JsonValue):String {
    final out = StringBuilder();
    putJson(out, value, true);
    return out.toString();
  }

  /** Converts a `JsonValue`, `JsonObject`, or plain record value into a `JsonValue`. */
  public static function toJsonValue(value:Null<Any>):JsonValue {
    if (value == null) return JsonValue.Null;
    if ((value is JsonValue)) return value;
    if ((value is JsonObject)) return JsonValue.Object(value);
    if (value is Bool) return JsonValue.Bool(value);
    if (value is Int) return JsonValue.Integer(Int64.ofInt(value));
    if (value is Float) return JsonValue.Number(value);
    if (value is String) return JsonValue.Text(value);
    final items = value as? Array;
    if (items != null) return JsonValue.List([for (item in items) toJsonValue(item)]);
    if (runtime.DynamicAccess.isFunction(value)) throw "A function has no JSON form";
    return JsonValue.Object(JsonObject.of([for (key in runtime.DynamicAccess.fields(value))
      JsonField(key, toJsonValue(runtime.DynamicAccess.field(value, key)))]));
  }

  /** Converts a `JsonValue` back into plain dynamic record/array/primitive values. */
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
      final result:Any = {};
      for (entry in obj) runtime.DynamicAccess.setField(result, entry.name, fromJson(entry.value));
      result;
  };

  /** Parse JSON text into a `JsonValue`, throwing `Exception` on malformed input. */
  public static function parseJsonValue(text:String):JsonValue return switch Json.parse(text) {
    case Ok(value): value;
    case Err(error): throw Exception('Invalid JSON: $error');
  };

  /** Parse JSON text into a `JsonObject`, throwing `Exception` if not a JSON object. */
  public static function parseJsonObject(text:String):JsonObject {
    final obj = parseJsonValue(text).asObject();
    if (obj == null) throw Exception("JSON payload must be an object");
    return obj;
  }

  /** Parse JSON text into plain dynamic values (`fromJson(parseJsonValue(text))`). */
  public static function parseJson(text:String):Null<Any> return fromJson(parseJsonValue(text));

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
        final kept:Array<JsonField> = [];
        for (entry in fields) {
          if (nulls || !absentJson(entry.value)) kept.push(entry);
        }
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

  /** Keys in ascending order of their character codes. */
  static function compareKeys(a:String, b:String):Int {
    final itA = a.utf16Units();
    final itB = b.utf16Units();
    while (itA.hasNext() && itB.hasNext()) {
      final difference = itA.next() - itB.next();
      if (difference != 0) return difference;
    }
    return if (itA.hasNext()) 1 else if (itB.hasNext()) -1 else 0;
  }

  static function quote(out:StringBuilder, text:String):Void {
    out.append('"');
    var start = text.startIndex();
    for (idx in text.indices()) {
      final code = text.codePointAt(idx);
      final escaped:Null<String> = switch code {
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
      out.append(text.slice(start, idx));
      out.append(escaped);
      start = text.indexAfter(idx);
    }
    out.append(text.slice(start));
    out.append('"');
  }
}
