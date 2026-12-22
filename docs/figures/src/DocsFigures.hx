import std.Int64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Computes the data behind the docs' interactive figures with the real kits, so a figure can only show what
 * Materia actually does. Runs as a workspace test from this project's directory: by default it recomputes every
 * figure and fails if one differs from its committed `data/<name>.json`; with `DOCS_FIGURES_WRITE=1` it rewrites
 * them instead.
 */
class DocsFigures {
  static inline var DATA = "data";

  public static function main():Void {
    var write = std.process.Environment.variable("DOCS_FIGURES_WRITE") == "1";
    var stale = 0;
    for (figure in [{name: "paths-vs-trajectories", data: PathsVsTrajectories.compute()}]) {
      var path = '$DATA/${figure.name}.json';
      var text = Json.print(toJsonValue(figure.data)) + "\n";
      if (write) {
        if (!std.fs.Files.metadata(DATA).isOk()) std.fs.Files.createDirectory(DATA).unwrap();
        std.fs.Files.writeText(path, text).unwrap();
        println('wrote $path');
      } else if (!std.fs.Files.metadata(path).isOk() || std.fs.Files.readText(path).unwrap() != text) {
        println('$path is stale: rerun with DOCS_FIGURES_WRITE=1 and review the change');
        stale++;
      }
    }
    if (stale > 0) std.process.Environment.exit(1);
    println(write ? "figures written" : "figures up to date");
  }

  /** Rounded for stable, compact output: micrometres and microseconds are below anything a figure shows. */
  public static function round(value:Float):Float return Math.round(value * 1e6) / 1e6;

  static function toJsonValue(value:Dynamic):JsonValue {
    if (value == null) return JsonValue.Null;
    if (Std.isOfType(value, JsonValue)) return cast value;
    if (Std.isOfType(value, Bool)) return JsonValue.Bool(cast value);
    if (Std.isOfType(value, Int)) return JsonValue.Integer(Int64.ofInt(cast value));
    if (Std.isOfType(value, Float)) {
      var number:Float = cast value;
      if (Math.isFinite(number) && number >= -2147483648.0 && number <= 2147483647.0 && number.truncate() == number)
        return JsonValue.Integer(Int64.ofInt(number.toInt()));
      return JsonValue.Number(number);
    }
    if (Std.isOfType(value, String)) return JsonValue.Text(cast value);
    if (Std.isOfType(value, Array)) return JsonValue.List([for (item in (cast value:Array<Dynamic>))
      toJsonValue(item)]);
    return JsonValue.Object(JsonObject.of([for (key in Reflect.fields(value))
      new JsonField(key, toJsonValue(Reflect.field(value, key)))]));
  }
}
