package processkit.moonraker;

import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Compares a Klipper configuration as written with the one Klipper reports running (`configfile.settings` and
 * `configfile.warnings`). Klipper lower-cases keys and returns numbers and booleans as such, and adds defaults for what the
 * file leaves out; only what the file says is compared. A pin that is still a placeholder is for the user to replace, so a
 * caller passes the text it actually uploaded.
 */
class ConfigReadback {
  /** Relative tolerance of two numbers: Klipper reads a decimal and writes a double. */
  public static inline var TOLERANCE:Float = 1e-6;

  static function number(text:String):Null<Float> {
    var trimmed = StringTools.trim(text);
    if (trimmed.length == 0) return null;
    for (index in 0...trimmed.length) {
      var code = trimmed.charCodeAt(index);
      if (!((code >= 48
        && code <= 57) || code == 43 || code == 45 || code == 46 || code == 101 || code == 69)) return null;
    }
    var value = Std.parseFloat(trimmed);
    return Math.isFinite(value) ? value : null;
  }

  static function flatten(value:JsonValue):Array<Float> {
    return switch value {
      case List(items):
        var result:Array<Float> = [];
        for (item in items) result = result.concat(flatten(item));
        result;
      case Integer(v): [v.toFloat()];
      case Number(v): [v];
      case _: [Math.NaN];
    };
  }

  static function describeValue(value:JsonValue):String {
    return switch value {
      case Null: "null";
      case Bool(b): b ? "true" : "false";
      case Integer(i): '$i';
      case Number(n): Std.string(n);
      case Text(s): s;
      case _: value.toString();
    };
  }

  /** The differences, each a sentence: a section or key the machine does not have, a value that differs, a warning Klipper gave. */
  public static function compare(expected:Map<String, Map<String, String>>, settings:Null<JsonObject>,
      warnings:Array<JsonValue>):Array<String> {
    var problems:Array<String> = [];
    if (settings == null) return ["Klipper reports no running configuration"];
    var sections = [for (name in expected.keys()) name];
    sections.sort(Reflect.compare);
    for (name in sections) {
      var running = settings.object(name.toLowerCase());
      if (running == null) {
        problems.push('[$name] is not in the running configuration');
        continue;
      }
      var keys = expected.get(name);
      if (keys == null) continue;
      var names = [for (key in keys.keys()) key];
      names.sort(Reflect.compare);
      for (key in names) {
        var rawWanted = keys.get(key);
        var wanted = StringTools.trim(rawWanted == null ? "" : rawWanted);
        var actual = running.field(key.toLowerCase());
        if (actual == null || actual == JsonValue.Null) {
          problems.push('[$name] $key is not in the running configuration');
          continue;
        }
        var same = switch actual {
          case List(_):
            // A list Klipper parsed (`gear_ratio: 54:18` is [[54, 18]]): the same numbers in the same order.
            var values = flatten(actual);
            var parts = [for (part in std.regex.Regex.compile("[,:\\n]").unwrap().split(wanted)) number(part)];
            var ok = parts.length == values.length;
            for (index in 0...parts.length) {
              var part = parts[index];
              if (!ok) break;
              ok = part != null && Math.abs(part - values[index]) <= TOLERANCE * Math.max(1.0, Math.abs(part));
            }
            ok;
          case Bool(b):
            wanted.toLowerCase() == (b ? "true" : "false");
          case Integer(i):
            var parsed = number(wanted);
            var value = i.toFloat();
            parsed != null && Math.abs(parsed - value) <= TOLERANCE * Math.max(1.0, Math.abs(parsed));
          case Number(value):
            var parsed = number(wanted);
            parsed != null && Math.abs(parsed - value) <= TOLERANCE * Math.max(1.0, Math.abs(parsed));
          case _:
            StringTools.trim(describeValue(actual)).toLowerCase() == wanted.toLowerCase();
        };
        if (!same) problems.push('[$name] $key is ${describeValue(actual)}, the file says $wanted');
      }
    }
    for (warning in warnings) {
      var obj = warning.asObject();
      var message = obj == null ? null : obj.string("message");
      problems.push("Klipper warns: " + (message == null ? describeValue(warning) : message));
    }
    return problems;
  }
}
