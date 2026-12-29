package aec.web;

import aec.web.AecWebJson.okJson;
import materia.arch.Plan;
import std.bytes.Bytes;
import std.document.Document;
import std.document.ImportResolver;
import std.expression.Context;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.HxonAssist;
import std.schema.HxonAssist.HxonCodeBlock;
import std.schema.HxonAssist.HxonCompletionItem;
import std.schema.HxonAssist.HxonCompletionKind;
import std.schema.HxonAssist.HxonDiagnosticSeverity;
import std.schema.HxonAssist.HxonScan;
import std.schema.Schema;

/**
 * HXON language intelligence (`std.schema.HxonAssist`) for the in-browser editor.
 */
internal class AecWebAssist {
  /**
   * Pure-data HXON language intelligence powered by `std.schema.HxonAssist` against `materia.arch.Plan.schema()`.
   *
   * Coordinates (`line`, `column`) are **1-based** (1-based line number, 1-based Unicode code-point column),
   * matching `HxonAssist.offsetAt`, `HxonDiagnostic`, and `HxonCodeBlock`.
   */
  public static function assist(presetId:String, source:String, line:Int = 1, column:Int = 1):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final resolver = AecBuildingCatalog.importResolver();
    final schema = buildingSchema();
    final clampedLine = line < 1 ? 1 : line;
    final clampedColumn = column < 1 ? 1 : column;
    final offset = HxonAssist.offsetAt(source, clampedLine, clampedColumn);

    // 1. Diagnostics (parse, schema, units, bounds, unresolved #id references).
    final rawDiags = HxonAssist.diagnose(source, schema, resolver, sourcePath, buildingExpressionContext());
    final diagnosticsJson:Array<JsonValue> =
      [for (d in rawDiags) Object(JsonObject.of([JsonField("line", Integer(d.line)),
      JsonField("column", Integer(d.column)),
      JsonField("endLine", Integer(d.endLine)),
      JsonField("endColumn", Integer(d.endColumn)),
      JsonField("severity", Text(switch d.severity {
        case HxonDiagnosticSeverity.Error: "error";
        case HxonDiagnosticSeverity.Warning: "warning";
      })),
        JsonField("message", Text(d.message))]))];

    // 2. Schema-aware completions filtered by any partial token prefix at the cursor.
    final scan = HxonAssist.scan(source);
    final rawCompletions = HxonAssist.complete(source, offset, schema, resolver, sourcePath);
    final filteredCompletions = filterAndSortCompletions(rawCompletions, scan, offset);
    final completionsJson:Array<JsonValue> = [for (item in filteredCompletions) Object(JsonObject.of([
      JsonField("label", Text(item.label)),
      JsonField("kind", Text(completionKindName(item.kind))),
      JsonField("detail", item.detail == null ? Null : Text(item.detail)),
      JsonField("insertText", Text(item.insertText)),
      JsonField("doc", item.doc == null ? Null : Text(item.doc)),
      JsonField("replaceStart", Integer(item.replaceStart)),
      JsonField("replaceEnd", Integer(item.replaceEnd))
    ]))];

    // 3. Hover documentation at cursor (with fault-tolerant fallback for incomplete drafts).
    final hoverJson = resolveHoverJson(source, offset, scan, schema, resolver, sourcePath);

    // 4. Main-file `#id` symbol outline + innermost / referenced symbol at cursor.
    final allBlocks = HxonAssist.blocks(source, resolver, sourcePath, false);
    final symbolsJson:Array<JsonValue> = [];
    for (block in allBlocks) {
      final id = block.id;
      if (id == null || id == "") continue;
      final label = block.labels.length > 0 ? block.labels[0] : "";
      symbolsJson.push(Object(JsonObject.of([
        JsonField("id", Text(id)),
        JsonField("kind", Text(block.kind)),
        JsonField("label", Text(label)),
        JsonField("line", Integer(block.line)),
        JsonField("endLine", Integer(block.endLine)),
        JsonField("depth", Integer(block.depth))
      ])));
    }
    final symbolAtCursorJson = resolveSymbolAtCursorJson(source, offset, clampedLine, allBlocks, resolver, sourcePath);

    return okJson([
      JsonField("line", Integer(clampedLine)),
      JsonField("column", Integer(clampedColumn)),
      JsonField("offset", Integer(offset)),
      JsonField("diagnostics", List(diagnosticsJson)),
      JsonField("completions", List(completionsJson)),
      JsonField("hover", hoverJson),
      JsonField("symbolAtCursor", symbolAtCursorJson),
      JsonField("symbols", List(symbolsJson))
    ]);
  }

  static function buildingSchema():Null<Schema> {
    return switch Plan.schema() {
      case Ok(s): s;
      case Err(_): null;
    };
  }

  static function buildingExpressionContext():Context {
    final ctx = Context();
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("deg", {factor: 1.0, dimension: "angle"});
    ctx.units.set("rad", {factor: 180.0 / Math.PI, dimension: "angle"});
    return ctx;
  }

  static function completionKindName(kind:HxonCompletionKind):String {
    return switch kind {
      case HxonCompletionKind.Block: "block";
      case HxonCompletionKind.Field: "field";
      case HxonCompletionKind.Value: "value";
      case HxonCompletionKind.Reference: "reference";
    };
  }

  static function filterAndSortCompletions(items:Array<HxonCompletionItem>, scan:HxonScan,
      offset:Int):Array<HxonCompletionItem> {
    if (items.length == 0) return items;
    final cursor = scan.at(offset);
    final token = cursor.token;
    var filtered = items;
    if (token != null) {
      final rawBytes = Bytes.ofString(token.text);
      final prefixLen = (offset - token.start).max(0).min(rawBytes.length);
      final rawPrefix = rawBytes.getString(0, prefixLen);
      final prefix = rawPrefix.toLowerCase();
      final unquoted = prefix.removePrefix("\"");
      if (unquoted != "") {
        final narrowed = items.filter(item -> {
          final l = item.label.toLowerCase();
          final ins = item.insertText.toLowerCase();
          return l.startsWith(prefix) || l.startsWith(unquoted) || ins.startsWith(prefix)
            || ins.startsWith(unquoted);
        });
        if (narrowed.length > 0) filtered = narrowed;
      }
    }
    final sorted = filtered.copy();
    sorted.sort((a, b) -> {
      final aReq = a.kind == HxonCompletionKind.Field && a.detail != null && a.detail.contains("required");
      final bReq = b.kind == HxonCompletionKind.Field && b.detail != null && b.detail.contains("required");
      if (aReq != bReq) return aReq ? -1 : 1;
      return std.Comparison.compare(a.label, b.label);
    });
    return sorted;
  }

  static function resolveHoverJson(source:String, offset:Int, scan:HxonScan, schema:Null<Schema>,
      resolver:ImportResolver, sourcePath:String):JsonValue {
    final direct = HxonAssist.hover(source, offset, schema, resolver, sourcePath);
    if (direct != null) {
      return Object(JsonObject.of([
        JsonField("title", Text(direct.title)),
        JsonField("detail", direct.detail == null ? Null : Text(direct.detail)),
        JsonField("doc", Text(direct.doc))
      ]));
    }
    if (schema == null) return Null;
    var cursor = scan.at(offset);
    if (cursor.token == null) {
      final bytes = Bytes.ofString(source);
      if (offset < bytes.length && HxonScan.wordCharacter(bytes.get(offset))) {
        cursor = scan.at(offset + 1);
      }
    }
    return switch cursor.place {
      case Value(kind, name) if (kind != null && name != null):
        final rule = schema.fieldRule(kind, name);
        if (rule == null) Null else Object(JsonObject.of([
          JsonField("title", Text('$kind.$name')),
          JsonField("detail", Text(HxonAssist.fieldDetail(rule))),
          JsonField("doc", Text(HxonAssist.ruleText(schema, kind, name) ?? HxonAssist.fieldDetail(rule)))
        ]));
      case Item(frame) if (frame.kind != null && cursor.token != null && cursor.token.type == Word):
        final kind = frame.kind;
        final name = cursor.token.text;
        final rule = kind == null ? null : schema.fieldRule(kind, name);
        if (rule == null || kind == null) Null else Object(JsonObject.of([
          JsonField("title", Text('$kind.$name')),
          JsonField("detail", Text(HxonAssist.fieldDetail(rule))),
          JsonField("doc", Text(HxonAssist.ruleText(schema, kind, name) ?? HxonAssist.fieldDetail(rule)))
        ]));
      default:
        Null;
    };
  }

  static function resolveSymbolAtCursorJson(source:String, offset:Int, line:Int, blocks:Array<HxonCodeBlock>,
      resolver:ImportResolver, sourcePath:String):JsonValue {
    final parsed:Null<Document> = switch Document.parseWithImports(source, resolver, sourcePath) {
      case Ok(d): d;
      case Err(_): switch Document.parse(source) {
          case Ok(d): d;
          case Err(_): null;
        };
    };
    if (parsed != null && parsed.files.length > 0) {
      final identity = HxonAssist.identityAt(parsed, parsed.files[0], offset);
      if (identity != null) {
        final target = parsed.byId(identity.id);
        if (target != null) {
          final label = target.labels.length > 0 ? target.labels[0] : "";
          return Object(JsonObject.of([
            JsonField("id", Text(identity.id)),
            JsonField("kind", Text(target.kind)),
            JsonField("label", Text(label)),
            JsonField("line", Integer(target.range().from().line))
          ]));
        }
      }
    }

    var best:Null<HxonCodeBlock> = null;
    for (block in blocks) {
      final id = block.id;
      if (id == null || id == "") continue;
      if (HxonAssist.touches(offset, block.start, block.end)) {
        if (best == null || block.depth >= best.depth) best = block;
      }
    }
    if (best == null) {
      for (block in blocks) {
        final id = block.id;
        if (id == null || id == "") continue;
        if (block.line <= line && line <= block.endLine) {
          if (best == null || block.depth >= best.depth) best = block;
        }
      }
    }
    final bestBlock = best;
    final bestId = bestBlock?.id;
    if (bestBlock == null || bestId == null) return Null;
    final label = bestBlock.labels.length > 0 ? bestBlock.labels[0] : "";
    return Object(JsonObject.of([
      JsonField("id", Text(bestId)),
      JsonField("kind", Text(bestBlock.kind)),
      JsonField("label", Text(label)),
      JsonField("line", Integer(bestBlock.line))
    ]));
  }
}
