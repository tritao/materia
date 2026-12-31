package app.extensions;

import app.core.workbench.WorkbenchContribution.DockRegion;
import app.core.workbench.WorkbenchDescriptor.WorkbenchDomain;
import haxeon.plugins.PluginManifest;
import std.Exception;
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

/** Desktop editor declarations loaded from `plugin.toml` (or `haxeon.toml [plugin]`). */
class SourceEditorUiSchema {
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
