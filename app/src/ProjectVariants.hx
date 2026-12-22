package app;

import std.toml.Toml;
import std.toml.TomlTable;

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
  public static function read(path:String):Array<ProjectVariant> {
    var root = switch Toml.parse(std.fs.Files.readText(path).unwrap()) {
      case Ok(table): table;
      case Err(error): throw 'Could not parse Materia project $path: $error';
    };
    return decode(root);
  }

  public static function decode(root:Null<TomlTable>):Array<ProjectVariant> {
    if (root != null && root.has("jobs"))
      throw 'Removed project field "jobs"; declare "variants"';
    var rawField = root == null ? null : root.field("variants");
    if (rawField == null) return [];
    var raw = rawField.asArray();
    if (raw == null) throw "Project variants must be a list";
    var result:Array<ProjectVariant> = [], seen:Map<String, Bool> = [];
    var entries = root == null ? null : root.table("entrypoints");
    for (value in raw) {
      var item = value.asTable();
      var id = text(item, "id"), entry = text(item, "entrypoint"), kind = text(item, "kind");
      if (seen.exists(id)) throw 'Duplicate project variant "$id"';
      // Older demos selected whole scenes. Preserve their IDs as configurations;
      // runtime tasks belong to the scene's missions, not a separate chooser.
      if (kind == "demo") kind = "configuration";
      if (["configuration", "study"].indexOf(kind) < 0) throw 'Unknown project variant kind "$kind"';
      var entryValue = entries == null ? null : entries.field(entry);
      if (entryValue == null) throw 'Unknown variant entrypoint "$entry"';
      seen.set(id, true);
      result.push({id: id,
        label: text(item, "label"), summary: text(item, "summary"), entrypoint: entry, kind: kind});
    }
    if (result.length == 0) throw "Project variants must not be empty";
    if (!seen.exists(text(root, "defaultVariant"))) throw "Unknown default project variant";
    return result;
  }

  public static function selected(root:Null<TomlTable>, requested:Null<String>):Null<ProjectVariant> {
    var variants = decode(root);
    if (variants.length == 0) {
      if (requested != null) throw "This project does not define variants";
      return null;
    }
    var id = requested == null ? text(root, "defaultVariant") : requested;
    for (variant in variants) if (variant.id == id) return variant;
    throw 'Unknown project variant "$id"';
  }

  public static function entrypoint(root:Null<TomlTable>, requested:Null<String>):String {
    var variant = selected(root, requested);
    return variant == null ? text(root, "defaultEntrypoint") : variant.entrypoint;
  }

  static function text(value:Null<TomlTable>, name:String):String {
    var result = value == null ? null : value.string(name);
    if (result == null) throw 'Project variant field "$name" must be text';
    if (result.trim().length == 0
      || result.length > 500 || SceneCodec.containsNul(result)) throw 'Invalid project variant field "$name"';
    return result;
  }
}
