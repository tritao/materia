package app.editor.chrome;

import std.Observable;

import app.editor.chrome.ExampleCatalog.ExampleEntry;

typedef ExampleFamily = {
  final id:String;
  final title:String;
  final category:String;
  final examples:Array<ExampleEntry>;
}

/** Start-page navigation state and searchable groups; opening still uses the original catalogue entries. */
class ExampleBrowser implements Observable {
  /** "All", then every category in the order the Start page lists them. */
  public static final categories:Array<String> = ["All"].concat([
    for (category in ExampleCatalog.categories)(category:String)
  ]);
  public var query:String = "";
  public var category:String = "All";

  public function new() {}

  public function selectCategory(value:String):Void {
    category = value;
  }

  public function search(value:String):Void {
    query = value;
  }

  public static function families(entries:Array<ExampleEntry>):Array<ExampleFamily> {
    final result:Array<ExampleFamily> = [];
    final groups:Map<String, ExampleFamily> = Map();
    for (entry in entries) {
      final id = familyId(entry.id);
      var group = groups.get(id);
      if (group == null) {
        final entryCategory = entry.category;
        if (entryCategory == null) throw 'Example "${entry.id}" needs a Start-page category';
        group = {id: id, title: familyTitle(id, entry.title), category: entryCategory, examples: []};
        groups.set(id, group);
        result.push(group);
      }
      group.examples.push(entry);
    }
    return result;
  }

  public function filtered(entries:Array<ExampleEntry>):Array<ExampleFamily> {
    final words = [for (word in query.trim().toLowerCase().split(" ")) if (word != "") word];
    final result:Array<ExampleFamily> = [];
    for (family in families(entries)) {
      if (category != "All" && family.category != category) continue;
      final matching = [for (entry in family.examples) if (matches(family, entry, words)) entry];
      if (matching.length > 0) {
        result.push({
          id: family.id,
          title: family.title,
          category: family.category,
          examples: matching
        });
      }
    }
    return result;
  }

  static function matches(family:ExampleFamily, entry:ExampleEntry, words:Array<String>):Bool {
    final text = (family.title + " " + family.category
      + " " + entry.title + " " + variantTitle(entry) + " " + entry.description.join(" ")).toLowerCase();
    for (word in words) {
      if (!text.contains(word)) return false;
    }
    return true;
  }

  public static function familyId(id:String):String return switch id {
    case "bench-mill", "enclosed-bench-mill":
      "bench-mills";
    default:
      id;
  };

  static function familyTitle(id:String, fallback:String):String return switch id {
    case "bench-mills":
      "Bench mills";
    default:
      fallback;
  };

  public static function variantTitle(entry:ExampleEntry):String return entry.title;
}
