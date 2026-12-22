package app;

import cadkit.parametric.DocumentCodec;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

typedef ProjectVariant = {
  var id:String;
  var label:String;
  var summary:String;
  var entrypoint:String;
  /** Configuration or study; each replaces the project scene. */
  var kind:String;
}

/** Authored scene variants are independent of runtime missions and their programs. */
class ProjectVariants {
  public static function read(path:String):Array<ProjectVariant> return decode(Json.parse(std.fs.Files
    .readText(path).unwrap()).unwrap());

  public static function decode(root:Dynamic):Array<ProjectVariant> {
    var obj = asObject(root);
    if (obj != null && obj.field("jobs") != null && !obj.field("jobs").match(JsonValue.Null))
      throw 'Removed project field "jobs"; declare "variants"';
    var rawField = obj == null ? null : obj.field("variants");
    if (rawField == null || rawField.match(JsonValue.Null)) return [];
    var raw = rawField.asList();
    if (raw == null) throw "Project variants must be a list";
    var result:Array<ProjectVariant> = [], seen:Map<String, Bool> = [];
    var entries = obj == null ? null : obj.object("entrypoints");
    for (value in raw) {
      var item = value.asObject();
      var id = text(item, "id"), entry = text(item, "entrypoint"), kind = text(item, "kind");
      if (seen.exists(id)) throw 'Duplicate project variant "$id"';
      // Older demos selected whole scenes. Preserve their IDs as configurations;
      // runtime tasks belong to the scene's missions, not a separate chooser.
      if (kind == "demo") kind = "configuration";
      if (["configuration", "study"].indexOf(kind) < 0) throw 'Unknown project variant kind "$kind"';
      var entryValue = entries == null ? null : entries.field(entry);
      if (entryValue == null || entryValue.match(JsonValue.Null)) throw 'Unknown variant entrypoint "$entry"';
      seen.set(id, true);
      result.push({id: id,
        label: text(item, "label"), summary: text(item, "summary"), entrypoint: entry, kind: kind});
    }
    if (result.length == 0) throw "Project variants must not be empty";
    if (!seen.exists(text(obj, "defaultVariant"))) throw "Unknown default project variant";
    return result;
  }

  public static function selected(root:Dynamic, requested:Null<String>):Null<ProjectVariant> {
    var obj = asObject(root);
    var variants = decode(obj);
    if (variants.length == 0) {
      if (requested != null) throw "This project does not define variants";
      return null;
    }
    var id = requested == null ? text(obj, "defaultVariant") : requested;
    for (variant in variants) if (variant.id == id) return variant;
    throw 'Unknown project variant "$id"';
  }

  public static function entrypoint(root:Dynamic, requested:Null<String>):String {
    var obj = asObject(root);
    var variant = selected(obj, requested);
    return variant == null ? text(obj, "defaultEntrypoint") : variant.entrypoint;
  }

  static function asObject(value:Dynamic):Null<JsonObject> {
    if (value == null) return null;
    if ((value is JsonObject)) return cast value;
    if ((value is JsonValue)) return (cast value:JsonValue).asObject();
    return DocumentCodec.toJsonValue(value).asObject();
  }

  static function text(value:Null<JsonObject>, name:String):String {
    var result = value == null ? null : value.string(name);
    if (result == null) throw 'Project variant field "$name" must be text';
    if (result.trim().length == 0
      || result.length > 500 || SceneCodec.containsNul(result)) throw 'Invalid project variant field "$name"';
    return result;
  }
}
