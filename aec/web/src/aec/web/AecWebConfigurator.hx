package aec.web;

import archkit.DrawingSet;
import archkit.Plan;
import archkit.SheetExport;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import codes.pt.ServiceRules;
import deliverykit.BuildingBudget;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import framingkit.ConnectionAudit;
import framingkit.ManufacturingAudit;
import framingkit.authoring.FramingPipeline;
import std.bytes.Bytes;
import std.document.Document;
import std.encoding.Base64;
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
import std.text.StringBuilder;

/**
 * Pure-data AEC browser configurator & engineering evaluator.
 *
 * Evaluates any of the 5 canonical buildings or custom live-edited HXON source entirely in memory:
 *   HXON + embedded kit imports -> Plan -> ResolvedFraming -> ServiceRoutes & Clashes ->
 *   3D Scene JSON + 2D Floor/Roof Plan SVGs + PT Codes + BuildingBudget.
 */
class AecWebConfigurator {
  public static function listPresets():JsonValue {
    final items:Array<JsonValue> = [];
    for (p in AecBuildingCatalog.all()) {
      items.push(Object(JsonObject.of([
        new JsonField("id", Text(p.id)),
        new JsonField("name", Text(p.name)),
        new JsonField("category", Text(p.category)),
        new JsonField("summary", Text(p.summary)),
        new JsonField("sourcePath", Text(p.sourcePath))
      ])));
    }
    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("count", Integer(items.length)),
      new JsonField("presets", List(items))
    ]));
  }

  public static function evaluatePreset(presetId:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    if (preset == null) return errorJson('Unknown building preset "$presetId"');
    return evaluateSource(preset.id, preset.source);
  }

  public static function evaluateSource(presetId:String, source:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final category = preset != null ? preset.category : "Custom AEC";

    final plan = switch FramingPipeline.loadWithImports(source, AecBuildingCatalog.importResolver(), sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson('HXON parse/validation failed: $e');
    };
    final pipe = switch FramingPipeline.run(plan) {
      case Ok(r): r;
      case Err(e): return errorJson('Framing/MEP pipeline failed: $e');
    };
    final budget = switch BuildingBudget.compute(pipe.plan) {
      case Ok(b): b;
      case Err(e): return errorJson('BuildingBudget failed: $e');
    };

    final building = pipe.plan.building;
    final residential = BuildingBudget.isResidential(building);

    // Portuguese compliance rules: full RGEU + Access + RTIEBT + ITED for dwellings,
    // RTIEBT/ITED service checks for non-residential buildings (e.g. Warehouse 500).
    final codeResults = switch (residential ? RuleResult.all(pipe.plan) : ServiceRules.check(pipe.plan)) {
      case Ok(r): r;
      case Err(e): return errorJson('codes-pt evaluation failed: $e');
    };

    // 2D Floor Plans & Roof Plan SVGs rendered directly in Wasm-GC via DrawingSet + SheetSvg.
    final drawingsJson = switch renderDrawings(pipe.plan) {
      case Ok(list): list;
      case Err(e): return errorJson('2D drawing generation failed: $e');
    };

    final mfg = ManufacturingAudit.resolve(pipe.framing);
    final connAudit = new ConnectionAudit(pipe.framing);
    final scene = AecWebSceneBuilder.build(pipe.plan, pipe.framing, pipe.routes);

    var wallCount = 0;
    var openingCount = 0;
    var roomCount = 0;
    final storeysJson:Array<JsonValue> = [];
    for (s in building.storeys) {
      wallCount += s.walls.length;
      roomCount += s.spaces.length + s.polygons.length;
      for (w in s.walls) openingCount += w.openings.length;
      storeysJson.push(Object(JsonObject.of([
        new JsonField("id", Text(s.id)),
        new JsonField("label", Text(s.label)),
        new JsonField("elevation", Integer(s.elevation)),
        new JsonField("height", Integer(s.height)),
        new JsonField("clearHeight", Integer(s.clearHeight)),
        new JsonField("areaM2", Number(round2(s.areaM2()))),
        new JsonField("roomCount", Integer(s.spaces.length + s.polygons.length))
      ])));
    }

    final controls = extractQuickControls(pipe.plan);

    // Framing host breakdown
    var wallHosts = 0;
    var floorHosts = 0;
    var roofHosts = 0;
    for (h in pipe.framing.hosts()) {
      if (h.isWall()) wallHosts++;
      else if (h.isFloor()) floorHosts++;
      else if (h.isRoof()) roofHosts++;
    }

    // Clashes
    final clashItems:Array<JsonValue> = [for (c in pipe.clashes) Object(JsonObject.of([
      new JsonField("run", Text(c.run)),
      new JsonField("segment", Integer(c.segment)),
      new JsonField("other", Text(c.other)),
      new JsonField("overlapMm", Number(round2(c.overlap)))
    ]))];

    // PT codes summary
    var passCount = 0;
    var failCount = 0;
    var reviewCount = 0;
    final codeItems:Array<JsonValue> = [];
    for (r in codeResults) {
      switch r.status {
        case RuleStatus.Pass: passCount++;
        case RuleStatus.Fail: failCount++;
        case RuleStatus.Review: reviewCount++;
      }
      codeItems.push(Object(JsonObject.of([
        new JsonField("rule", Text(r.rule)),
        new JsonField("subject", Text(r.subject)),
        new JsonField("found", Text(r.found)),
        new JsonField("required", Text(r.required)),
        new JsonField("status", Text(r.status)),
        new JsonField("law", Text(r.law.title)),
        new JsonField("edition", Text(r.law.edition)),
        new JsonField("article", Text(r.article))
      ])));
    }

    // Budget categories & line items
    final catItems:Array<JsonValue> = [for (c in budget.byCategory) Object(JsonObject.of([
      new JsonField("category", Text(c.category.rawValue)),
      new JsonField("title", Text(c.title)),
      new JsonField("lineCount", Integer(c.lineCount)),
      new JsonField("materialsExVat", Number(round2(c.materialsExVat))),
      new JsonField("labourExVat", Number(round2(c.labourExVat))),
      new JsonField("totalExVat", Number(round2(c.totalExVat))),
      new JsonField("totalIncVat", Number(round2(c.totalIncVat)))
    ]))];

    final lineItems:Array<JsonValue> = [for (l in budget.lines) Object(JsonObject.of([
      new JsonField("category", Text(l.category.rawValue)),
      new JsonField("id", Text(l.id)),
      new JsonField("label", Text(l.label)),
      new JsonField("unit", Text(l.unit)),
      new JsonField("netQuantity", Number(round2(l.netQuantity))),
      new JsonField("orderedQuantity", Number(round2(l.orderedQuantity))),
      new JsonField("wastePercent", Number(round1(l.wastePercent))),
      new JsonField("materialsIncVat", Number(round2(l.materialsIncVat))),
      new JsonField("labourIncVat", Number(round2(l.labourIncVat))),
      new JsonField("totalIncVat", Number(round2(l.totalIncVat)))
    ]))];

    final accountVerified = budget.account.verifyComplete().isOk();
    final unresolvedCount = budget.account.unresolved().length;
    final eurPerM2 = budget.floorAreaM2 > 0 ? budget.grandTotalIncVat / budget.floorAreaM2 : 0.0;

    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("presetId", Text(preset != null ? preset.id : "custom")),
      new JsonField("buildingId", Text(building.id)),
      new JsonField("label", Text(building.label)),
      new JsonField("category", Text(category)),
      new JsonField("isResidential", Bool(residential)),
      new JsonField("sourcePath", Text(sourcePath)),
      new JsonField("source", Text(source)),
      new JsonField("summary", Object(JsonObject.of([
        new JsonField("grossAreaM2", Number(round2(building.areaM2()))),
        new JsonField("usableAreaM2", Number(round2(pipe.plan.usableAreaM2()))),
        new JsonField("storeyCount", Integer(building.storeys.length)),
        new JsonField("roomCount", Integer(roomCount)),
        new JsonField("wallCount", Integer(wallCount)),
        new JsonField("openingCount", Integer(openingCount)),
        new JsonField("roofCount", Integer(building.roofs.length)),
        new JsonField("stairCount", Integer(building.stairs.length)),
        new JsonField("serviceSegmentCount", Integer(pipe.routes.segments.length))
      ]))),
      new JsonField("storeys", List(storeysJson)),
      new JsonField("quickControls", List(controls)),
      new JsonField("scene", scene),
      new JsonField("drawings", List(drawingsJson)),
      new JsonField("engineering", Object(JsonObject.of([
        new JsonField("framing", Object(JsonObject.of([
          new JsonField("totalMembers", Integer(mfg.totalMembers())),
          new JsonField("shopMembers", Integer(mfg.members)),
          new JsonField("roofMembers", Integer(mfg.roofMembers)),
          new JsonField("totalKg", Number(round2(mfg.totalKg()))),
          new JsonField("shopKg", Number(round2(mfg.kg))),
          new JsonField("roofKg", Number(round2(mfg.roofKg))),
          new JsonField("wallHosts", Integer(wallHosts)),
          new JsonField("floorHosts", Integer(floorHosts)),
          new JsonField("roofHosts", Integer(roofHosts)),
          new JsonField("cassetteHosts", Integer(pipe.framing.cassettes.length)),
          new JsonField("generalRoofHosts", Integer(pipe.framing.generalRoofs.length)),
          new JsonField("purlinRoofs", Integer(pipe.framing.purlins.length)),
          new JsonField("connectionErrors", Integer(connAudit.errors)),
          new JsonField("connectionWarnings", Integer(connAudit.reviews))
        ]))),
        new JsonField("clashes", Object(JsonObject.of([
          new JsonField("count", Integer(pipe.clashes.length)),
          new JsonField("items", List(clashItems))
        ]))),
        new JsonField("codesPt", Object(JsonObject.of([
          new JsonField("applicable", Bool(residential)),
          new JsonField("scope", Text(residential ? "residential" : "services")),
          new JsonField("passCount", Integer(passCount)),
          new JsonField("failCount", Integer(failCount)),
          new JsonField("reviewCount", Integer(reviewCount)),
          new JsonField("totalCount", Integer(codeResults.length)),
          new JsonField("items", List(codeItems))
        ]))),
        new JsonField("budget", Object(JsonObject.of([
          new JsonField("grandTotalExVat", Number(round2(budget.grandTotalExVat))),
          new JsonField("grandTotalIncVat", Number(round2(budget.grandTotalIncVat))),
          new JsonField("totalMaterialsIncVat", Number(round2(budget.totalMaterialsIncVat))),
          new JsonField("totalLabourIncVat", Number(round2(budget.totalLabourIncVat))),
          new JsonField("eurPerM2", Number(round2(eurPerM2))),
          new JsonField("hasRateSheet", Bool(budget.rateSheet != null)),
          new JsonField("teamTotalIncVat", Number(round2(budget.teamTotalIncVat()))),
          new JsonField("hiredTotalIncVat", Number(round2(budget.hiredTotalIncVat()))),
          new JsonField("account", Object(JsonObject.of([
            new JsonField("totalItems", Integer(budget.account.items.length)),
            new JsonField("unresolvedCount", Integer(unresolvedCount)),
            new JsonField("verified", Bool(accountVerified))
          ]))),
          new JsonField("quantities", Object(JsonObject.of([
            new JsonField("floorAreaM2", Number(round2(budget.floorAreaM2))),
            new JsonField("totalSteelKg", Number(round2(budget.totalSteelKg))),
            new JsonField("totalConcreteM3", Number(round2(budget.totalConcreteM3))),
            new JsonField("totalFloorFinishM2", Number(round2(budget.totalFloorFinishM2))),
            new JsonField("totalRoofAreaM2", Number(round2(budget.totalRoofAreaM2))),
            new JsonField("totalWallCladdingM2", Number(round2(budget.totalWallCladdingM2))),
            new JsonField("totalWallLiningM2", Number(round2(budget.totalWallLiningM2))),
            new JsonField("totalOpenings", Integer(budget.totalOpenings))
          ]))),
          new JsonField("categories", List(catItems)),
          new JsonField("lines", List(lineItems))
        ])))
      ])))
    ]));
  }

  /**
   * Apply one AST-preserving field edit to `source` and re-evaluate the building.
   * Preserves formatting, comments, and imports cleanly via `std.document.Document.setField`.
   */
  public static function setControl(presetId:String, source:String, blockId:String, fieldName:String,
      rawValue:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final doc = switch Document.parseWithImports(source, AecBuildingCatalog.importResolver(), sourcePath) {
      case Ok(d): d;
      case Err(problem): return errorJson('Cannot parse HXON: ${problem.describe(source)}');
    };
    final block = doc.byId(blockId);
    if (block == null) return errorJson('Block "#$blockId" not found in document');
    if (block.file != doc.files[0]) {
      return errorJson('Block "#$blockId" is defined in an imported kit; edit the HXON source directly');
    }
    final nextDoc = switch doc.setField(block, fieldName, rawValue.trim()) {
      case Ok(d): d;
      case Err(problem): return errorJson('Failed to edit #$blockId.$fieldName: ${problem.message}');
    };
    final updatedSource = nextDoc.files[0].text;
    return evaluateSource(presetId, updatedSource);
  }

  /**
   * Pure-data HXON language intelligence powered by `std.schema.HxonAssist` against `archkit.Plan.schema()`.
   *
   * Coordinates (`line`, `column`) are **1-based** (1-based line number, 1-based Unicode code-point column),
   * matching `HxonAssist.offsetAt`, `HxonDiagnostic`, and `HxonCodeBlock`.
   */
  public static function assist(presetId:String, source:String, line:Int = 1, column:Int = 1):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final resolver = AecBuildingCatalog.importResolver();
    final schema = buildingSchema();
    final clampedLine = line < 1 ? 1 : line;
    final clampedColumn = column < 1 ? 1 : column;
    final offset = HxonAssist.offsetAt(source, clampedLine, clampedColumn);

    // 1. Diagnostics (parse, schema, units, bounds, unresolved #id references).
    final rawDiags = HxonAssist.diagnose(source, schema, resolver, sourcePath, buildingExpressionContext());
    final diagnosticsJson:Array<JsonValue> =
      [for (d in rawDiags) Object(JsonObject.of([new JsonField("line", Integer(d.line)),
      new JsonField("column", Integer(d.column)),
      new JsonField("endLine", Integer(d.endLine)),
      new JsonField("endColumn", Integer(d.endColumn)),
      new JsonField("severity", Text(switch d.severity {
        case HxonDiagnosticSeverity.Error: "error";
        case HxonDiagnosticSeverity.Warning: "warning";
      })),
        new JsonField("message", Text(d.message))]))];

    // 2. Schema-aware completions filtered by any partial token prefix at the cursor.
    final scan = HxonAssist.scan(source);
    final rawCompletions = HxonAssist.complete(source, offset, schema, resolver, sourcePath);
    final filteredCompletions = filterAndSortCompletions(rawCompletions, scan, offset);
    final completionsJson:Array<JsonValue> = [for (item in filteredCompletions) Object(JsonObject.of([
      new JsonField("label", Text(item.label)),
      new JsonField("kind", Text(completionKindName(item.kind))),
      new JsonField("detail", item.detail == null ? Null : Text(item.detail)),
      new JsonField("insertText", Text(item.insertText)),
      new JsonField("doc", item.doc == null ? Null : Text(item.doc)),
      new JsonField("replaceStart", Integer(item.replaceStart)),
      new JsonField("replaceEnd", Integer(item.replaceEnd))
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
        new JsonField("id", Text(id)),
        new JsonField("kind", Text(block.kind)),
        new JsonField("label", Text(label)),
        new JsonField("line", Integer(block.line)),
        new JsonField("endLine", Integer(block.endLine)),
        new JsonField("depth", Integer(block.depth))
      ])));
    }
    final symbolAtCursorJson = resolveSymbolAtCursorJson(source, offset, clampedLine, allBlocks, resolver, sourcePath);

    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("line", Integer(clampedLine)),
      new JsonField("column", Integer(clampedColumn)),
      new JsonField("offset", Integer(offset)),
      new JsonField("diagnostics", List(diagnosticsJson)),
      new JsonField("completions", List(completionsJson)),
      new JsonField("hover", hoverJson),
      new JsonField("symbolAtCursor", symbolAtCursorJson),
      new JsonField("symbols", List(symbolsJson))
    ]));
  }

  /**
   * Compose one sheet from a preset or custom HXON source and export it as pure in-memory
   * AutoCAD R12 DXF (`"dxf"`), SVG (`"svg"`), or PDF/A-2b (`"pdf"`, base64-encoded).
   */
  public static function exportSheet(presetId:String, source:Null<String>, sheetId:Null<String>,
      sheetNumber:Null<String>, format:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final effectiveSource = if (source != null && source != "") source
      else if (preset != null) preset.source
      else null;
    if (effectiveSource == null) {
      return errorJson('exportSheet requires "source" or a valid "presetId"');
    }

    final fmt = format.trim().toLowerCase();
    if (fmt != "dxf" && fmt != "svg" && fmt != "pdf") {
      return errorJson('Unsupported exportSheet format "$format" (expected "dxf", "svg", or "pdf")');
    }

    final plan = switch FramingPipeline.loadWithImports(effectiveSource, AecBuildingCatalog.importResolver(),
      sourcePath) {
        case Ok(p): p;
        case Err(e): return errorJson('HXON parse/validation failed: $e');
      };
    final sheeted = if (plan.binding.value.sheet.length > 0) plan else switch DrawingSet.createDeliverySet(plan) {
      case Ok(s): s;
      case Err(e): return errorJson('Drawing set composition failed: $e');
    };

    final targetSheet = findTargetSheet(sheeted, sheetId, sheetNumber);
    if (targetSheet == null) {
      final wanted = sheetId != null && sheetId.trim() != "" ? '#${sheetId.trim()}'
        : (sheetNumber != null && sheetNumber.trim() != "" ? sheetNumber.trim() : "default");
      return errorJson('Sheet "$wanted" not found in drawing set');
    }

    final resolvedId = targetSheet.header.id ?? "";
    final resolvedNumber = targetSheet.number;
    final resolvedTitle = targetSheet.header.labels.length > 0 ? targetSheet.header.labels[0] : resolvedId;
    final slug = slugify(resolvedTitle);
    final stem = slug == "" ? sanitizeFilenamePart(resolvedNumber) : '${sanitizeFilenamePart(resolvedNumber)}-$slug';
    final ext = FramingPipeline.extension();

    return switch fmt {
      case "dxf":
        final dxf = switch SheetExport.dxfText(sheeted, resolvedId, ext) {
          case Ok(text): text;
          case Err(e): return errorJson('DXF export failed: $e');
        };
        exportSheetSuccess(fmt, resolvedId, resolvedNumber, resolvedTitle, '$stem.dxf', "application/dxf", "utf-8",
          dxf);
      case "svg":
        final composed = switch Sheets.compose(sheeted, resolvedId, null, ext) {
          case Ok(page): page;
          case Err(e): return errorJson('Sheet composition failed: $e');
        };
        final svg = switch SheetSvg.render(composed) {
          case Ok(text): text;
          case Err(e): return errorJson('SVG export failed: $e');
        };
        exportSheetSuccess(fmt, resolvedId, resolvedNumber, resolvedTitle, '$stem.svg', "image/svg+xml", "utf-8",
          svg);
      case "pdf":
        final composed = switch Sheets.compose(sheeted, resolvedId, null, ext) {
          case Ok(page): page;
          case Err(e): return errorJson('Sheet composition failed: $e');
        };
        final pdfBytes = switch SheetPdf.render([composed], resolvedTitle) {
          case Ok(bytes): bytes;
          case Err(e): return errorJson('PDF export failed: $e');
        };
        exportSheetSuccess("pdf", resolvedId, resolvedNumber, resolvedTitle, '$stem.pdf', "application/pdf",
          "base64", Base64.encode(pdfBytes));
      default:
        errorJson('Unsupported exportSheet format "$format" (expected "dxf", "svg", or "pdf")');
    };
  }

  static function exportSheetSuccess(format:String, sheetId:String, sheetNumber:String, sheetTitle:String,
      filename:String, mimeType:String, encoding:String, content:String):JsonValue {
    return Object(JsonObject.of([
      new JsonField("ok", Bool(true)),
      new JsonField("format", Text(format)),
      new JsonField("sheetId", Text(sheetId)),
      new JsonField("sheetNumber", Text(sheetNumber)),
      new JsonField("sheetTitle", Text(sheetTitle)),
      new JsonField("filename", Text(filename)),
      new JsonField("mimeType", Text(mimeType)),
      new JsonField("encoding", Text(encoding)),
      new JsonField("content", Text(content))
    ]));
  }

  static function findTargetSheet(sheeted:Plan, sheetId:Null<String>,
      sheetNumber:Null<String>):Null<archkit.BuildingInput.SheetInput> {
    final sheets = sheeted.binding.value.sheet;
    final cleanId = sheetId == null ? "" : sheetId.trim().removePrefix("#");
    if (cleanId != "") {
      for (s in sheets) {
        if ((s.header.id ?? "") == cleanId) return s;
      }
      return null;
    }
    final cleanNum = sheetNumber == null ? "" : sheetNumber.trim().toLowerCase();
    if (cleanNum != "") {
      for (s in sheets) {
        if (s.number.toLowerCase() == cleanNum) return s;
      }
      return null;
    }
    for (s in sheets) {
      if (s.viewport.exists(v -> !Sheets.isTable(sheeted, v.view))) return s;
    }
    return sheets.length > 0 ? sheets[0] : null;
  }

  static function buildingSchema():Null<Schema> {
    return switch Plan.schema() {
      case Ok(s): s;
      case Err(_): null;
    };
  }

  static function buildingExpressionContext():Context {
    final ctx = new Context();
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
      resolver:std.document.ImportResolver, sourcePath:String):JsonValue {
    final direct = HxonAssist.hover(source, offset, schema, resolver, sourcePath);
    if (direct != null) {
      return Object(JsonObject.of([
        new JsonField("title", Text(direct.title)),
        new JsonField("detail", direct.detail == null ? Null : Text(direct.detail)),
        new JsonField("doc", Text(direct.doc))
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
          new JsonField("title", Text('$kind.$name')),
          new JsonField("detail", Text(HxonAssist.fieldDetail(rule))),
          new JsonField("doc", Text(HxonAssist.ruleText(schema, kind, name) ?? HxonAssist.fieldDetail(rule)))
        ]));
      case Item(frame) if (frame.kind != null && cursor.token != null && cursor.token.type == Word):
        final kind = frame.kind;
        final name = cursor.token.text;
        final rule = kind == null ? null : schema.fieldRule(kind, name);
        if (rule == null || kind == null) Null else Object(JsonObject.of([
          new JsonField("title", Text('$kind.$name')),
          new JsonField("detail", Text(HxonAssist.fieldDetail(rule))),
          new JsonField("doc", Text(HxonAssist.ruleText(schema, kind, name) ?? HxonAssist.fieldDetail(rule)))
        ]));
      default:
        Null;
    };
  }

  static function resolveSymbolAtCursorJson(source:String, offset:Int, line:Int, blocks:Array<HxonCodeBlock>,
      resolver:std.document.ImportResolver, sourcePath:String):JsonValue {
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
            new JsonField("id", Text(identity.id)),
            new JsonField("kind", Text(target.kind)),
            new JsonField("label", Text(label)),
            new JsonField("line", Integer(target.range().from().line))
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
      new JsonField("id", Text(bestId)),
      new JsonField("kind", Text(bestBlock.kind)),
      new JsonField("label", Text(label)),
      new JsonField("line", Integer(bestBlock.line))
    ]));
  }

  static function slugify(text:String):String {
    final out = new StringBuilder();
    var lastDash = true;
    for (cp in text.toLowerCase().codePoints()) {
      final isAlnum = (cp >= "a".code && cp <= "z".code) || (cp >= "0".code && cp <= "9".code);
      if (isAlnum) {
        out.appendChar(cp);
        lastDash = false;
      } else if (!lastDash) {
        out.appendChar("-".code);
        lastDash = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("-")) result = result.substring(0, result.length - 1);
    return result;
  }

  static function sanitizeFilenamePart(text:String):String {
    final out = new StringBuilder();
    for (cp in text.trim().codePoints()) {
      final ok = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code) || cp == "-".code || cp == "_".code;
      out.appendChar(ok ? cp : "-".code);
    }
    final s = out.toString();
    return s == "" ? "sheet" : s;
  }

  static function renderDrawings(plan:Plan):Result<Array<JsonValue>, String> {
    final sheeted = plan.binding.value.sheet.length > 0 ? plan : try DrawingSet.createDeliverySet(plan);
    final out:Array<JsonValue> = [];
    for (sheetDef in sheeted.binding.value.sheet) {
      final id = sheetDef.header.id ?? "";
      if (id == "") continue;
      // Include per-storey Floor Plans, Roof Plan, Elevations, and Sections (skip bulky schedule tables).
      final isPlanOrOrtho = sheetDef.viewport.exists(v -> !Sheets.isTable(sheeted, v.view));
      if (!isPlanOrOrtho) continue;

      final kind = if (sheetDef.viewport.exists(v -> v.view == Sheets.roofPlanView)) "roof"
        else if (sheetDef.viewport.exists(v -> sheeted.levels.exists(l -> l.id == v.view))) "floor"
        else if (sheetDef.number.startsWith("A2")) "elevation"
        else "section";

      // Keep payload crisp: render Floor Plans & Roof Plan (plus Elevations & Sections!).
      if (kind != "floor" && kind != "roof" && kind != "elevation" && kind != "section") continue;

      final composed = try Sheets.compose(sheeted, id);
      final svg = try SheetSvg.render(composed);
      final scale = sheetDef.viewport.length > 0 ? sheetDef.viewport[0].scale : 100;
      out.push(Object(JsonObject.of([
        new JsonField("id", Text(id)),
        new JsonField("number", Text(sheetDef.number)),
        new JsonField("title", Text(sheetDef.header.labels[0])),
        new JsonField("kind", Text(kind)),
        new JsonField("paper", Text(sheetDef.paper)),
        new JsonField("scale", Integer(scale)),
        new JsonField("widthMm", Number(composed.width)),
        new JsonField("heightMm", Number(composed.height)),
        new JsonField("svg", Text(svg))
      ])));
    }
    return Ok(out);
  }

  /** Extract safe, literal-valued quick-edit controls from the main HXON source file. */
  static function extractQuickControls(plan:Plan):Array<JsonValue> {
    final out:Array<JsonValue> = [];
    final doc = plan.binding.document;
    final mainFile = doc.files[0];

    function tryAdd(blockId:String, label:String, fieldName:String, unit:String, minVal:Float, maxVal:Float,
        stepVal:Float):Void {
      final block = doc.byId(blockId);
      if (block == null || block.file != mainFile) return;
      final field = block.field(fieldName);
      if (field == null) return;
      final current:Null<Float> = switch field.expression {
        case Decimal(raw, _): switch Float.parse(raw) {
            case Ok(v): v;
            case Err(_): null;
          };
        default: null;
      };
      if (current == null || !current.isFinite()) return;
      out.push(Object(JsonObject.of([
        new JsonField("blockId", Text(blockId)),
        new JsonField("label", Text(label)),
        new JsonField("field", Text(fieldName)),
        new JsonField("unit", Text(unit)),
        new JsonField("value", Number(current)),
        new JsonField("min", Number(minVal)),
        new JsonField("max", Number(maxVal)),
        new JsonField("step", Number(stepVal))
      ])));
    }

    for (r in plan.building.roofs) {
      if (r.spec.form != "flat") {
        tryAdd(r.spec.id, '${r.spec.label} pitch', "pitch", "%", 10.0, 50.0, 1.0);
      }
      tryAdd(r.spec.id, '${r.spec.label} overhang', "overhang", "mm", 100.0, 800.0, 50.0);
    }
    for (l in plan.building.storeys) {
      tryAdd(l.id, '${l.label} storey height', "height", "mm", 2600.0, 7500.0, 100.0);
    }
    var addedRooms = 0;
    for (l in plan.building.storeys) {
      for (s in l.spaces) {
        if (addedRooms >= 4) break;
        final before = out.length;
        tryAdd(s.id, '${s.label} width', "width", "mm", 2000.0, 20000.0, 100.0);
        tryAdd(s.id, '${s.label} depth', "depth", "mm", 2000.0, 22000.0, 100.0);
        if (out.length > before) addedRooms++;
      }
    }
    return out;
  }

  public static function errorJson(message:String):JsonValue {
    return Object(JsonObject.of([
      new JsonField("ok", Bool(false)),
      new JsonField("error", Text(message))
    ]));
  }

  static function round1(v:Float):Float return v.roundTo(1);

  static function round2(v:Float):Float return v.roundTo(2);
}
