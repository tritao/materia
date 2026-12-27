package buildingkit.commands;

import archkit.BuildingInput.SheetInput;
import archkit.DrawingSet;
import archkit.Plan;
import archkit.ServiceReview;
import archkit.Sheets;
import bimkit.IfcExporter;
import buildingkit.BuildingBudget;
import buildingkit.HouseCheck;
import buildingkit.HousingPackage;
import buildingkit.SiteBudget;
import buildingkit.SiteCheck;
import buildingkit.SiteDocument;
import buildingkit.commands.AecCommandService;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import framingkit.ConnectionAudit;
import framingkit.ManufacturingAudit;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingPipeline;
import haxeon.mcp.CommandError;
import materia.project.HxonInput;
import std.document.DocumentVariant;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;
import std.time.DateTime;
import supplykit.SupplyCatalog;
import supplykit.SupplyPlan;

/** Headless AEC verification, budgeting, sheet export, and multi-building site command handler. */
class AecCommandHandler implements AecCommandService {
  public function new() {}

  public function checkHouse(request:AecCheckHouseRequest):Result<AecCheckHouseResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final building = plan.building;

    final houseCheck = try HouseCheck.read(plan).mapErr(msg -> CommandError("check_failed", msg));
    var framing:ResolvedFraming;
    try {
      framing = ResolvedFraming(building);
    } catch (error:Exception) {
      return Err(CommandError("framing_failed", error.message));
    }
    final mfgAudit = try resolveManufacturing(framing);
    final clashList = try ServiceReview.clashes(plan)
      .mapErr(msg -> CommandError("clash_check_failed", msg));
    final steelAudit = ConnectionAudit(framing);
    final codeResults = try RuleResult.all(plan).mapErr(msg -> CommandError("codes_pt_failed", msg));

    var spaces = 0;
    var walls = 0;
    var openings = 0;
    for (level in building.storeys) {
      spaces += level.spaces.length + level.polygons.length;
      walls += level.walls.length;
      for (wall in level.walls) openings += wall.openings.length;
      for (poly in level.polygons) {
        for (part in poly.parts) openings += part.openings.length;
      }
    }

    final buildingSummary = AecBuildingSummary(building.id, building.label, building.storeys.length, spaces,
      round3(building.areaM2()), walls, openings, building.roofs.length);

    final hosts = AecFramingHosts(framing.hosts().length, framing.walls.length, framing.floors.length,
      framing.cassettes.length, framing.generalRoofs.length, framing.purlins.length);
    final framingSummary = AecFramingSummary(mfgAudit.totalMembers(), mfgAudit.members, mfgAudit.roofMembers,
      round3(mfgAudit.totalKg()), round3(mfgAudit.kg), round3(mfgAudit.roofKg), hosts);

    final clashItems = [
      for (c in clashList) AecServiceClashItem(c.run, c.segment, c.other, round3(c.overlap))
    ];
    final clashesSummary = AecClashesSummary(clashItems.length, clashItems);

    final auditFindings = [
      for (f in steelAudit.findings) AecAuditFinding(f.severity, f.code, f.host, f.member, f.connection, f.detail)
    ];
    final steelAuditSummary = AecSteelAuditSummary(steelAudit.errors, steelAudit.reviews, steelAudit.verifiedPins,
      steelAudit.summary(), auditFindings);

    var passed = 0;
    var failed = 0;
    var review = 0;
    final flaggedRules:Array<AecCodeRuleItem> = [];
    for (r in codeResults) {
      switch r.status {
        case Pass: passed++;
        case Fail:
          failed++;
          flaggedRules.push(AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
        case Review:
          review++;
          flaggedRules.push(AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
        default:
          review++;
          flaggedRules.push(AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
      }
    }
    final codesPtSummary = AecCodesPtSummary(codeResults.length, passed, failed, review, flaggedRules);

    return Ok(AecCheckHouseResult(buildingSummary, framingSummary, clashesSummary, steelAuditSummary,
      codesPtSummary, houseCheck.problems, houseCheck.problems.length == 0));
  }

  public function budget(request:AecBudgetRequest):Result<AecBudgetResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final catalog = try loadCatalog(request.catalog_path);

    final computed = try BuildingBudget.compute(plan, null, catalog)
      .mapErr(msg -> CommandError("budget_failed", msg));

    final chapters = [
      for (c in computed.byCategory) AecBudgetChapter(c.category.rawValue, c.title, c.lineCount, c.materialsExVat,
        c.materialsIncVat, c.labourExVat, c.labourIncVat, c.totalExVat, c.totalIncVat)
    ];

    var supplySummary:Null<AecSupplyPlanSummary> = null;
    if (catalog != null) {
      final measures = switch computed.supplies(plan) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (measures != null) {
        if (SupplyPlan.read(catalog, measures, DateTime.now()) is Ok(supplyPlan)) {
          var itemCount = 0;
          var chosenTotal = 0.0;
          for (part in supplyPlan.parts) {
            for (entry in part.items) {
              itemCount++;
              final best = entry.supply.chosen();
              if (best != null) chosenTotal += best.total();
            }
          }
          supplySummary = AecSupplyPlanSummary(supplyPlan.parts.length, itemCount, supplyPlan.uncovered.length,
            supplyPlan.unused.length, round2(chosenTotal));
        }
      }
    }

    final unresolvedCount = computed.account.unresolved().length;
    final reconciled = computed.account.verify().isOk() && unresolvedCount == 0;

    return Ok(AecBudgetResult(computed.buildingId, computed.buildingLabel, computed.rateSheet != null,
      computed.floorAreaM2, computed.grandTotalExVat, computed.grandTotalIncVat, computed.teamTotalIncVat(),
      computed.hiredTotalIncVat(), computed.totalMaterialsExVat, computed.totalMaterialsIncVat,
      computed.totalLabourExVat, computed.totalLabourIncVat, computed.account.items.length, unresolvedCount,
      reconciled, catalog != null, chapters, supplySummary));
  }

  public function exportSheets(request:AecExportSheetsRequest):Result<AecExportSheetsResult, CommandError> {
    if (request.output_path == null && request.output_dir == null) {
      return Err(CommandError("missing_output", 'Provide either "output_path" or "output_dir"'));
    }
    if (request.output_path != null && request.output_dir != null) {
      return Err(CommandError("ambiguous_output", 'Provide either "output_path" or "output_dir", not both'));
    }

    final plan = try loadPlan(request.path, request.source, request.source_path);
    final sheeted = plan.binding.value.sheet.length > 0 ? plan
      : try DrawingSet.createDeliverySet(plan).mapErr(msg -> CommandError("drawing_set_failed", msg));

    final allDefs = sheeted.binding.value.sheet;
    final selectedDefs:Array<SheetInput> = if (request.sheet_id != null) {
      final wanted = request.sheet_id;
      final byId = allDefs.find(s -> s.header.id == wanted);
      final found = byId ?? allDefs.find(s -> s.number == wanted);
      if (found == null) return Err(CommandError("unknown_sheet", 'Unknown sheet "$wanted"'));
      [found];
    } else {
      allDefs.copy();
    };
    if (selectedDefs.length == 0) return Err(CommandError("no_sheets", "No sheets available to export"));

    final pages:Array<Sheet> = [];
    final sheetIds:Array<String> = [];
    final sheetNumbers:Array<String> = [];
    for (def in selectedDefs) {
      final key = def.header.id ?? "";
      final page = try Sheets.compose(sheeted, key)
        .mapErr(msg -> CommandError("sheet_compose_failed", 'Sheet ${def.number}: $msg'));
      final issue = page.problem();
      if (issue != "") return Err(CommandError("sheet_invalid", 'Sheet ${def.number}: $issue'));
      pages.push(page);
      sheetIds.push(page.id);
      sheetNumbers.push(def.number);
    }

    final fmt = request.format.toLowerCase();
    final files:Array<String> = [];
    final outputPath = request.output_path;
    final outputDir = request.output_dir;

    if (fmt == "pdf") {
      final dest = if (outputPath != null) {
        final resolved = HxonInput.absolutePath(outputPath);
        try ensureParentDir(resolved);
        resolved;
      } else {
        final dir = HxonInput.absolutePath(outputDir ?? ".");
        try ensureDir(dir);
        final stem = request.sheet_id != null ? sheetFileStem(selectedDefs[0], 0) : "drawings";
        Path.of(dir).join('$stem.pdf').toString();
      };
      try SheetPdf.write(pages, dest).mapErr(msg -> CommandError("export_failed", msg));
      files.push(dest);
    } else if (fmt == "svg" || fmt == "dxf") {
      if (outputPath != null) {
        if (pages.length != 1) {
          return Err(CommandError("multiple_sheets",
            'Format "$fmt" writes one file per sheet; pass "output_dir" for ${pages.length} sheets or specify "sheet_id"'));
        }
        final resolved = HxonInput.absolutePath(outputPath);
        try ensureParentDir(resolved);
        try writeSingleSheet(pages[0], fmt, resolved);
        files.push(resolved);
      } else {
        final dir = HxonInput.absolutePath(outputDir ?? ".");
        try ensureDir(dir);
        final usedNames:Map<String, Bool> = [];
        for (i in 0...pages.length) {
          var stem = sheetFileStem(selectedDefs[i], i);
          if (usedNames.exists(stem)) stem = '$stem-${i + 1}';
          usedNames.set(stem, true);
          final dest = Path.of(dir).join('$stem.$fmt').toString();
          try writeSingleSheet(pages[i], fmt, dest);
          files.push(dest);
        }
      }
    } else {
      return Err(CommandError("invalid_format", 'Unsupported export format "${request.format}"'));
    }

    return Ok(AecExportSheetsResult(fmt, pages.length, sheetIds, sheetNumbers, files));
  }

  public function exportIfc(request:AecExportIfcRequest):Result<AecExportIfcResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final building = plan.building;
    final ifcText = try IfcExporter.exportBuilding(building)
      .mapErr(msg -> CommandError("ifc_export_failed", msg));

    var wallCount = 0;
    var openingCount = 0;
    for (level in building.storeys) {
      wallCount += level.walls.length;
      for (wall in level.walls) openingCount += wall.openings.length;
      for (poly in level.polygons) {
        for (part in poly.parts) {
          if (!part.floor) wallCount++;
          openingCount += part.openings.length;
        }
      }
    }

    final byteLength = ifcText.byteLength();
    final outputPath = request.output_path;
    if (outputPath != null) {
      final resolved = HxonInput.absolutePath(outputPath);
      try ensureParentDir(resolved);
      try Files.writeAtomicText(resolved, ifcText)
        .mapErr(e -> CommandError("export_failed", 'Cannot save IFC: ${e.describe()}'));
      return Ok(AecExportIfcResult(building.id, building.label, resolved, byteLength, building.storeys.length,
        wallCount, openingCount, null));
    }
    return Ok(AecExportIfcResult(building.id, building.label, null, byteLength, building.storeys.length,
      wallCount, openingCount, ifcText));
  }

  public function exportPackage(request:AecExportPackageRequest):Result<AecExportPackageResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final catalog = try loadCatalog(request.catalog_path);

    var includePdf = true;
    var includeSvg = true;
    var includeDxf = true;
    var includeIfc = true;
    final requestedFormats = request.formats;
    if (requestedFormats != null && requestedFormats.length > 0) {
      includePdf = false;
      includeSvg = false;
      includeDxf = false;
      includeIfc = false;
      for (raw in requestedFormats) {
        switch raw.trim().toLowerCase() {
          case "pdf": includePdf = true;
          case "svg": includeSvg = true;
          case "dxf": includeDxf = true;
          case "ifc": includeIfc = true;
          default: return Err(CommandError("invalid_format", 'Unsupported package format "$raw"'));
        }
      }
    }

    final pkg = try HousingPackage.build(plan, "", catalog, includeSvg, includeDxf, includeIfc)
      .mapErr(msg -> CommandError("package_failed", msg));
    final outDir = HxonInput.absolutePath(request.output_dir);
    final written = try HousingPackage.savePackage(pkg, outDir, includePdf)
      .mapErr(msg -> CommandError("export_failed", msg));
    final check = try HouseCheck.read(plan).mapErr(msg -> CommandError("check_failed", msg));

    final budget = pkg.budget;
    final totalExVat:Null<Float> = round2(budget.grandTotalExVat);
    final totalIncVat:Null<Float> = round2(budget.grandTotalIncVat);
    final teamIncVat:Null<Float> = budget.rateSheet != null ? round2(budget.teamTotalIncVat()) : null;
    final hiredIncVat:Null<Float> = budget.rateSheet != null ? round2(budget.hiredTotalIncVat()) : null;
    final ok = check.problems.length == 0;
    final status = ok ? "ok" : '${check.problems.length} issue(s)';
    final summary = '${pkg.revision}: ${pkg.sheets.length} sheets and ${written.length} files in $outDir ($status)';

    return Ok(AecExportPackageResult(pkg.revision, outDir, pkg.sheets.length, written, totalExVat, totalIncVat,
      teamIncVat, hiredIncVat, ok, check.problems, summary));
  }

  public function siteCheck(request:AecSiteCheckRequest):Result<AecSiteCheckResult, CommandError> {
    final choice = try HxonInput.choose(request.path, request.source).mapErr(mapInputError);
    final doc = switch choice {
      case FromPath(p):
        try SiteDocument.load(HxonInput.absolutePath(p)).mapErr(msg -> CommandError("load_failed", msg));
      case FromSource(text):
        final srcPath = request.source_path == null ? "" : HxonInput.absolutePath(request.source_path);
        try SiteDocument.loadText(text, readFile, srcPath).mapErr(msg -> CommandError("load_failed", msg));
    };

    final check = SiteCheck.forDocument(doc);
    final budget = try SiteBudget.compute(doc).mapErr(msg -> CommandError("budget_failed", msg));

    final buildings = [
      for (b in doc.site.buildings) AecSiteBuilding(b.id, b.displayLabel(), b.x, b.y, b.elevation, b.rotationDeg,
        round3(b.footprintAreaM2()), round3(b.building.areaM2()))
    ];
    final ew = budget.earthworks;
    final earthworks = AecSiteEarthworks(ew.present, round3(ew.gradingCutM3), round3(ew.foundationExcavationM3),
      round3(ew.totalExcavationM3), round3(ew.formationFillM3), round3(ew.backfillM3), round3(ew.totalFillM3),
      round3(ew.buriedConcreteM3), round3(ew.channelCutM3), round3(ew.netBalanceM3), round3(ew.excavationAreaM2));

    return Ok(AecSiteCheckResult(doc.site.id, doc.site.label, buildings, check.problems,
      check.problems.length == 0, check.plotAreaM2 == null ? null : round3(check.plotAreaM2),
      check.buildableAreaM2 == null ? null : round3(check.buildableAreaM2), round3(check.totalFootprintM2),
      round3(check.totalFloorAreaM2), doc.site.siteCoverageRatio(), check.coveragePercent, check.floorAreaRatio,
      budget.totalSelfEur, budget.totalHiredEur, earthworks));
  }

  static function loadCatalog(catalogPath:Null<String>):Result<Null<SupplyCatalog>, CommandError> {
    if (catalogPath == null) return Ok(null);
    final resolvedCatalog = HxonInput.absolutePath(catalogPath);
    final text = try readFile(resolvedCatalog).mapErr(msg -> CommandError("catalog_load_failed", msg));
    final catalog = try SupplyCatalog.load(text, readFile, resolvedCatalog)
      .mapErr(msg -> CommandError("catalog_load_failed", msg));
    return Ok(catalog);
  }

  static function mapInputError(error:HxonInputError):CommandError return switch error {
    case MissingInput: CommandError("missing_input", HxonInput.describeError(error));
    case AmbiguousInput: CommandError("ambiguous_input", HxonInput.describeError(error));
    case ReadFailed(_, _): CommandError("load_failed", HxonInput.describeError(error));
  };

  static function loadPlan(path:Null<String>, source:Null<String>,
      sourcePath:Null<String>):Result<Plan, CommandError> {
    final choice = try HxonInput.choose(path, source).mapErr(mapInputError);
    try {
      return switch choice {
        case FromPath(p):
          final resolved = HxonInput.absolutePath(p);
          final variant = try DocumentVariant.load(resolved).mapErr(msg -> CommandError("load_failed", msg));
          if (variant != null) {
            FramingPipeline.loadWithImports(variant.source, readFile, resolved)
              .mapErr(msg -> CommandError("load_failed", variant.explain(msg)));
          } else {
            FramingPipeline.loadFile(resolved).mapErr(msg -> CommandError("load_failed", msg));
          }
        case FromSource(text):
          if (sourcePath != null) {
            FramingPipeline.loadWithImports(text, readFile, HxonInput.absolutePath(sourcePath))
              .mapErr(msg -> CommandError("load_failed", msg));
          } else {
            FramingPipeline.load(text).mapErr(msg -> CommandError("load_failed", msg));
          }
      };
    } catch (error:Exception) {
      return Err(CommandError("load_failed", error.message));
    }
  }

  static function resolveManufacturing(framing:ResolvedFraming):Result<ManufacturingAudit, CommandError> {
    try {
      return Ok(ManufacturingAudit.resolve(framing));
    } catch (error:Exception) {
      return Err(CommandError("framing_audit_failed", error.message));
    }
  }

  static function writeSingleSheet(page:Sheet, format:String, destination:String):Result<Void, CommandError> {
    return switch format {
      case "svg":
        if (!destination.toLowerCase().endsWith(".svg")) {
          return Err(CommandError("invalid_output", 'Choose a filename ending in .svg (got "$destination")'));
        }
        final svg = try SheetSvg.render(page).mapErr(msg -> CommandError("export_failed", msg));
        Files.writeAtomicText(destination, svg)
          .mapErr(e -> CommandError("export_failed", 'Cannot save SVG: ${e.describe()}'));
      case "dxf":
        SheetDxf.write(page, destination).mapErr(msg -> CommandError("export_failed", msg));
      default:
        Err(CommandError("invalid_format", 'Unsupported single-sheet format "$format"'));
    };
  }

  static function ensureDir(dir:String):Result<Void, CommandError>
    return Files.createDirectory(Path.of(dir))
      .mapErr(e -> CommandError("io_failed", 'Cannot create directory "$dir": ${e.describe()}'));

  static function ensureParentDir(filePath:String):Result<Void, CommandError> {
    final parent = Path.of(filePath).parent();
    return parent == null ? Ok() : ensureDir(parent.toString());
  }

  static function sheetFileStem(def:SheetInput, index:Int):String {
    final number = sanitizeSegment(def.number);
    final id = sanitizeSegment(def.header.id ?? "");
    if (number != "" && id != "" && number.toLowerCase() != id.toLowerCase()) return '$number-$id';
    if (number != "") return number;
    if (id != "") return id;
    return 'sheet-${index + 1}';
  }

  static function sanitizeSegment(raw:String):String {
    final out = StringBuilder();
    var lastDash = false;
    for (cp in raw.trim().codePoints()) {
      final keep = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code) || cp == "_".code;
      if (keep) {
        out.append(String.fromCharCode(cp));
        lastDash = false;
      } else if (!lastDash && out.length > 0) {
        out.append("-");
        lastDash = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("-")) result = result.removeSuffix("-");
    return result;
  }

  static function readFile(path:String):Result<String, String>
    return Files.readText(path).mapErr(e -> 'Cannot read $path: ${e.describe()}');

  static function round2(v:Float):Float return v.roundTo(2);
  static function round3(v:Float):Float return v.roundTo(3);
}
