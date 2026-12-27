import materia.casting.CastingRecordCodec;
import materia.project.CanonicalJson;
import std.json.JsonValue;

/**
 * Edited copies of encoded records, for checking that the codecs refuse them. A path names object fields and array indices
 * from the root, separated by dots: `document.input.inserts.0.role`.
 */
class JsonEdit {
  /** The value at `path`, which must exist. */
  public static function at(root:JsonValue, path:String):JsonValue {
    var value = root;
    for (step in path.split(".")) value = child(value, step) ?? throw Exception('No "$step" in $path');
    return value;
  }

  /** `root` with `value` at `path`; the last step may name a field the record does not have yet. */
  public static function set(root:JsonValue, path:String, value:Null<Any>):JsonValue {
    final steps = path.split(".");
    final last = steps.pop() ?? throw Exception("Empty path");
    final parents = [root];
    for (step in steps) {
      final parent = parents[parents.length - 1];
      parents.push(child(parent, step) ?? throw Exception('No "$step" in $path'));
    }
    steps.push(last);
    var edited = CanonicalJson.toJsonValue(value);
    while (parents.length > 0) {
      final parent = parents.pop() ?? throw Exception("Empty path");
      edited = withChild(parent, steps[parents.length], edited);
    }
    return edited;
  }

  /** `root` with the list at `path` changed by `edit`, which is given a copy of it. */
  public static function editList(root:JsonValue, path:String, edit:(Array<JsonValue>) -> Void):JsonValue {
    final list = CastingRecordCodec.requireArray(at(root, path), path).copy();
    edit(list);
    return set(root, path, JsonValue.List(list));
  }

  static function child(value:JsonValue, step:String):Null<JsonValue> return switch value {
    case List(items):
      items[index(step, items.length)];
    case _:
      value.field(step);
  };

  static function withChild(parent:JsonValue, step:String, value:JsonValue):JsonValue return switch parent {
    case List(items):
      final changed = items.copy();
      changed[index(step, items.length)] = value;
      JsonValue.List(changed);
    case _:
      CastingRecordCodec.jsonWithField(CastingRecordCodec.requireObject(parent), step, value);
  };

  static function index(step:String, length:Int):Int return switch Int.parse(step) {
    case Ok(index) if (index >= 0 && index < length):
      index;
    case _:
      throw Exception('No item "$step" in a list of $length');
  };
}
