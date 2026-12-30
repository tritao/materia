package app.extensions;

import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.plugins.PluginManifest;
import std.Exception;
import std.json.Json;
import std.json.JsonValue;
import std.toml.TomlTable;
import std.toml.TomlValue;

/** Declarative command exposed by a runtime `.hx` editor extension. */
struct SourceEditorCommandSpec {
  public final id:String;
  public final label:String;
  public final handler:String;
}

/** Declarative dock panel exposed by a runtime `.hx` editor extension. */
struct SourceEditorPanelSpec {
  public final id:String;
  public final title:String;
  public final handler:String;
  public final defaultRegion:Null<DockRegion>;
  public final menuOrder:Int;
}

/** Declarative workbench descriptor exposed by a runtime `.hx` editor extension. */
struct SourceEditorWorkbenchSpec {
  public final id:String;
  public final title:String;
  public final domain:WorkbenchDomain;
  public final description:String;
  public final defaultEnabled:Bool;
}

/** Typed UI node returned by a runtime desktop extension's panel render function. */
enum EditorPanelItem {
  Text(text:String);
  Row(label:String, value:String);
  Button(label:String, command:Null<String>, handler:Null<String>);
}

/**
 * Single source of truth for desktop editor extension declarations (`plugin.toml` sections or optional
 * `.hx` exports) and typed `EditorPanelItem` panel view schemas.
 */
class SourceEditorUiSchema {
  /** Virtual module path for the typed `materia.EditorUi` declaration and panel builder DSL. */
  public static final UI_DSL_PATH = "materia/EditorUi.hx";

  /**
   * Typed virtual Haxeon module (`materia.EditorUi`) injected into desktop editor plugins.
   * Uses the exact field names decoded by `SourceEditorUiSchema.decode*`.
   */
  public static final UI_DSL_SOURCE = [
    "package materia;",
    "import std.Int64;",
    "import std.json.Json;",
    "import std.json.JsonField;",
    "import std.json.JsonObject;",
    "import std.json.JsonValue;",
    "class PanelBuilder {",
    "  final items:Array<JsonValue> = [];",
    "  public function new() {}",
    "  public function text(value:String):PanelBuilder {",
    "    items.push(JsonValue.Object(JsonObject.of([JsonField(\"type\", JsonValue.Text(\"text\")), JsonField(\"text\", JsonValue.Text(value))])));",
    "    return this;",
    "  }",
    "  public function row(label:String, value:String):PanelBuilder {",
    "    items.push(JsonValue.Object(JsonObject.of([JsonField(\"type\", JsonValue.Text(\"row\")), JsonField(\"label\", JsonValue.Text(label)), JsonField(\"value\", JsonValue.Text(value))])));",
    "    return this;",
    "  }",
    "  public function button(label:String, ?command:String, ?handler:String):PanelBuilder {",
    "    final fields:Array<JsonField> = [JsonField(\"type\", JsonValue.Text(\"button\")), JsonField(\"label\", JsonValue.Text(label))];",
    "    if (command != null) fields.push(JsonField(\"command\", JsonValue.Text(command)));",
    "    if (handler != null) fields.push(JsonField(\"handler\", JsonValue.Text(handler)));",
    "    items.push(JsonValue.Object(JsonObject.of(fields)));",
    "    return this;",
    "  }",
    "  public function build():String return Json.print(JsonValue.List(items));",
    "}",
    "class EditorUi {",
    "  public static function panelBuilder():PanelBuilder return PanelBuilder();",
    "  public static function workbench(id:String, title:String, domain:String = \"all\", description:String = \"\", defaultEnabled:Bool = true):String {",
    "    return Json.print(JsonValue.Object(JsonObject.of([",
    "      JsonField(\"id\", JsonValue.Text(id)),",
    "      JsonField(\"title\", JsonValue.Text(title)),",
    "      JsonField(\"domain\", JsonValue.Text(domain)),",
    "      JsonField(\"description\", JsonValue.Text(description)),",
    "      JsonField(\"defaultEnabled\", JsonValue.Bool(defaultEnabled))",
    "    ])));",
    "  }",
    "  public static function command(id:String, label:String, ?handler:String):JsonValue {",
    "    return JsonValue.Object(JsonObject.of([",
    "      JsonField(\"id\", JsonValue.Text(id)),",
    "      JsonField(\"label\", JsonValue.Text(label)),",
    "      JsonField(\"handler\", JsonValue.Text(handler ?? id))",
    "    ]));",
    "  }",
    "  public static function commands(list:Array<JsonValue>):String return Json.print(JsonValue.List(list));",
    "  public static function panel(id:String, title:String, handler:String = \"renderPanel\", region:String = \"\", menuOrder:Int = 100):JsonValue {",
    "    return JsonValue.Object(JsonObject.of([",
    "      JsonField(\"id\", JsonValue.Text(id)),",
    "      JsonField(\"title\", JsonValue.Text(title)),",
    "      JsonField(\"handler\", JsonValue.Text(handler)),",
    "      JsonField(\"region\", JsonValue.Text(region)),",
    "      JsonField(\"menuOrder\", JsonValue.Integer(Int64.ofInt(menuOrder)))",
    "    ]));",
    "  }",
    "  public static function panels(list:Array<JsonValue>):String return Json.print(JsonValue.List(list));",
    "}",
  ].join("\n") + "\n";

  /** Reads optional `contributeTo` workbench target from `manifest`'s already-parsed TOML table. */
  public static function readContributeTargetFromManifest(manifest:PluginManifest):Null<String> {
    final raw = manifest.hostString("contributeTo");
    return raw != null && !raw.trim().isEmpty() ? raw.trim() : null;
  }

  /** Reads declarative `[[commands]]` from `manifest`'s already-parsed TOML table. */
  public static function readCommandsFromManifest(manifest:PluginManifest):Array<SourceEditorCommandSpec> {
    final raw = manifest.hostArray("commands");
    if (raw == null) return [];
    final specs:Array<SourceEditorCommandSpec> = [];
    for (entry in raw) {
      if (entry is Table(tbl)) {
        final id = (tbl.string("id") ?? tbl.string("name") ?? "").trim();
        if (id.isEmpty()) continue;
        final label = tbl.string("label") ?? id;
        final handler = tbl.string("handler") ?? tbl.string("function") ?? id;
        specs.push(SourceEditorCommandSpec(id, label, handler));
      }
    }
    return specs;
  }

  /** Reads declarative `[[panels]]` from `manifest`'s already-parsed TOML table. */
  public static function readPanelsFromManifest(manifest:PluginManifest):Array<SourceEditorPanelSpec> {
    final raw = manifest.hostArray("panels");
    if (raw == null) return [];
    final specs:Array<SourceEditorPanelSpec> = [];
    for (entry in raw) {
      if (entry is Table(tbl)) {
        final id = (tbl.string("id") ?? "").trim();
        if (id.isEmpty()) continue;
        final title = tbl.string("title") ?? id;
        final handler = tbl.string("handler") ?? tbl.string("function") ?? "renderPanel";
        final region = parseRegion(tbl.string("region") ?? "");
        final menuOrder = tbl.int("menuOrder") ?? 100;
        specs.push(SourceEditorPanelSpec(id, title, handler, region, menuOrder));
      }
    }
    return specs;
  }

  /** Reads an optional `[workbench]` table from `manifest`'s already-parsed TOML table. */
  public static function readWorkbenchFromManifest(manifest:PluginManifest, fallbackId:String,
      fallbackDisplayName:String):Null<SourceEditorWorkbenchSpec> {
    final tbl = manifest.hostTable("workbench");
    if (tbl == null) return null;
    return workbenchFromTable(tbl, fallbackId, fallbackDisplayName);
  }

  /** Decodes a plugin's panel render JSON payload (or plain text) into typed `EditorPanelItem` nodes. */
  public static function decodePanelItems(raw:String):Array<EditorPanelItem> {
    final trimmed = raw.trim();
    if (trimmed.isEmpty()) return [];
    final parsed = switch Json.parse(trimmed) {
      case Ok(value): value;
      case Err(_): return [EditorPanelItem.Text(raw)];
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      case Object(obj): obj.array("items") ?? [parsed];
      default: return [EditorPanelItem.Text(raw)];
    };
    final out:Array<EditorPanelItem> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) {
        final txt = item.asText();
        if (txt != null) out.push(EditorPanelItem.Text(txt));
        continue;
      }
      final kind = (obj.string("type") ?? "text").trim().toLowerCase();
      switch kind {
        case "row":
          out.push(EditorPanelItem.Row(obj.string("label") ?? "", obj.string("value") ?? ""));
        case "button":
          out.push(EditorPanelItem.Button(obj.string("label") ?? "Run", obj.string("command"), obj.string("handler")));
        default:
          out.push(EditorPanelItem.Text(obj.string("text") ?? ""));
      }
    }
    return out;
  }

  /** Decodes optional dynamic `commands()` JSON exported by a `.hx` plugin. */
  public static function decodeCommandsJson(raw:Null<String>):Null<Array<SourceEditorCommandSpec>> {
    if (raw == null || raw.trim().isEmpty()) return null;
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension commands JSON: $error');
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      default: throw Exception("Editor extension commands() must return a JSON array");
    };
    final specs:Array<SourceEditorCommandSpec> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) continue;
      final id = (obj.string("id") ?? obj.string("name") ?? "").trim();
      if (id.isEmpty()) continue;
      specs.push(SourceEditorCommandSpec(id, obj.string("label") ?? id, obj.string("handler") ?? id));
    }
    return specs;
  }

  /** Decodes optional dynamic `panels()` JSON exported by a `.hx` plugin. */
  public static function decodePanelsJson(raw:Null<String>):Null<Array<SourceEditorPanelSpec>> {
    if (raw == null || raw.trim().isEmpty()) return null;
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension panels JSON: $error');
    };
    final items:Array<JsonValue> = switch parsed {
      case List(values): values;
      default: throw Exception("Editor extension panels() must return a JSON array");
    };
    final specs:Array<SourceEditorPanelSpec> = [];
    for (item in items) {
      final obj = item.asObject();
      if (obj == null) continue;
      final id = (obj.string("id") ?? "").trim();
      if (id.isEmpty()) continue;
      specs.push(SourceEditorPanelSpec(id, obj.string("title") ?? id, obj.string("handler") ?? "renderPanel",
        parseRegion(obj.string("region") ?? ""), obj.int("menuOrder") ?? 100));
    }
    return specs;
  }

  /** Decodes optional dynamic `workbench()` JSON exported by a `.hx` plugin. */
  public static function decodeWorkbenchJson(raw:Null<String>, fallbackId:String,
      fallbackDisplayName:String):Null<SourceEditorWorkbenchSpec> {
    if (raw == null || raw.trim().isEmpty()) return null;
    final parsed = switch Json.parse(raw) {
      case Ok(value): value;
      case Err(error): throw Exception('Invalid editor extension workbench JSON: $error');
    };
    final obj = parsed.asObject();
    if (obj == null) throw Exception("Editor extension workbench() must return a JSON object");
    final id = (obj.string("id") ?? fallbackId).trim();
    if (id.isEmpty()) throw Exception("Editor extension workbench requires a non-empty id");
    final defaultTitle = fallbackDisplayName.isEmpty() ? id : fallbackDisplayName;
    return SourceEditorWorkbenchSpec(id, obj.string("title") ?? defaultTitle,
      parseDomain(obj.string("domain") ?? "all"),
      obj.string("description") ?? "", obj.bool("defaultEnabled") ?? true);
  }

  static function workbenchFromTable(tbl:TomlTable, fallbackId:String,
      fallbackDisplayName:String):SourceEditorWorkbenchSpec {
    final id = (tbl.string("id") ?? fallbackId).trim();
    if (id.isEmpty()) throw Exception("Editor extension [workbench] requires a non-empty id");
    final defaultTitle = fallbackDisplayName.isEmpty() ? id : fallbackDisplayName;
    return SourceEditorWorkbenchSpec(id, tbl.string("title") ?? defaultTitle,
      parseDomain(tbl.string("domain") ?? "all"), tbl.string("description") ?? "", tbl.bool("defaultEnabled") ?? true);
  }

  static function parseRegion(value:String):Null<DockRegion> {
    return switch value.trim().toLowerCase() {
      case "left": DockRegion.Left;
      case "right": DockRegion.Right;
      case "bottom": DockRegion.Bottom;
      default: null;
    };
  }

  static function parseDomain(value:String):WorkbenchDomain {
    return switch value.trim().toLowerCase() {
      case "cad": WorkbenchDomain.Cad;
      case "sketch": WorkbenchDomain.Sketch;
      case "assembly": WorkbenchDomain.Assembly;
      case "machining": WorkbenchDomain.Machining;
      case "architecture": WorkbenchDomain.Architecture;
      case "simulation": WorkbenchDomain.Simulation;
      case "", "all": WorkbenchDomain.All;
      default: WorkbenchDomain.custom(value.trim());
    };
  }
}
