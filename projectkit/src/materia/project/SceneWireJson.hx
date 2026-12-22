package materia.project;

import std.json.JsonValue;
import std.text.StringBuilder;

/** Preserve JSON numbers before haxeon's integer-token parser can truncate them to Int32. */
class SceneWireJson {
  public static function preserveNumbers(source:String):String {
    var output = new StringBuilder(), copied = 0, index = 0;
    var quoted = false, escaped = false;
    while (index < source.length) {
      var code = source.charCodeAt(index);
      if (quoted) {
        if (escaped) escaped = false;
        else if (code == 92) escaped = true;
        else if (code == 34) quoted = false;
        index++;
        continue;
      }
      if (code == 34) {
        quoted = true;
        index++;
        continue;
      }
      if (code != 45 && !digit(code)) {
        index++;
        continue;
      }
      var start = index, floating = false;
      if (code == 45) index++;
      while (index < source.length && digit(source.charCodeAt(index))) index++;
      if (index < source.length && source.charCodeAt(index) == 46) {
        floating = true;
        index++;
        while (index < source.length && digit(source.charCodeAt(index))) index++;
      }
      if (index < source.length && (source.charCodeAt(index) == 69 || source.charCodeAt(index) == 101)) {
        floating = true;
        index++;
        if (index < source.length && (source.charCodeAt(index) == 43 || source.charCodeAt(index) == 45)) index++;
        while (index < source.length && digit(source.charCodeAt(index))) index++;
      }
      if (!floating) {
        var number = Float.parse(source.substr(start, index - start).trim()).unwrapOr(Float.NaN);
        if (number > 2147483647.0 || number < -2147483648.0) {
          output.appendSub(source, copied, index - copied);
          output.append(".0");
          copied = index;
        }
      }
    }
    if (copied == 0) return source;
    output.appendSub(source, copied, source.length - copied);
    return output.toString();
  }
  static function digit(code:Int):Bool return code >= 48 && code <= 57;
  /** Integer values cannot use the reader's annotated-string map-key conversion. */
  public static function integer(raw:Null<JsonValue>):Void {
    if (raw == null) throw "Scene wire integer must be numeric";
    switch raw {
      case Integer(v):
        if (v < -2147483648 || v > 2147483647) throw "Scene wire integer is fractional or outside Int32";
      case Number(value):
        if (!Math.isFinite(value) || value < -2147483648.0 || value > 2147483647.0
          || Math.floor(value) != value) throw "Scene wire integer is fractional or outside Int32";
      case _:
        throw "Scene wire integer must be numeric";
    }
  }
  static function fieldId(raw:Null<JsonValue>):Int {
    if (raw == null) throw "Scene wire field ID is missing";
    switch raw {
      case Text(label):
        var colon = label.indexOf(":");
        var prefix = colon < 0 ? label : label.substr(0, colon);
        if (prefix.length == 0
          || (prefix.length > 1 && prefix.charCodeAt(0) == 48)) throw "Scene wire field ID is not decimal";
        for (index in 0...prefix.length) if (!digit(prefix.charCodeAt(index)))
          throw "Scene wire field ID is not decimal";
        var value = Float.parse(prefix.trim()).unwrapOr(Float.NaN);
        if (!Math.isFinite(value) || value < 1 || value > 2147483647.0) throw "Scene wire field ID is outside Int32";
        return value.toInt();
      case _:
        integer(raw);
        var value = switch raw {
          case Integer(v): v.toInt();
          case Number(v): v.toInt();
          case _: 0;
        };
        if (value <= 0) throw "Scene wire field ID must be positive";
        return value;
    }
  }
  static function pairs(raw:Null<JsonValue>):Array<Array<JsonValue>> {
    var list = raw == null ? null : raw.asList();
    if (list == null) throw "Scene wire map needs its current tuple representation";
    var result:Array<Array<JsonValue>> = [];
    for (item in list) {
      var pair = item.asList();
      if (pair == null) throw "Scene wire field needs a tuple";
      if (pair.length != 2) throw "Scene wire field needs an ID and value";
      var checked = fieldId(pair[0]);
      result.push(pair);
    }
    return result;
  }
  /** Field IDs come from the current generated codec rather than a second authored schema. */
  public static function integerFields(raw:Null<JsonValue>, canonical:Null<JsonValue>, names:Array<String>):Void {
    fieldMaps(raw, canonical);
    var ids:Array<Int> = [];
    for (pair in pairs(canonical)) {
      var label = pair[0].asText();
      if (label == null) continue;
      var colon = label.indexOf(":");
      if (colon >= 0 && names.indexOf(label.substr(colon + 1)) >= 0) ids.push(fieldId(pair[0]));
    }
    if (ids.length != names.length) throw "Scene wire integer fields are missing from the current codec";
    for (pair in pairs(raw)) if (ids.indexOf(fieldId(pair[0])) >= 0) integer(pair[1]);
  }
  /** Nested qualified frames and settings use the same strict annotated field IDs. */
  static function fieldMaps(raw:Null<JsonValue>, canonical:Null<JsonValue>):Void {
    var expected = canonical == null ? null : canonical.asList();
    var source = raw == null ? null : raw.asList();
    if (expected == null || source == null || expected.length == 0) return;
    var tuple = expected[0].asList();
    if (tuple != null && tuple.length == 2) {
      var label = tuple[0].asText();
      if (label != null && label.indexOf(":") > 0) {
        var fields = pairs(canonical);
        for (pair in pairs(raw)) for (field in fields) if (fieldId(pair[0]) == fieldId(field[0])) {
          fieldMaps(pair[1], field[1]);
          break;
        }
        return;
      }
    }
    for (index in 0...source.length) if (index < expected.length) fieldMaps(source[index], expected[index]);
  }
  /** Current enum arguments are the CAD job, the numeric snug slot or the named final reference. */
  public static function enumArguments(raw:Null<JsonValue>, canonical:Null<JsonValue>):Array<JsonValue> {
    var source = pairs(raw), expected = pairs(canonical);
    if (source.length != 1 || expected.length != 1
      || fieldId(source[0][0]) != fieldId(expected[0][0])) throw "Scene wire invocation needs one current variant";
    var actual = source[0][1].asList(), arguments = expected[0][1].asList();
    if (actual == null || arguments == null) throw "Scene wire invocation needs arguments";
    if (actual.length != arguments.length) throw "Scene wire invocation has the wrong argument count";
    for (index in 0...arguments.length) switch arguments[index] {
      case Integer(_): integer(actual[index]);
      case _:
    }
    return actual;
  }
}
