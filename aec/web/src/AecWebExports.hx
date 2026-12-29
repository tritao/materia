package aec.web;

import aec.web.AecBuildingCatalog.AecBuildingPreset;
import aec.web.AecWebJson.errorJson;
import aec.web.AecWebJson.millworkAuditToJson;
import aec.web.AecWebJson.millworkToJson;
import aec.web.AecWebJson.okJson;
import aec.web.AecWebJson.round1;
import aec.web.AecWebJson.round2;
import aec.web.AecWebJson.verifyChecksToJson;
import aec.web.AecWebJson.verifyMetricsToJson;
import aec.web.AecWebJson.verifyResultToJson;
import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.SheetExport;
import materia.arch.Sheets;
import materia.bim.IfcExporter;
import materia.building.BuildingBudget;
import materia.building.BuildingMillwork.BuildingMillworkReport;
import materia.building.BuildingMillwork;
import materia.building.BuildingVerify.BuildingVerifyResult;
import materia.building.BuildingVerify;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.ZipArchive.ZipEntry;
import materia.drawing.ZipArchive;
import materia.framing.authoring.FramingPipeline;
import std.encoding.Base64;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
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
 * Client-side deliverables: drawing sheets (SVG/DXF/PDF), IFC4, millwork CNC files, and the
 * PKZIP handover bundle for buildings and sites.
 */
internal class AecWebExports {
  /**
   * Compose one sheet from a preset or custom HXON source and export it as pure in-memory
   * AutoCAD R12 DXF (`"dxf"`), SVG (`"svg"`), or PDF/A-2b (`"pdf"`, base64-encoded).
   */
  public static function exportSheet(presetId:String, source:Null<String>, sheetId:Null<String>,
      sheetNumber:Null<String>, format:String):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final effectiveSource = AecWebSource.effective(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportSheet requires "source" or a valid "presetId"');
    }

    final fmt = format.trim().toLowerCase();
    if (fmt != "dxf" && fmt != "svg" && fmt != "pdf") {
      return errorJson('Unsupported exportSheet format "$format" (expected "dxf", "svg", or "pdf")');
    }

    final plan = switch AecWebSource.loadPlan(effectiveSource, sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson(e);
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
    final stem = sheetStem(resolvedNumber, resolvedTitle);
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
    final sourcePath = AecWebSource.pathOf(preset);
    final effectiveSource = AecWebSource.effective(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportIfc requires "source" or a valid "presetId"');
    }

    final plan = switch AecWebSource.loadPlan(effectiveSource, sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson(e);
    };

    final ifcText = switch IfcExporter.exportBuilding(plan.building) {
      case Ok(text): text;
      case Err(e): return errorJson('IFC4 export failed: $e');
    };

    final stem = fileStem(preset, plan.building.label, plan.building.id);

    return okJson([
      JsonField("format", Text("ifc")),
      JsonField("filename", Text('$stem.ifc')),
      JsonField("mimeType", Text("application/x-step")),
      JsonField("encoding", Text("utf-8")),
      JsonField("content", Text(ifcText))
    ]);
  }

  /**
   * Pure-data millwork export returning `cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`,
   * structured MEP audit summary, nested AutoCAD R12 CNC `sheet-*.dxf` cutting diagrams,
   * and optional pure-data CNC router G-code (`cnc/*.nc` + `cnc/cnc-summary.csv`) when `cncDialect` is set.
   */
  public static function exportMillwork(presetId:String, source:Null<String>,
      cncDialect:Null<String> = null):JsonValue {
    final rawDialect = cncDialect?.trim() ?? "";
    final resolvedDialect = if (rawDialect != "") {
      switch BuildingMillwork.validateCncDialect(rawDialect) {
        case Ok(d): d;
        case Err(msg): return errorJson(msg);
      }
    } else {
      "";
    };
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final effectiveSource = AecWebSource.effective(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportMillwork requires "source" or a valid "presetId"');
    }
    if (AecWebSource.isSite(sourcePath, effectiveSource)) {
      return errorJson("exportMillwork applies to a single building document, not a Site");
    }
    final plan = switch AecWebSource.loadPlan(effectiveSource, sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson(e);
    };
    final report = BuildingMillwork.analyze(plan);
    final filesJson:Array<JsonValue> = [
      for (f in BuildingMillwork.exportFiles(report, resolvedDialect)) Object(JsonObject.of([
        JsonField("name", Text(f.name)),
        JsonField("mimeType", Text(f.mimeType)),
        JsonField("encoding", Text("utf-8")),
        JsonField("content", Text(f.content))
      ]))
    ];

    final fields = [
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
    ];
    if (resolvedDialect != "") fields.push(JsonField("cncDialect", Text(resolvedDialect)));
    return okJson(fields);
  }

  /**
   * Build a complete client-side PKZIP handover bundle in memory (base64-encoded for browser download).
   * Supports both single buildings and multi-building `Site` documents.
   */
  public static function exportBundle(presetId:String, source:Null<String>):JsonValue {
    final preset = AecBuildingCatalog.find(presetId);
    final sourcePath = AecWebSource.pathOf(preset);
    final effectiveSource = AecWebSource.effective(preset, source);
    if (effectiveSource == null) {
      return errorJson('exportBundle requires "source" or a valid "presetId"');
    }

    if (AecWebSource.isSite(sourcePath, effectiveSource)) {
      return exportSiteBundle(preset, effectiveSource, sourcePath);
    }

    final plan = switch AecWebSource.loadPlan(effectiveSource, sourcePath) {
      case Ok(p): p;
      case Err(e): return errorJson(e);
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
    final ifcCheck = AecWebIfc.inspect(ifcText, "model.ifc", false, false);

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
      final base = sheetStem(sheetDef.number, sheetDef.header.labels.length > 0 ? sheetDef.header.labels[0] : sid);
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
    return bundleJson(fileStem(preset, pipe.plan.building.label, pipe.plan.building.id), allEntries,
      ifcCheck.summaryJson);
  }

  static function exportSiteBundle(preset:Null<AecBuildingPreset>, source:String, sourcePath:String):JsonValue {
    final doc = switch AecWebSource.loadSite(source, sourcePath) {
      case Ok(d): d;
      case Err(e): return errorJson(e);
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
    return bundleJson(fileStem(preset, doc.site.label, doc.site.id), allEntries);
  }

  static function bundleJson(stem:String, entries:Array<ZipEntry>, ?ifcValidation:JsonValue):JsonValue {
    final zipBytes = ZipArchive.build(entries);
    final fields = [
      JsonField("format", Text("zip")),
      JsonField("filename", Text('$stem-handover.zip')),
      JsonField("mimeType", Text("application/zip")),
      JsonField("encoding", Text("base64")),
      JsonField("byteLength", Integer(zipBytes.length)),
      JsonField("fileCount", Integer(entries.length)),
      JsonField("files", List([for (e in entries) Text(e.name)]))
    ];
    if (ifcValidation != null) fields.push(JsonField("ifcValidation", ifcValidation));
    fields.push(JsonField("content", Text(Base64.encode(zipBytes))));
    return okJson(fields);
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

  static function exportSheetSuccess(payload:SheetExportPayload):JsonValue {
    return okJson([
      JsonField("format", Text(payload.format)),
      JsonField("sheetId", Text(payload.sheetId)),
      JsonField("sheetNumber", Text(payload.sheetNumber)),
      JsonField("sheetTitle", Text(payload.sheetTitle)),
      JsonField("filename", Text(payload.filename)),
      JsonField("mimeType", Text(payload.mimeType)),
      JsonField("encoding", Text(payload.encoding)),
      JsonField("content", Text(payload.content))
    ]);
  }

  static function findTargetSheet(sheeted:Plan, sheetId:Null<String>,
      sheetNumber:Null<String>):Null<materia.arch.BuildingSheetInput.SheetInput> {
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

  /** Download name stem: preset id, else slugged label, else sanitized document id. */
  static function fileStem(preset:Null<AecBuildingPreset>, label:String, id:String):String {
    if (preset != null) return sanitizeFilenamePart(preset.id);
    final slug = slugify(label);
    return slug != "" ? slug : sanitizeFilenamePart(id);
  }

  static function sheetStem(number:String, title:String):String {
    final slug = slugify(title);
    return slug == "" ? sanitizeFilenamePart(number) : '${sanitizeFilenamePart(number)}-$slug';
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
}
