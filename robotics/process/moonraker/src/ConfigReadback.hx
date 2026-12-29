package materia.process.moonraker;

import materia.project.Patterns;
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
  public static inline final TOLERANCE:Float = 1e-6;

  static function number(text:String):Null<Float> {
    final trimmed = text.trim();
    if (trimmed == "") return null;
    for (code in trimmed.codePoints()) {
      if (!((code >= 48
        && code <= 57) || code == 43 || code == 45 || code == 46 || code == 101 || code == 69)) {
        return null;
      }
    }
    final value = Float.parse(trimmed.trim()).unwrapOr(Float.NaN);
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
      case Number(n): '$n';
      case Text(s): s;
      case _: value.toString();
    };
  }

  /** The differences, each a sentence: a section or key the machine does not have, a value that differs, a warning Klipper gave. */
  public static function compare(expected:Map<String, Map<String, String>>, settings:Null<JsonObject>,
      warnings:Array<JsonValue>):Array<String> {
    final problems:Array<String> = [];
    if (settings == null) return ["Klipper reports no running configuration"];
    final sections = [for (name in expected.keys()) name];
    std.Comparison.sort(sections);
    for (name in sections) {
      final running = settings.object(name.toLowerCase());
      if (running == null) {
        problems.push('[$name] is not in the running configuration');
        continue;
      }
      final keys = expected.get(name);
      if (keys == null) continue;
      final names = [for (key in keys.keys()) key];
      std.Comparison.sort(names);
      for (key in names) {
        final rawWanted = keys.get(key);
        final wanted = (rawWanted ?? "").trim();
        final actual = running.field(key.toLowerCase());
        if (actual == null || actual == JsonValue.Null) {
          problems.push('[$name] $key is not in the running configuration');
          continue;
        }
        final same = switch actual {
          case List(_):
            // A list Klipper parsed (`gear_ratio: 54:18` is [[54, 18]]): the same numbers in the same order.
            final values = flatten(actual);
            final parts = [for (part in Patterns.compile("[,:\\n]").split(wanted)) number(part)];
            var ok = parts.length == values.length;
            for (index in 0...parts.length) {
              final part = parts[index];
              if (!ok) break;
              ok = part != null && Math.abs(part - values[index]) <= TOLERANCE * Math.max(1.0, Math.abs(part));
            }
            ok;
          case Bool(b):
            wanted.toLowerCase() == (b ? "true" : "false");
          case Integer(i):
            final parsed = number(wanted);
            final value = i.toFloat();
            parsed != null && Math.abs(parsed - value) <= TOLERANCE * Math.max(1.0, Math.abs(parsed));
          case Number(value):
            final parsed = number(wanted);
            parsed != null && Math.abs(parsed - value) <= TOLERANCE * Math.max(1.0, Math.abs(parsed));
          case _:
            describeValue(actual).trim().toLowerCase() == wanted.toLowerCase();
        };
        if (!same) problems.push('[$name] $key is ${describeValue(actual)}, the file says $wanted');
      }
    }
    for (warning in warnings) {
      final obj = warning.asObject();
      final message = obj?.string("message");
      problems.push("Klipper warns: " + (message ?? describeValue(warning)));
    }
    return problems;
  }
}
