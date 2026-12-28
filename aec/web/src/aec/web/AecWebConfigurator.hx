package aec.web;

import aec.web.AecBuildingCatalog.AecBuildingPreset;
import archkit.DrawingSet;
import archkit.Plan;
import archkit.SheetExport;
import archkit.Sheets;
import bimkit.IfcExporter;
import bimkit.IfcReader;
import bimkit.IfcReader.IfcIssueKind;
import bimkit.IfcReader.IfcIssueSeverity;
import buildingkit.BuildingBudget;
import buildingkit.BuildingMillwork;
import buildingkit.BuildingMillwork.BuildingMillworkReport;
import buildingkit.BuildingState;
import buildingkit.BuildingVerify;
import buildingkit.BuildingVerify.BuildingVerifyOptions;
import buildingkit.BuildingVerify.BuildingVerifyResult;
import buildingkit.SiteBudget;
import buildingkit.SiteCheck;
import buildingkit.SiteDocument;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import codes.pt.ServiceRules;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import drawingkit.ZipArchive;
import drawingkit.ZipArchive.ZipEntry;
import framingkit.ConnectionAudit;
import framingkit.ManufacturingAudit;
import framingkit.authoring.FramingPipeline;
import std.bytes.Bytes;
import std.document.Document;
import std.encoding.Base64;
import std.expression.Context;
import std.json.Json;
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

private typedef SheetExportPayload = {
  final format:String;
  final sheetId:String;
  final sheetNumber:String;
  final sheetTitle:String;
  final filename:String;
  final mimeType:String;
  final encoding:String;
  final content:String;
}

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
        JsonField("id", Text(p.id)),
        JsonField("name", Text(p.name)),
        JsonField("category", Text(p.category)),
        JsonField("summary", Text(p.summary)),
        JsonField("sourcePath", Text(p.sourcePath)),
        JsonField("kind", Text(p.kind))
      ])));
    }
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("count", Integer(items.length)),
      JsonField("presets", List(items))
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

    if (isSiteInput(sourcePath, source)) {
      return evaluateSiteSource(preset, source, sourcePath, category);
    }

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
    final millwork = BuildingMillwork.analyze(pipe.plan);
    final verifyRes = switch BuildingVerify.verifyPlan(pipe.plan) {
      case Ok(v): v;
      case Err(e): return errorJson('Verification failed: $e');
    };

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
    final connAudit = ConnectionAudit(pipe.framing);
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
        JsonField("id", Text(s.id)),
        JsonField("label", Text(s.label)),
        JsonField("elevation", Integer(s.elevation)),
        JsonField("height", Integer(s.height)),
        JsonField("clearHeight", Integer(s.clearHeight)),
        JsonField("areaM2", Number(round2(s.areaM2()))),
        JsonField("roomCount", Integer(s.spaces.length + s.polygons.length))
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
      JsonField("run", Text(c.run)),
      JsonField("segment", Integer(c.segment)),
      JsonField("other", Text(c.other)),
      JsonField("overlapMm", Number(round2(c.overlap)))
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
        JsonField("rule", Text(r.rule)),
        JsonField("subject", Text(r.subject)),
        JsonField("found", Text(r.found)),
        JsonField("required", Text(r.required)),
        JsonField("status", Text(r.status)),
        JsonField("law", Text(r.law.title)),
        JsonField("edition", Text(r.law.edition)),
        JsonField("article", Text(r.article))
      ])));
    }

    // Budget categories & line items
    final catItems:Array<JsonValue> = [for (c in budget.byCategory) Object(JsonObject.of([
      JsonField("category", Text(c.category.rawValue)),
      JsonField("title", Text(c.title)),
      JsonField("lineCount", Integer(c.lineCount)),
      JsonField("materialsExVat", Number(round2(c.materialsExVat))),
      JsonField("labourExVat", Number(round2(c.labourExVat))),
      JsonField("totalExVat", Number(round2(c.totalExVat))),
      JsonField("totalIncVat", Number(round2(c.totalIncVat)))
    ]))];

    final lineItems:Array<JsonValue> = [for (l in budget.lines) Object(JsonObject.of([
      JsonField("category", Text(l.category.rawValue)),
      JsonField("id", Text(l.id)),
      JsonField("label", Text(l.label)),
      JsonField("unit", Text(l.unit)),
      JsonField("netQuantity", Number(round2(l.netQuantity))),
      JsonField("orderedQuantity", Number(round2(l.orderedQuantity))),
      JsonField("wastePercent", Number(round1(l.wastePercent))),
      JsonField("materialsIncVat", Number(round2(l.materialsIncVat))),
      JsonField("labourIncVat", Number(round2(l.labourIncVat))),
      JsonField("totalIncVat", Number(round2(l.totalIncVat)))
    ]))];

    final accountVerified = budget.account.verifyComplete().isOk();
    final unresolvedCount = budget.account.unresolved().length;
    final eurPerM2 = budget.floorAreaM2 > 0 ? budget.grandTotalIncVat / budget.floorAreaM2 : 0.0;

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("kind", Text("building")),
      JsonField("presetId", Text(preset != null ? preset.id : "custom")),
      JsonField("buildingId", Text(building.id)),
      JsonField("label", Text(building.label)),
      JsonField("category", Text(category)),
      JsonField("isResidential", Bool(residential)),
      JsonField("sourcePath", Text(sourcePath)),
      JsonField("source", Text(source)),
      JsonField("summary", Object(JsonObject.of([
        JsonField("grossAreaM2", Number(round2(building.areaM2()))),
        JsonField("usableAreaM2", Number(round2(pipe.plan.usableAreaM2()))),
        JsonField("storeyCount", Integer(building.storeys.length)),
        JsonField("roomCount", Integer(roomCount)),
        JsonField("wallCount", Integer(wallCount)),
        JsonField("openingCount", Integer(openingCount)),
        JsonField("roofCount", Integer(building.roofs.length)),
        JsonField("stairCount", Integer(building.stairs.length)),
        JsonField("serviceSegmentCount", Integer(pipe.routes.segments.length))
      ]))),
      JsonField("storeys", List(storeysJson)),
      JsonField("quickControls", List(controls)),
      JsonField("scene", scene),
      JsonField("drawings", List(drawingsJson)),
      JsonField("engineering", Object(JsonObject.of([
        JsonField("framing", Object(JsonObject.of([
          JsonField("totalMembers", Integer(mfg.totalMembers())),
          JsonField("shopMembers", Integer(mfg.members)),
          JsonField("roofMembers", Integer(mfg.roofMembers)),
          JsonField("totalKg", Number(round2(mfg.totalKg()))),
          JsonField("shopKg", Number(round2(mfg.kg))),
          JsonField("roofKg", Number(round2(mfg.roofKg))),
          JsonField("wallHosts", Integer(wallHosts)),
          JsonField("floorHosts", Integer(floorHosts)),
          JsonField("roofHosts", Integer(roofHosts)),
          JsonField("cassetteHosts", Integer(pipe.framing.cassettes.length)),
          JsonField("generalRoofHosts", Integer(pipe.framing.generalRoofs.length)),
          JsonField("purlinRoofs", Integer(pipe.framing.purlins.length)),
          JsonField("connectionErrors", Integer(connAudit.errors)),
          JsonField("connectionWarnings", Integer(connAudit.reviews))
        ]))),
        JsonField("clashes", Object(JsonObject.of([
          JsonField("count", Integer(pipe.clashes.length)),
          JsonField("items", List(clashItems))
        ]))),
        JsonField("codesPt", Object(JsonObject.of([
          JsonField("applicable", Bool(residential)),
          JsonField("scope", Text(residential ? "residential" : "services")),
          JsonField("passCount", Integer(passCount)),
          JsonField("failCount", Integer(failCount)),
          JsonField("reviewCount", Integer(reviewCount)),
          JsonField("totalCount", Integer(codeResults.length)),
          JsonField("items", List(codeItems))
        ]))),
        JsonField("budget", Object(JsonObject.of([
          JsonField("grandTotalExVat", Number(round2(budget.grandTotalExVat))),
          JsonField("grandTotalIncVat", Number(round2(budget.grandTotalIncVat))),
          JsonField("totalMaterialsIncVat", Number(round2(budget.totalMaterialsIncVat))),
          JsonField("totalLabourIncVat", Number(round2(budget.totalLabourIncVat))),
          JsonField("eurPerM2", Number(round2(eurPerM2))),
          JsonField("hasRateSheet", Bool(budget.rateSheet != null)),
          JsonField("teamTotalIncVat", Number(round2(budget.teamTotalIncVat()))),
          JsonField("hiredTotalIncVat", Number(round2(budget.hiredTotalIncVat()))),
          JsonField("account", Object(JsonObject.of([
            JsonField("totalItems", Integer(budget.account.items.length)),
            JsonField("unresolvedCount", Integer(unresolvedCount)),
            JsonField("verified", Bool(accountVerified))
          ]))),
          JsonField("quantities", Object(JsonObject.of([
            JsonField("floorAreaM2", Number(round2(budget.floorAreaM2))),
            JsonField("totalSteelKg", Number(round2(budget.totalSteelKg))),
            JsonField("totalConcreteM3", Number(round2(budget.totalConcreteM3))),
            JsonField("totalFloorFinishM2", Number(round2(budget.totalFloorFinishM2))),
            JsonField("totalRoofAreaM2", Number(round2(budget.totalRoofAreaM2))),
            JsonField("totalWallCladdingM2", Number(round2(budget.totalWallCladdingM2))),
            JsonField("totalWallLiningM2", Number(round2(budget.totalWallLiningM2))),
            JsonField("totalOpenings", Integer(budget.totalOpenings))
          ]))),
          JsonField("categories", List(catItems)),
          JsonField("lines", List(lineItems))
        ]))),
        JsonField("millwork", millworkToJson(millwork)),
        JsonField("verification", verifyResultToJson(verifyRes))
      ])))
    ]));
  }

  /**
   * Run unified pure-data engineering verification (`BuildingVerify`) on a single building or
   * multi-building `Site` preset or custom HXON source, with optional cost/mass ceilings and strict warnings.
   */
  public static function verify(presetId:String, source:Null<String>, maxCost:Null<Float> = null,
      maxMass:Null<Float> = null, strictWarnings:Bool = false):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final effectiveSource = resolveEffectiveSource(preset, source);
    if (effectiveSource == null) {
      return errorJson('verify requires "source" or a valid "presetId"');
    }
    if (BuildingVerify.validateCeiling(maxCost, "maxCost") is Err(msg)) return errorJson(msg);
    if (BuildingVerify.validateCeiling(maxMass, "maxMass") is Err(msg)) return errorJson(msg);
    final opts = BuildingVerifyOptions(maxCost, maxMass, strictWarnings, null);

    final result:BuildingVerifyResult = if (isSiteInput(sourcePath, effectiveSource)) {
      final doc = switch SiteDocument.loadText(effectiveSource, AecBuildingCatalog.fileLoader(), sourcePath) {
        case Ok(d): d;
        case Err(e): return errorJson('Site parse/validation failed: $e');
      };
      switch BuildingVerify.verifySiteDocument(doc, opts) {
        case Ok(v): v;
        case Err(e): return errorJson('Site verification failed: $e');
      }
    } else {
      final plan = switch FramingPipeline.loadWithImports(effectiveSource, AecBuildingCatalog.importResolver(),
        sourcePath) {
          case Ok(p): p;
          case Err(e): return errorJson('HXON parse/validation failed: $e');
        };
      switch BuildingVerify.verifyPlan(plan, opts) {
        case Ok(v): v;
        case Err(e): return errorJson('Building verification failed: $e');
      }
    };

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("passed", Bool(result.passed)),
      JsonField("kind", Text(result.kind)),
      JsonField("targetId", Text(result.targetId)),
      JsonField("targetLabel", Text(result.targetLabel)),
      JsonField("summary", Text(result.summary)),
      JsonField("human", Text(BuildingVerify.formatHuman(result))),
      JsonField("metrics", verifyMetricsToJson(result)),
      JsonField("checks", verifyChecksToJson(result))
    ]));
  }

  /**
   * Pure-data millwork export returning `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`,
   * structured MEP audit summary, and nested AutoCAD R12 CNC `sheet-*.dxf` cutting diagrams.
   */
  public static function exportMillwork(presetId:String, source:Null<String>):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final effectiveSource = resolveEffectiveSource(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportMillwork requires "source" or a valid "presetId"');
    }
    if (isSiteInput(sourcePath, effectiveSource)) {
      return errorJson("exportMillwork applies to a single building document, not a Site");
    }
    final plan = switch FramingPipeline.loadWithImports(effectiveSource, AecBuildingCatalog.importResolver(),
      sourcePath) {
        case Ok(p): p;
        case Err(e): return errorJson('HXON parse/validation failed: $e');
      };
    final report = BuildingMillwork.analyze(plan);
    final filesJson:Array<JsonValue> = [for (f in BuildingMillwork.exportFiles(report)) Object(JsonObject.of([
      JsonField("name", Text(f.name)),
      JsonField("mimeType", Text(f.mimeType)),
      JsonField("encoding", Text("utf-8")),
      JsonField("content", Text(f.content))
    ]))];

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("buildingId", Text(plan.building.id)),
      JsonField("label", Text(plan.building.label)),
      JsonField("hasMillwork", Bool(report.hasMillwork())),
      JsonField("unitCount", Integer(report.units.length)),
      JsonField("panelCount", Integer(report.panelCount())),
      JsonField("sheetCount", Integer(report.sheetCount())),
      JsonField("utilizationPercent", Number(round1(report.utilizationPercent()))),
      JsonField("totalEdgeBandingM", Number(round2(report.hardware.totalEdgeBandingM))),
      JsonField("mepErrors", Integer(report.mepErrorCount())),
      JsonField("mepWarnings", Integer(report.mepWarningCount())),
      JsonField("summary", Text(BuildingMillwork.summaryMarkdown(report))),
      JsonField("audit", millworkAuditToJson(report)),
      JsonField("files", List(filesJson))
    ]));
  }

  /**
   * Build a complete client-side PKZIP handover bundle in memory (base64-encoded for browser download).
   * Supports both single buildings and multi-building `Site` documents.
   */
  public static function exportBundle(presetId:String, source:Null<String>):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final effectiveSource = resolveEffectiveSource(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportBundle requires "source" or a valid "presetId"');
    }

    if (isSiteInput(sourcePath, effectiveSource)) {
      return exportSiteBundle(preset, effectiveSource, sourcePath);
    }

    final plan = switch FramingPipeline.loadWithImports(effectiveSource, AecBuildingCatalog.importResolver(),
      sourcePath) {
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
    final verifyRes = switch BuildingVerify.verifyPlan(pipe.plan) {
      case Ok(v): v;
      case Err(e): return errorJson('Verification failed: $e');
    };
    final millwork = BuildingMillwork.analyze(pipe.plan);
    final ifcText = switch IfcExporter.exportBuilding(pipe.plan.building) {
      case Ok(text): text;
      case Err(e): return errorJson('IFC4 export failed: $e');
    };
    final ifcCheck = inspectIfcData(ifcText, "model.ifc", false);

    final sheeted = pipe.plan.binding.value.sheet.length > 0 ? pipe.plan
      : switch DrawingSet.createDeliverySet(pipe.plan) {
        case Ok(s): s;
        case Err(e): return errorJson('Drawing set composition failed: $e');
      };
    final ext = FramingPipeline.extension();
    final pages:Array<Sheet> = [];
    final sheetDxfEntries:Array<ZipEntry> = [];
    final usedNames:Map<String, Bool> = [];
    for (sheetDef in sheeted.binding.value.sheet) {
      final sid = sheetDef.header.id ?? "";
      if (sid == "") continue;
      final page = switch Sheets.compose(sheeted, sid, null, ext) {
        case Ok(p): p;
        case Err(e): return errorJson('Sheet ${sheetDef.number} failed: $e');
      };
      if (page.problem() != "") continue;
      pages.push(page);
      final titleSlug = slugify(sheetDef.header.labels.length > 0 ? sheetDef.header.labels[0] : sid);
      final base = titleSlug == "" ? sanitizeFilenamePart(sheetDef.number)
        : '${sanitizeFilenamePart(sheetDef.number)}-$titleSlug';
      var candidate = base;
      var suffix = 2;
      while (usedNames.exists(candidate.toLowerCase())) {
        candidate = '$base-$suffix';
        suffix++;
      }
      usedNames.set(candidate.toLowerCase(), true);
      if (SheetDxf.render(page) is Ok(dxf)) {
        sheetDxfEntries.push(ZipArchive.text('sheets/$candidate.dxf', dxf));
      }
    }

    final entries:Array<ZipEntry> = [];
    final verifyJson = Object(JsonObject.of([
      JsonField("passed", Bool(verifyRes.passed)),
      JsonField("kind", Text(verifyRes.kind)),
      JsonField("targetId", Text(verifyRes.targetId)),
      JsonField("targetLabel", Text(verifyRes.targetLabel)),
      JsonField("summary", Text(verifyRes.summary)),
      JsonField("metrics", verifyMetricsToJson(verifyRes)),
      JsonField("checks", verifyChecksToJson(verifyRes)),
      JsonField("ifcValidation", ifcCheck.summaryJson)
    ]));
    final verifyJsonText = Json.print(verifyJson);
    final checkJson = Object(JsonObject.of([
      JsonField("buildingId", Text(pipe.plan.building.id)),
      JsonField("label", Text(pipe.plan.building.label)),
      JsonField("grossAreaM2", Number(round2(pipe.plan.building.areaM2()))),
      JsonField("usableAreaM2", Number(round2(pipe.plan.usableAreaM2()))),
      JsonField("passed", Bool(verifyRes.passed)),
      JsonField("clashCount", Integer(pipe.clashes.length)),
      JsonField("budgetIncVat", Number(round2(budget.grandTotalIncVat))),
      JsonField("millwork", millworkToJson(millwork)),
      JsonField("ifcValidation", ifcCheck.summaryJson)
    ]));

    if (pages.length > 0) {
      if (SheetPdf.render(pages, pipe.plan.building.label) is Ok(pdfBytes)) {
        entries.push(ZipEntry("drawings.pdf", pdfBytes));
      }
    }
    for (dxfEntry in sheetDxfEntries) entries.push(dxfEntry);
    entries.push(ZipArchive.text("model.ifc", ifcText));
    entries.push(ZipArchive.text("verify.json", verifyJsonText));
    entries.push(ZipArchive.text("check.json", Json.print(checkJson)));
    entries.push(ZipArchive.text("budget.csv", budget.csv()));
    if (millwork.hasMillwork()) {
      for (mf in BuildingMillwork.exportFiles(millwork)) {
        entries.push(ZipArchive.text('millwork/${mf.name}', mf.content));
      }
    }

    final fileList = [for (e in entries) e.name];
    final readme = buildBundleReadme(pipe.plan.building.label, "building", verifyRes, millwork, fileList,
      ifcCheck.summaryLine);
    final allEntries:Array<ZipEntry> = [
      ZipArchive.text("README.txt", readme),
      ZipArchive.text("index.md", readme)
    ].concat(entries);
    final zipBytes = ZipArchive.build(allEntries);
    final labelSlug = slugify(pipe.plan.building.label);
    final stem = if (preset != null) sanitizeFilenamePart(preset.id)
      else if (labelSlug != "") labelSlug
      else sanitizeFilenamePart(pipe.plan.building.id);

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("format", Text("zip")),
      JsonField("filename", Text('$stem-handover.zip')),
      JsonField("mimeType", Text("application/zip")),
      JsonField("encoding", Text("base64")),
      JsonField("byteLength", Integer(zipBytes.length)),
      JsonField("fileCount", Integer(allEntries.length)),
      JsonField("files", List([for (e in allEntries) Text(e.name)])),
      JsonField("ifcValidation", ifcCheck.summaryJson),
      JsonField("content", Text(Base64.encode(zipBytes)))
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

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("line", Integer(clampedLine)),
      JsonField("column", Integer(clampedColumn)),
      JsonField("offset", Integer(offset)),
      JsonField("diagnostics", List(diagnosticsJson)),
      JsonField("completions", List(completionsJson)),
      JsonField("hover", hoverJson),
      JsonField("symbolAtCursor", symbolAtCursorJson),
      JsonField("symbols", List(symbolsJson))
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
      final wanted = if (sheetId != null && sheetId.trim() != "") '#${sheetId.trim()}'
        else if (sheetNumber != null && sheetNumber.trim() != "") sheetNumber.trim() else "default";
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
        exportSheetSuccess({
          format: fmt,
          sheetId: resolvedId,
          sheetNumber: resolvedNumber,
          sheetTitle: resolvedTitle,
          filename: '$stem.dxf',
          mimeType: "application/dxf",
          encoding: "utf-8",
          content: dxf
        });
      case "svg":
        final composed = switch Sheets.compose(sheeted, resolvedId, null, ext) {
          case Ok(page): page;
          case Err(e): return errorJson('Sheet composition failed: $e');
        };
        final svg = switch SheetSvg.render(composed) {
          case Ok(text): text;
          case Err(e): return errorJson('SVG export failed: $e');
        };
        exportSheetSuccess({
          format: fmt,
          sheetId: resolvedId,
          sheetNumber: resolvedNumber,
          sheetTitle: resolvedTitle,
          filename: '$stem.svg',
          mimeType: "image/svg+xml",
          encoding: "utf-8",
          content: svg
        });
      case "pdf":
        final composed = switch Sheets.compose(sheeted, resolvedId, null, ext) {
          case Ok(page): page;
          case Err(e): return errorJson('Sheet composition failed: $e');
        };
        final pdfBytes = switch SheetPdf.render([composed], resolvedTitle) {
          case Ok(bytes): bytes;
          case Err(e): return errorJson('PDF export failed: $e');
        };
        exportSheetSuccess({
          format: "pdf",
          sheetId: resolvedId,
          sheetNumber: resolvedNumber,
          sheetTitle: resolvedTitle,
          filename: '$stem.pdf',
          mimeType: "application/pdf",
          encoding: "base64",
          content: Base64.encode(pdfBytes)
        });
      default:
        errorJson('Unsupported exportSheet format "$format" (expected "dxf", "svg", or "pdf")');
    };
  }

  /**
   * Export a preset or custom HXON building as a pure-data Wasm-safe IFC4 STEP (`ISO-10303-21`) file.
   */
  public static function exportIfc(presetId:String, source:Null<String>):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = preset != null ? preset.sourcePath : "aec/framingkit/examples/custom.hxon";
    final effectiveSource = if (source != null && source != "") source
      else if (preset != null) preset.source
      else null;
    if (effectiveSource == null) {
      return errorJson('exportIfc requires "source" or a valid "presetId"');
    }

    final plan = switch FramingPipeline.loadWithImports(effectiveSource, AecBuildingCatalog.importResolver(),
      sourcePath) {
        case Ok(p): p;
        case Err(e): return errorJson('HXON parse/validation failed: $e');
      };

    final ifcText = switch IfcExporter.exportBuilding(plan.building) {
      case Ok(text): text;
      case Err(e): return errorJson('IFC4 export failed: $e');
    };

    final slug = slugify(plan.building.label);
    final stem = if (preset != null) sanitizeFilenamePart(preset.id)
      else if (slug != "") slug
      else sanitizeFilenamePart(plan.building.id);

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("format", Text("ifc")),
      JsonField("filename", Text('$stem.ifc')),
      JsonField("mimeType", Text("application/x-step")),
      JsonField("encoding", Text("utf-8")),
      JsonField("content", Text(ifcText))
    ]));
  }

  /**
   * Parse and validate an IFC4 STEP (`.ifc`) file offline in Wasm-GC using pure-data `bimkit.IfcReader`.
   */
  public static function inspectIfc(source:String, ?fileName:String, strictWarnings:Bool = false):JsonValue {
    return inspectIfcData(source, fileName, strictWarnings).fullJson;
  }

  static function inspectIfcData(source:String, fileName:Null<String>, strictWarnings:Bool):{
    fullJson:JsonValue,
    summaryJson:JsonValue,
    summaryLine:String
  } {
    final cleanUploadName = fileName != null && fileName.trim() != "" ? fileName.trim() : null;
    final doc = switch IfcReader.parse(source) {
      case Ok(parsed): parsed;
      case Err(err):
        final diagJson = Object(JsonObject.of([
          JsonField("severity", Text("error")),
          JsonField("kind", Text("parse_error")),
          JsonField("entityId", Null),
          JsonField("message", Text(err.message))
        ]));
        final displayName = cleanUploadName ?? "model.ifc";
        final summaryJson = Object(JsonObject.of([
          JsonField("ok", Bool(false)),
          JsonField("parsed", Bool(false)),
          JsonField("schema", Text("")),
          JsonField("entityCount", Integer(0)),
          JsonField("storeyCount", Integer(0)),
          JsonField("elementCount", Integer(0)),
          JsonField("propertySetCount", Integer(0)),
          JsonField("quantitySetCount", Integer(0)),
          JsonField("errorCount", Integer(1)),
          JsonField("warningCount", Integer(0)),
          JsonField("diagnostics", List([diagJson]))
        ]));
        final fullJson = Object(JsonObject.of([
          JsonField("ok", Bool(false)),
          JsonField("parsed", Bool(false)),
          JsonField("schema", Text("")),
          JsonField("fileName", Text(displayName)),
          JsonField("uploadedFileName", cleanUploadName == null ? Null : Text(cleanUploadName)),
          JsonField("timestamp", Text("")),
          JsonField("author", Text("")),
          JsonField("organization", Text("")),
          JsonField("originatingSystem", Text("")),
          JsonField("entityCount", Integer(0)),
          JsonField("project", Null),
          JsonField("sites", List([])),
          JsonField("buildings", List([])),
          JsonField("storeys", List([])),
          JsonField("storeyNames", List([])),
          JsonField("elementCount", Integer(0)),
          JsonField("elementCounts", List([])),
          JsonField("propertySetCount", Integer(0)),
          JsonField("quantitySetCount", Integer(0)),
          JsonField("errorCount", Integer(1)),
          JsonField("warningCount", Integer(0)),
          JsonField("diagnostics", List([diagJson]))
        ]));
        return {
          fullJson: fullJson,
          summaryJson: summaryJson,
          summaryLine: 'IFC4 Self-Check: FAIL (parse error: ${err.message})'
        };
    };

    final issues = doc.validate();
    var errorCount = 0;
    var warningCount = 0;
    final diagnosticsJson:Array<JsonValue> = [];
    for (issue in issues) {
      final sev = switch issue.severity {
        case Error:
          errorCount++;
          "error";
        case Warning:
          warningCount++;
          "warning";
      };
      diagnosticsJson.push(Object(JsonObject.of([
        JsonField("severity", Text(sev)),
        JsonField("kind", Text(ifcIssueKindName(issue.kind))),
        JsonField("entityId", issue.entityId == null ? Null : Integer(issue.entityId)),
        JsonField("message", Text(issue.message))
      ])));
    }

    final typeCounts = Map<String, Int>();
    for (el in doc.elements) {
      typeCounts.set(el.entityType, (typeCounts.get(el.entityType) ?? 0) + 1);
    }
    final countPairs = [for (entityType => count in typeCounts) {entityType: entityType, count: count}];
    countPairs.sort((a, b) -> std.Comparison.compare(a.entityType, b.entityType));
    final elementCountsJson:Array<JsonValue> = [for (p in countPairs) Object(JsonObject.of([
      JsonField("entityType", Text(p.entityType)),
      JsonField("count", Integer(p.count))
    ]))];

    final projectNode = doc.project;
    final projectJson:JsonValue = projectNode == null ? Null : Object(JsonObject.of([
      JsonField("entityId", Integer(projectNode.entityId)),
      JsonField("name", Text(projectNode.name)),
      JsonField("globalId", Text(projectNode.globalId))
    ]));
    final sitesJson:Array<JsonValue> = [for (s in doc.sites) Object(JsonObject.of([
      JsonField("entityId", Integer(s.entityId)),
      JsonField("name", Text(s.name)),
      JsonField("globalId", Text(s.globalId))
    ]))];
    final buildingsJson:Array<JsonValue> = [for (b in doc.buildings) Object(JsonObject.of([
      JsonField("entityId", Integer(b.entityId)),
      JsonField("name", Text(b.name)),
      JsonField("globalId", Text(b.globalId))
    ]))];
    final storeysJson:Array<JsonValue> = [for (st in doc.storeys) Object(JsonObject.of([
      JsonField("entityId", Integer(st.entityId)),
      JsonField("name", Text(st.name)),
      JsonField("globalId", Text(st.globalId)),
      JsonField("elevation", st.elevation == null ? Null : Number(round2(st.elevation))),
      JsonField("elementCount", Integer(st.containedElementIds.length))
    ]))];
    final storeyNamesJson:Array<JsonValue> = [for (st in doc.storeys) Text(st.name)];

    final psetCount = doc.entitiesOfType("IFCPROPERTYSET").length;
    final qtoCount = doc.entitiesOfType("IFCELEMENTQUANTITY").length;
    final schema = doc.schema();
    final ok = errorCount == 0 && (!strictWarnings || warningCount == 0);
    final displayFileName = doc.header.fileName != "" ? doc.header.fileName : (cleanUploadName ?? "model.ifc");

    final summaryJson = Object(JsonObject.of([
      JsonField("ok", Bool(ok)),
      JsonField("parsed", Bool(true)),
      JsonField("schema", Text(schema)),
      JsonField("entityCount", Integer(doc.entityCount())),
      JsonField("storeyCount", Integer(doc.storeys.length)),
      JsonField("elementCount", Integer(doc.elements.length)),
      JsonField("propertySetCount", Integer(psetCount)),
      JsonField("quantitySetCount", Integer(qtoCount)),
      JsonField("errorCount", Integer(errorCount)),
      JsonField("warningCount", Integer(warningCount)),
      JsonField("diagnostics", List(diagnosticsJson))
    ]));
    final fullJson = Object(JsonObject.of([
      JsonField("ok", Bool(ok)),
      JsonField("parsed", Bool(true)),
      JsonField("schema", Text(schema)),
      JsonField("fileName", Text(displayFileName)),
      JsonField("uploadedFileName", cleanUploadName == null ? Null : Text(cleanUploadName)),
      JsonField("timestamp", Text(doc.header.timestamp)),
      JsonField("author", Text(doc.header.authors.join(", "))),
      JsonField("organization", Text(doc.header.organizations.join(", "))),
      JsonField("originatingSystem", Text(doc.header.originatingSystem)),
      JsonField("entityCount", Integer(doc.entityCount())),
      JsonField("project", projectJson),
      JsonField("sites", List(sitesJson)),
      JsonField("buildings", List(buildingsJson)),
      JsonField("storeys", List(storeysJson)),
      JsonField("storeyNames", List(storeyNamesJson)),
      JsonField("elementCount", Integer(doc.elements.length)),
      JsonField("elementCounts", List(elementCountsJson)),
      JsonField("propertySetCount", Integer(psetCount)),
      JsonField("quantitySetCount", Integer(qtoCount)),
      JsonField("errorCount", Integer(errorCount)),
      JsonField("warningCount", Integer(warningCount)),
      JsonField("diagnostics", List(diagnosticsJson))
    ]));
    final statusWord = ok ? "PASS" : "FAIL";
    final summaryLine = 'IFC4 Self-Check: $statusWord (schema=${schema != "" ? schema : "unknown"}, '
      + '${doc.entityCount()} entities, ${doc.storeys.length} storey(s), ${doc.elements.length} element(s), '
      + '$errorCount error(s), $warningCount warning(s))';
    return {fullJson: fullJson, summaryJson: summaryJson, summaryLine: summaryLine};
  }

  static function ifcIssueKindName(kind:IfcIssueKind):String return switch kind {
    case MissingHeader: "missing_header";
    case MissingSchema: "missing_schema";
    case DuplicateEntityId: "duplicate_entity_id";
    case DanglingReference: "dangling_reference";
    case DuplicateGlobalId: "duplicate_global_id";
    case UncontainedElement: "uncontained_element";
    case InvalidHierarchy: "invalid_hierarchy";
  };

  static function exportSheetSuccess(payload:SheetExportPayload):JsonValue {
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("format", Text(payload.format)),
      JsonField("sheetId", Text(payload.sheetId)),
      JsonField("sheetNumber", Text(payload.sheetNumber)),
      JsonField("sheetTitle", Text(payload.sheetTitle)),
      JsonField("filename", Text(payload.filename)),
      JsonField("mimeType", Text(payload.mimeType)),
      JsonField("encoding", Text(payload.encoding)),
      JsonField("content", Text(payload.content))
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
      resolver:std.document.ImportResolver, sourcePath:String):JsonValue {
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

  static function slugify(text:String):String {
    final out = StringBuilder();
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
    while (result.endsWith("-")) result = result.removeSuffix("-");
    return result;
  }

  static function sanitizeFilenamePart(text:String):String {
    final out = StringBuilder();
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
        JsonField("id", Text(id)),
        JsonField("number", Text(sheetDef.number)),
        JsonField("title", Text(sheetDef.header.labels[0])),
        JsonField("kind", Text(kind)),
        JsonField("paper", Text(sheetDef.paper)),
        JsonField("scale", Integer(scale)),
        JsonField("widthMm", Number(composed.width)),
        JsonField("heightMm", Number(composed.height)),
        JsonField("svg", Text(svg))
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
        JsonField("blockId", Text(blockId)),
        JsonField("label", Text(label)),
        JsonField("field", Text(fieldName)),
        JsonField("unit", Text(unit)),
        JsonField("value", Number(current)),
        JsonField("min", Number(minVal)),
        JsonField("max", Number(maxVal)),
        JsonField("step", Number(stepVal))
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

  static function evaluateSiteSource(preset:Null<AecBuildingPreset>, source:String, sourcePath:String,
      category:String):JsonValue {
    final doc = switch SiteDocument.loadText(source, AecBuildingCatalog.fileLoader(), sourcePath) {
      case Ok(d): d;
      case Err(e): return errorJson('Site parse/validation failed: $e');
    };
    final siteCheck = SiteCheck.forDocument(doc);
    final siteBudget = switch SiteBudget.compute(doc) {
      case Ok(b): b;
      case Err(e): return errorJson('SiteBudget failed: $e');
    };
    final verifyRes = switch BuildingVerify.verifySiteDocument(doc) {
      case Ok(v): v;
      case Err(e): return errorJson('Site verification failed: $e');
    };
    final scene = AecWebSceneBuilder.buildSite(doc);
    final site = doc.site;

    var totalWalls = 0;
    var totalOpenings = 0;
    var totalRooms = 0;
    var totalSteelKg = 0.0;
    var totalMembers = 0;
    var totalUnits = 0;
    var totalPanels = 0;
    var totalSheets = 0;
    var totalMepErrors = 0;
    var totalMepWarnings = 0;
    final storeysJson:Array<JsonValue> = [];
    final buildingsJson:Array<JsonValue> = [];
    final catItems:Array<JsonValue> = [];

    for (placed in site.buildings) {
      final b = placed.building;
      var rooms = 0;
      for (s in b.storeys) {
        totalWalls += s.walls.length;
        rooms += s.spaces.length + s.polygons.length;
        for (w in s.walls) totalOpenings += w.openings.length;
      }
      totalRooms += rooms;
      storeysJson.push(Object(JsonObject.of([
        JsonField("id", Text(placed.id)),
        JsonField("label", Text(placed.displayLabel())),
        JsonField("elevation", Integer(Math.round(placed.elevation))),
        JsonField("height", Integer(0)),
        JsonField("clearHeight", Integer(0)),
        JsonField("areaM2", Number(round2(b.areaM2()))),
        JsonField("roomCount", Integer(rooms))
      ])));
      buildingsJson.push(Object(JsonObject.of([
        JsonField("id", Text(placed.id)),
        JsonField("label", Text(placed.displayLabel())),
        JsonField("x", Number(round2(placed.x))),
        JsonField("y", Number(round2(placed.y))),
        JsonField("elevation", Number(round2(placed.elevation))),
        JsonField("rotationDeg", Number(round1(placed.rotationDeg))),
        JsonField("footprintM2", Number(round2(placed.footprintAreaM2()))),
        JsonField("floorAreaM2", Number(round2(b.areaM2())))
      ])));

      final plan = doc.plans.get(placed.id);
      if (plan != null) {
        final mw = BuildingMillwork.analyze(plan);
        totalUnits += mw.units.length;
        totalPanels += mw.panelCount();
        totalSheets += mw.sheetCount();
        totalMepErrors += mw.mepErrorCount();
        totalMepWarnings += mw.mepWarningCount();
        final framing = framingkit.ResolvedFraming(plan.building);
        final mfg = ManufacturingAudit.resolve(framing);
        totalMembers += mfg.totalMembers();
        totalSteelKg += mfg.totalKg();
      }
    }

    for (entry in siteBudget.buildings) {
      catItems.push(Object(JsonObject.of([
        JsonField("category", Text(entry.id)),
        JsonField("title", Text(entry.label)),
        JsonField("lineCount", Integer(1)),
        JsonField("materialsExVat", Number(round2(entry.selfHouseEur))),
        JsonField("labourExVat", Number(0.0)),
        JsonField("totalExVat", Number(round2(entry.selfHouseEur))),
        JsonField("totalIncVat", Number(round2(entry.selfHouseEur)))
      ])));
    }

    final accessJson:Array<JsonValue> = [for (a in siteCheck.accessChecks) Object(JsonObject.of([
      JsonField("id", Text(a.id)),
      JsonField("label", Text(a.label)),
      JsonField("widthMm", Number(round1(a.widthMm))),
      JsonField("turningRadiusMm", Number(round1(a.turningRadiusMm))),
      JsonField("routeLengthM", Number(round1(a.routeLengthM))),
      JsonField("compliant", Bool(a.compliant())),
      JsonField("issues", List([for (i in a.issues) Text(i)]))
    ]))];

    final ew = siteBudget.earthworks;
    final unresolvedCount = siteBudget.account.unresolved().length;
    final eurPerM2 = siteCheck.totalFloorAreaM2 > 0 ? siteBudget.totalSelfEur / siteCheck.totalFloorAreaM2 : 0.0;
    final problemItems:Array<JsonValue> = [for (p in siteCheck.problems) Object(JsonObject.of([
      JsonField("run", Text("site")),
      JsonField("segment", Integer(0)),
      JsonField("other", Text(p)),
      JsonField("overlapMm", Number(0.0))
    ]))];

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("kind", Text("site")),
      JsonField("presetId", Text(preset != null ? preset.id : "custom-site")),
      JsonField("buildingId", Text(site.id)),
      JsonField("label", Text(site.label)),
      JsonField("category", Text(category)),
      JsonField("isResidential", Bool(false)),
      JsonField("sourcePath", Text(sourcePath)),
      JsonField("source", Text(source)),
      JsonField("summary", Object(JsonObject.of([
        JsonField("grossAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
        JsonField("usableAreaM2", Number(round2(siteCheck.totalFootprintM2))),
        JsonField("storeyCount", Integer(site.buildings.length)),
        JsonField("roomCount", Integer(totalRooms)),
        JsonField("wallCount", Integer(totalWalls)),
        JsonField("openingCount", Integer(totalOpenings)),
        JsonField("roofCount", Integer(site.buildings.length)),
        JsonField("stairCount", Integer(0)),
        JsonField("serviceSegmentCount", Integer(siteCheck.accessChecks.length))
      ]))),
      JsonField("site", Object(JsonObject.of([
        JsonField("buildingCount", Integer(site.buildings.length)),
        JsonField("plotAreaM2", siteCheck.plotAreaM2 == null ? Null : Number(round2(siteCheck.plotAreaM2))),
        JsonField("buildableAreaM2",
          siteCheck.buildableAreaM2 == null ? Null : Number(round2(siteCheck.buildableAreaM2))),
        JsonField("totalFootprintM2", Number(round2(siteCheck.totalFootprintM2))),
        JsonField("totalFloorAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
        JsonField("coveragePercent",
          siteCheck.coveragePercent == null ? Null : Number(round1(siteCheck.coveragePercent))),
        JsonField("floorAreaRatio",
          siteCheck.floorAreaRatio == null ? Null : Number(round2(siteCheck.floorAreaRatio))),
        JsonField("problems", List([for (p in siteCheck.problems) Text(p)])),
        JsonField("buildings", List(buildingsJson)),
        JsonField("accessChecks", List(accessJson)),
        JsonField("earthworks", Object(JsonObject.of([
          JsonField("present", Bool(ew.present)),
          JsonField("excavationM3", Number(round2(ew.totalExcavationM3))),
          JsonField("fillM3", Number(round2(ew.totalFillM3))),
          JsonField("netBalanceM3", Number(round2(ew.netBalanceM3)))
        ])))
      ]))),
      JsonField("storeys", List(storeysJson)),
      JsonField("quickControls", List([])),
      JsonField("scene", scene),
      JsonField("drawings", List([])),
      JsonField("engineering", Object(JsonObject.of([
        JsonField("framing", Object(JsonObject.of([
          JsonField("totalMembers", Integer(totalMembers)),
          JsonField("shopMembers", Integer(totalMembers)),
          JsonField("roofMembers", Integer(0)),
          JsonField("totalKg", Number(round2(totalSteelKg))),
          JsonField("shopKg", Number(round2(totalSteelKg))),
          JsonField("roofKg", Number(0.0)),
          JsonField("wallHosts", Integer(0)),
          JsonField("floorHosts", Integer(0)),
          JsonField("roofHosts", Integer(0)),
          JsonField("cassetteHosts", Integer(0)),
          JsonField("generalRoofHosts", Integer(0)),
          JsonField("purlinRoofs", Integer(0)),
          JsonField("connectionErrors", Integer(0)),
          JsonField("connectionWarnings", Integer(0))
        ]))),
        JsonField("clashes", Object(JsonObject.of([
          JsonField("count", Integer(siteCheck.problems.length)),
          JsonField("items", List(problemItems))
        ]))),
        JsonField("codesPt", Object(JsonObject.of([
          JsonField("applicable", Bool(false)),
          JsonField("scope", Text("site")),
          JsonField("passCount", Integer(verifyRes.metrics.rulesPassed)),
          JsonField("failCount", Integer(verifyRes.metrics.rulesFailed)),
          JsonField("reviewCount", Integer(0)),
          JsonField("totalCount", Integer(verifyRes.metrics.rulesPassed + verifyRes.metrics.rulesFailed)),
          JsonField("items", List([]))
        ]))),
        JsonField("budget", Object(JsonObject.of([
          JsonField("grandTotalExVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("grandTotalIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("totalMaterialsIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("totalLabourIncVat", Number(0.0)),
          JsonField("eurPerM2", Number(round2(eurPerM2))),
          JsonField("hasRateSheet", Bool(true)),
          JsonField("teamTotalIncVat", Number(round2(siteBudget.totalSelfEur))),
          JsonField("hiredTotalIncVat", Number(round2(siteBudget.totalHiredEur))),
          JsonField("account", Object(JsonObject.of([
            JsonField("totalItems", Integer(siteBudget.account.items.length)),
            JsonField("unresolvedCount", Integer(unresolvedCount)),
            JsonField("verified", Bool(siteBudget.account.verifyComplete().isOk()))
          ]))),
          JsonField("quantities", Object(JsonObject.of([
            JsonField("floorAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
            JsonField("totalSteelKg", Number(round2(totalSteelKg))),
            JsonField("totalConcreteM3", Number(round2(siteBudget.totalConcreteM3))),
            JsonField("totalFloorFinishM2", Number(0.0)),
            JsonField("totalRoofAreaM2", Number(0.0)),
            JsonField("totalWallCladdingM2", Number(0.0)),
            JsonField("totalWallLiningM2", Number(0.0)),
            JsonField("totalOpenings", Integer(totalOpenings))
          ]))),
          JsonField("categories", List(catItems)),
          JsonField("lines", List([]))
        ]))),
        JsonField("millwork", Object(JsonObject.of([
          JsonField("hasMillwork", Bool(totalUnits > 0)),
          JsonField("unitCount", Integer(totalUnits)),
          JsonField("panelCount", Integer(totalPanels)),
          JsonField("sheetCount", Integer(totalSheets)),
          JsonField("utilizationPercent", Number(0.0)),
          JsonField("totalEdgeBandingM", Number(0.0)),
          JsonField("mepErrorCount", Integer(totalMepErrors)),
          JsonField("mepWarningCount", Integer(totalMepWarnings)),
          JsonField("nestingError", Null),
          JsonField("summary", Text(totalUnits > 0
            ? 'Site total: $totalUnits units · $totalPanels panels · $totalSheets nested sheets'
            : "No millwork units across site.")),
          JsonField("hardware", List([])),
          JsonField("mepIssues", List([]))
        ]))),
        JsonField("verification", verifyResultToJson(verifyRes))
      ])))
    ]));
  }

  static function exportSiteBundle(preset:Null<AecBuildingPreset>, source:String, sourcePath:String):JsonValue {
    final doc = switch SiteDocument.loadText(source, AecBuildingCatalog.fileLoader(), sourcePath) {
      case Ok(d): d;
      case Err(e): return errorJson('Site parse/validation failed: $e');
    };
    final siteCheck = SiteCheck.forDocument(doc);
    final siteBudget = switch SiteBudget.compute(doc) {
      case Ok(b): b;
      case Err(e): return errorJson('SiteBudget failed: $e');
    };
    final verifyRes = switch BuildingVerify.verifySiteDocument(doc) {
      case Ok(v): v;
      case Err(e): return errorJson('Site verification failed: $e');
    };

    final checkJson = Object(JsonObject.of([
      JsonField("siteId", Text(doc.site.id)),
      JsonField("label", Text(doc.site.label)),
      JsonField("buildingCount", Integer(doc.site.buildings.length)),
      JsonField("passed", Bool(verifyRes.passed)),
      JsonField("totalFootprintM2", Number(round2(siteCheck.totalFootprintM2))),
      JsonField("totalFloorAreaM2", Number(round2(siteCheck.totalFloorAreaM2))),
      JsonField("problems", List([for (p in siteCheck.problems) Text(p)]))
    ]));
    final entries:Array<ZipEntry> = [
      ZipArchive.text("verify.json", Json.print(verifyResultToJson(verifyRes))),
      ZipArchive.text("check.json", Json.print(checkJson)),
      ZipArchive.text("budget.csv", siteBudget.csv()),
      ZipArchive.text("site.hxon", source)
    ];
    final readme = buildBundleReadme(doc.site.label, "site", verifyRes, BuildingMillwork.empty(),
      [for (e in entries) e.name]);
    final allEntries:Array<ZipEntry> = [
      ZipArchive.text("README.txt", readme),
      ZipArchive.text("index.md", readme)
    ].concat(entries);
    final zipBytes = ZipArchive.build(allEntries);
    final labelSlug = slugify(doc.site.label);
    final stem = if (preset != null) sanitizeFilenamePart(preset.id)
      else if (labelSlug != "") labelSlug
      else sanitizeFilenamePart(doc.site.id);
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("format", Text("zip")),
      JsonField("filename", Text('$stem-handover.zip')),
      JsonField("mimeType", Text("application/zip")),
      JsonField("encoding", Text("base64")),
      JsonField("byteLength", Integer(zipBytes.length)),
      JsonField("fileCount", Integer(allEntries.length)),
      JsonField("files", List([for (e in allEntries) Text(e.name)])),
      JsonField("content", Text(Base64.encode(zipBytes)))
    ]));
  }

  static function isSiteInput(sourcePath:String, source:String):Bool {
    return sourcePath.toLowerCase().endsWith(".site.hxon") || BuildingState.isSiteSource(source);
  }

  static function resolveEffectiveSource(preset:Null<AecBuildingPreset>, source:Null<String>):Null<String> {
    if (source != null && source != "") return source;
    if (preset != null) return preset.source;
    return null;
  }

  static function millworkToJson(report:BuildingMillworkReport):JsonValue {
    final hwItems:Array<JsonValue> = [for (item in report.hardware.items) Object(JsonObject.of([
      JsonField("code", Text(item.code)),
      JsonField("label", Text(item.label)),
      JsonField("quantity", Integer(item.quantity)),
      JsonField("unit", Text(item.unit))
    ]))];
    final issueItems:Array<JsonValue> = [for (i in report.issueSummaries()) Object(JsonObject.of([
      JsonField("severity", Text(i.severity)),
      JsonField("code", Text(i.code)),
      JsonField("unitId", Text(i.unitId)),
      JsonField("serviceId", Text(i.serviceId)),
      JsonField("message", Text(i.message))
    ]))];
    return Object(JsonObject.of([
      JsonField("hasMillwork", Bool(report.hasMillwork())),
      JsonField("unitCount", Integer(report.units.length)),
      JsonField("panelCount", Integer(report.panelCount())),
      JsonField("sheetCount", Integer(report.sheetCount())),
      JsonField("utilizationPercent", Number(round1(report.utilizationPercent()))),
      JsonField("totalEdgeBandingM", Number(round2(report.hardware.totalEdgeBandingM))),
      JsonField("mepErrorCount", Integer(report.mepErrorCount())),
      JsonField("mepWarningCount", Integer(report.mepWarningCount())),
      JsonField("nestingError", report.nestingError == null ? Null : Text(report.nestingError)),
      JsonField("summary", Text(BuildingMillwork.summaryMarkdown(report))),
      JsonField("hardware", List(hwItems)),
      JsonField("mepIssues", List(issueItems))
    ]));
  }

  static function millworkAuditToJson(report:BuildingMillworkReport):JsonValue {
    final issues = [for (i in report.issueSummaries()) Object(JsonObject.of([
      JsonField("severity", Text(i.severity)),
      JsonField("code", Text(i.code)),
      JsonField("unitId", Text(i.unitId)),
      JsonField("serviceId", Text(i.serviceId)),
      JsonField("message", Text(i.message))
    ]))];
    return Object(JsonObject.of([
      JsonField("passed", Bool(report.mepErrorCount() == 0)),
      JsonField("errorCount", Integer(report.mepErrorCount())),
      JsonField("warningCount", Integer(report.mepWarningCount())),
      JsonField("issues", List(issues))
    ]));
  }

  static function verifyMetricsToJson(result:BuildingVerifyResult):JsonValue {
    final m = result.metrics;
    return Object(JsonObject.of([
      JsonField("buildingCount", Integer(m.buildingCount)),
      JsonField("floorAreaM2", Number(m.floorAreaM2)),
      JsonField("steelKg", Number(m.steelKg)),
      JsonField("millworkSheets", Integer(m.millworkSheets)),
      JsonField("millworkMepIssues", Integer(m.millworkMepIssues)),
      JsonField("rulesPassed", Integer(m.rulesPassed)),
      JsonField("rulesFailed", Integer(m.rulesFailed)),
      JsonField("estimatedCostEur", m.estimatedCostEur == null ? Null : Number(m.estimatedCostEur))
    ]));
  }

  static function verifyChecksToJson(result:BuildingVerifyResult):JsonValue {
    return List([for (c in result.checks) Object(JsonObject.of([
      JsonField("name", Text(c.name)),
      JsonField("status", Text(c.status)),
      JsonField("summary", Text(c.summary)),
      JsonField("issues", List([for (i in c.issues) Text(i)]))
    ]))]);
  }

  static function verifyResultToJson(result:BuildingVerifyResult):JsonValue {
    return Object(JsonObject.of([
      JsonField("passed", Bool(result.passed)),
      JsonField("kind", Text(result.kind)),
      JsonField("targetId", Text(result.targetId)),
      JsonField("targetLabel", Text(result.targetLabel)),
      JsonField("summary", Text(result.summary)),
      JsonField("metrics", verifyMetricsToJson(result)),
      JsonField("checks", verifyChecksToJson(result))
    ]));
  }

  static function buildBundleReadme(label:String, kind:String, verifyRes:BuildingVerifyResult,
      millwork:BuildingMillworkReport, fileNames:Array<String>, ?ifcSummaryLine:String):String {
    final lines = [
      '# $label — Handover Bundle ($kind)',
      '',
      'Verification: ${verifyRes.passed ? "PASS" : "FAIL"} (${verifyRes.summary})'
    ];
    if (ifcSummaryLine != null && ifcSummaryLine != "") lines.push(ifcSummaryLine);
    lines.push('');
    lines.push(BuildingVerify.formatHuman(verifyRes));
    if (millwork.hasMillwork()) {
      lines.push('');
      lines.push(BuildingMillwork.summaryMarkdown(millwork));
    }
    lines.push('');
    lines.push('Files:');
    lines.push('- README.txt');
    lines.push('- index.md');
    for (name in fileNames) lines.push('- ' + name);
    return lines.join("\n") + "\n";
  }

  public static function errorJson(message:String):JsonValue {
    return Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("error", Text(message))
    ]));
  }

  static function round1(v:Float):Float return v.roundTo(1);

  static function round2(v:Float):Float return v.roundTo(2);
}
