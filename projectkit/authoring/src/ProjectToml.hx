package projectkit.authoring;

import projectkit.authoring.ProjectModel.ProjectEntry;
import projectkit.authoring.ProjectModel.ProjectUiExtension;
import projectkit.authoring.ProjectModel.ProjectVariant;
import std.toml.Toml;
import std.toml.TomlTable;

/** Compatibility boundary for the existing Haxeon CAD preview manifest. */
class ProjectToml {
  static function text(table:TomlTable, key:String):Result<String, String> {
    final value = table.string(key);
    if (value == null || value.trim() == "") return Err('Expected non-empty text for "$key"');
    return Ok(value);
  }

  static function strings(table:TomlTable, key:String):Result<Array<String>, String> {
    if (!table.has(key)) return Ok([]);
    final values = table.array(key);
    if (values == null) return Err('Expected a list for "$key"');
    final result:Array<String> = [];
    for (value in values) {
      final item = value.asString();
      if (item == null || item.trim() == "") return Err('Invalid item in "$key"');
      result.push(item);
    }
    return Ok(result);
  }

  static function entry(id:String, data:TomlTable):Result<ProjectEntry, String> {
    if (data.string("kind") != "cad-preview") return Err("Expected cad-preview");
    final module = try text(data, "module");
    final method = try text(data, "function");
    for (key in ["documentInput", "reconcilesSavedRecipe"])
      if (data.has(key) && data.bool(key) == null) return Err("Expected boolean for " + key);
    final input = data.bool("documentInput") == true;
    final reconcile = data.bool("reconcilesSavedRecipe") == true;
    final cache = data.table("cache");
    if (cache == null && data.has("cache")) return Err("Expected a cache table");
    final inputs = cache == null ? null : try strings(cache, "inputs");
    return Ok({
      id: id,
      module: module,
      method: method,
      cacheInputs: inputs,
      documentInput: input,
      reconcilesSavedRecipe: reconcile
    });
  }

  public static function parse(source:String):Result<ProjectModel, String> {
    return decode(try Toml.parse(source).mapErr(e -> '$e'));
  }

  public static function decode(table:TomlTable):Result<ProjectModel, String> {
    if (table.string("format") != "materia.project" || table.int("version") != 1)
      return Err("Expected materia.project version 1");
    if (table.has("documents") || table.has("root")) return Err("Document links require a .project.hxd manifest");
    if (table.has("jobs")) return Err("Use variants instead of jobs");
    final name = try text(table, "name");
    final build = table.table("build");
    if (build == null || build.string("system") != "haxeon") return Err("Expected build.system haxeon");
    final manifest = try text(build, "manifest");
    final entries = table.table("entrypoints");
    if (entries == null) return Err("Missing entrypoints");
    final defaultEntry = try text(table, "defaultEntrypoint");
    final points:Array<ProjectEntry> = [];
    for (field in entries) {
      final data = field.value.asTable();
      if (data == null) return Err("Expected entrypoint table " + field.name);
      points.push(try entry(field.name, data).mapErr(e -> field.name + ": " + e));
    }
    final variants:Array<ProjectVariant> = [];
    final items = table.array("variants");
    if (table.has("variants") && (items == null || items.length == 0)) return Err("Expected a non-empty variants list");
    if (items != null) for (value in items) {
      final item = value.asTable();
      if (item == null) return Err("Expected variant table");
      final id = try text(item, "id");
      final point = try text(item, "entrypoint");
      final kind = try text(item, "kind");
      variants.push({
        id: id,
        label: try text(item, "label"),
        summary: try text(item, "summary"),
        entrypoint: point,
        kind: kind == "demo" ? "configuration" : kind
      });
    }
    final selected = table.has("defaultVariant") ? try text(table, "defaultVariant") : null;
    var extension:Null<ProjectUiExtension> = null;
    if (table.has("uiExtension")) {
      final ui = table.table("uiExtension");
      if (ui == null) return Err("Expected uiExtension table");
      extension = {
        kind: try text(ui, "kind"),
        protocol: try text(ui, "protocol"),
        manifest: try text(ui, "manifest"),
        command: try text(ui, "command")
      };
    }
    final motions = table.has("robotMotions") ? try text(table, "robotMotions") : null;
    return ProjectModel.generator(name, {
      manifest: manifest, defaultEntrypoint: defaultEntry, entrypoints: points, defaultVariant: selected,
      variants: variants, dynamicParts: try strings(table, "dynamicParts"), robotMotions: motions,
      uiExtension: extension
    });
  }
}
