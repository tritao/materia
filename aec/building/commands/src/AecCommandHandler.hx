package materia.building.commands;

import materia.framing.authoring.FramingPipeline;
import materia.building.delivery.AecBuildingDefaults;
import materia.arch.BuildingSheetInput.SheetInput;
import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.ServiceReview;
import materia.arch.Sheets;
import materia.bim.IfcExporter;
import materia.bim.IfcReader.IfcIssueKind;
import materia.bim.IfcReader.IfcIssueSeverity;
import materia.bim.IfcReader;
import materia.building.BuildingBudget;
import materia.building.BuildingCheck;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.building.delivery.BuildingPackage;
import materia.building.delivery.BuildingPackage.BuildingPackageOptions;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.building.commands.AecCommandService;
import materia.building.commands.AecVerificationGate.AecVerifyRequest;
import materia.building.commands.AecVerificationGate.AecVerifyResult;
import materia.codes.pt.Rule.RuleResult;
import materia.codes.pt.Rule.RuleStatus;
import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.framing.ConnectionAudit;
import materia.framing.ManufacturingAudit;
import materia.framing.ResolvedFraming;
import haxeon.mcp.CommandError;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.project.HxonInput;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;
import std.time.DateTime;
import materia.supply.SupplyPlan;

/** Headless AEC verification, budgeting, sheet export, shaded rendering, and multi-building site command handler. */
class AecCommandHandler implements AecCommandService {
  final renderBackend:Null<ShadedMeshRenderBackend>;

  public function new(?renderBackend:ShadedMeshRenderBackend) {
    this.renderBackend = renderBackend;
  }

  public function checkHouse(request:AecCheckHouseRequest):Result<AecCheckHouseResult, CommandError> {
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
    final building = plan.building;

    final houseCheck = try BuildingCheck.read(plan,
      domains: AecBuildingDefaults.domains()).mapErr(msg -> CommandError("check_failed", msg));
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
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
    final catalog = try AecDocumentLoader.catalog(request.catalog_path);

    final computed = try BuildingBudget.compute(plan, null, catalog, domains: AecBuildingDefaults.domains())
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

    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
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
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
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

  public function inspectIfc(request:AecInspectIfcRequest):Result<AecInspectIfcResult, CommandError> {
    final choice = try HxonInput.choose(request.path, request.source).mapErr(AecDocumentLoader.inputError);
    final source = switch choice {
      case FromPath(p):
        try AecDocumentLoader.readFile(HxonInput.absolutePath(p))
          .mapErr(msg -> CommandError("load_failed", msg));
      case FromSource(text):
        text;
    };

    final doc = switch IfcReader.parse(source) {
      case Ok(parsed): parsed;
      case Err(err):
        final diag = AecIfcDiagnostic("error", "parse_error", null, err.message);
        return Ok(AecInspectIfcResult(false, "", "", "", "", "", 0, null, 0, 0, 0, [], 0, [], 0, 0, 1, 0, [diag]));
    };

    final issues = doc.validate();
    var errorCount = 0;
    var warningCount = 0;
    final diagnostics:Array<AecIfcDiagnostic> = [];
    for (issue in issues) {
      final sev = switch issue.severity {
        case Error:
          errorCount++;
          "error";
        case Warning:
          warningCount++;
          "warning";
      };
      diagnostics.push(AecIfcDiagnostic(sev, ifcIssueKindName(issue.kind), issue.entityId, issue.message));
    }

    final typeCounts = Map<String, Int>();
    for (el in doc.elements) {
      typeCounts.set(el.entityType, (typeCounts.get(el.entityType) ?? 0) + 1);
    }
    final elementCounts:Array<AecIfcElementCount> = [
      for (entityType => count in typeCounts) AecIfcElementCount(entityType, count)
    ];
    elementCounts.sort((a, b) -> std.Comparison.compare(a.entity_type, b.entity_type));

    final storeyNames = [for (s in doc.storeys) s.name];
    final psetCount = doc.entitiesOfType("IFCPROPERTYSET").length;
    final qtoCount = doc.entitiesOfType("IFCELEMENTQUANTITY").length;
    final ok = errorCount == 0 && (!request.strict_warnings || warningCount == 0);

    return Ok(AecInspectIfcResult(ok, doc.schema(), doc.header.fileName, doc.header.authors.join(", "),
      doc.header.organizations.join(", "), doc.header.originatingSystem, doc.entityCount(),
      doc.project?.name, doc.sites.length, doc.buildings.length, doc.storeys.length,
      storeyNames, doc.elements.length, elementCounts, psetCount, qtoCount, errorCount, warningCount, diagnostics));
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

  public function exportMillwork(request:AecExportMillworkRequest):Result<AecExportMillworkResult, CommandError> {
    final holdDown = try BuildingMillwork.parseCncHoldDown(request.cnc_hold_down ?? "")
      .mapErr(msg -> CommandError("invalid_cnc_options", msg));
    final cnc = CncExportOptions(dialect: request.cnc_dialect?.trim() ?? "", bores: request.cnc_bores == true,
      holdDown:);
    _ = try cnc.resolveProfile().mapErr(msg -> CommandError("invalid_cnc_options", msg));
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
    final building = plan.building;
    final report = try analyzeMillwork(plan).mapErr(msg -> CommandError("millwork_failed", msg));
    final outDir = HxonInput.absolutePath(request.output_dir);
    try ensureDir(outDir);

    final written:Array<String> = [];
    for (entry in BuildingMillwork.exportFiles(report, cnc)) {
      final dest = Path.of(outDir).join(entry.name).toString();
      try ensureParentDir(dest);
      try Files.writeAtomicText(dest, entry.content)
        .mapErr(e -> CommandError("export_failed", 'Cannot save ${entry.name}: ${e.describe()}'));
      written.push(dest);
    }

    return Ok(AecExportMillworkResult(building.id, building.label, outDir, report.hasMillwork(),
      report.units.length, report.panelCount(), report.sheetCount(), round2(report.utilizationPercent()),
      report.hardware.items.length, round2(report.hardware.totalEdgeBandingM), report.mepErrorCount(),
      report.mepWarningCount(), written, BuildingMillwork.summaryMarkdown(report)));
  }

  public function exportPackage(request:AecExportPackageRequest):Result<AecExportPackageResult, CommandError> {
    final holdDown = try BuildingMillwork.parseCncHoldDown(request.cnc_hold_down ?? "")
      .mapErr(msg -> CommandError("invalid_cnc_options", msg));
    final cnc = CncExportOptions(dialect: request.cnc_dialect?.trim() ?? "", bores: request.cnc_bores == true,
      holdDown:);
    _ = try cnc.resolveProfile().mapErr(msg -> CommandError("invalid_cnc_options", msg));
    final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
    final catalog = try AecDocumentLoader.catalog(request.catalog_path);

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

    final pkg = try BuildingPackage.build(plan,
      BuildingPackageOptions(catalog:, includeSvg:, includeDxf:, includeIfc:, cnc:))
      .mapErr(msg -> CommandError("package_failed", msg));
    final outDir = HxonInput.absolutePath(request.output_dir);
    final written = try BuildingPackage.savePackage(pkg, outDir, includePdf)
      .mapErr(msg -> CommandError("export_failed", msg));
    final check = try BuildingCheck.read(plan,
      domains: AecBuildingDefaults.domains()).mapErr(msg -> CommandError("check_failed", msg));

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
    final doc = try AecDocumentLoader.site(request.path, request.source, request.source_path);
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

  public function verify(request:AecVerifyRequest):Result<AecVerifyResult, CommandError>
    return AecVerificationGate.verify(request);

  public function render(request:AecRenderRequest):Result<AecRenderResult, CommandError> {
    final isSite = AecDocumentLoader.isSiteInput(request.path, request.source);
    final kind = isSite ? "site" : "building";
    var targetId = "";
    var targetLabel = "";
    final items = if (isSite) {
      final doc = try AecDocumentLoader.site(request.path, request.source, request.source_path);
      targetId = doc.site.id;
      targetLabel = doc.site.label;
      AecSceneRender.siteToShadedItems(doc, request.include_framing ?? false, request.include_services ?? false);
    } else {
      final plan = try AecDocumentLoader.plan(request.path, request.source, request.source_path);
      targetId = plan.building.id;
      targetLabel = plan.building.label;
      AecSceneRender.planToShadedItems(plan, request.include_framing ?? true, request.include_services ?? true);
    };
    final opts:ShadedRenderOptions = {
      width: request.width,
      height: request.height,
      views: request.views,
      azimuthDeg: request.azimuth_deg,
      elevationDeg: request.elevation_deg,
      sectionAxis: request.section_axis,
      sectionOffsetMm: request.section_offset_mm,
      showEdges: request.show_edges,
      showAxes: request.show_axes,
      showLabels: request.show_labels,
      background: request.background,
      backend: request.backend,
      perspective: request.perspective,
      showGrid: request.show_grid
    };
    final rendered = try ShadedMeshRenderer.renderWithBackend(items, opts, renderBackend)
      .mapErr(msg -> CommandError("render_failed", msg));
    _ = try ensureParentDir(request.output_path);
    if (Files.writeAtomic(request.output_path, rendered.png) is Err(error)) {
      return Err(CommandError("io_failed", 'Cannot write "${request.output_path}": ${error.describe()}'));
    }
    return Ok(AecRenderResult(kind, targetId, targetLabel, request.output_path, rendered.width, rendered.height,
      rendered.png.length, rendered.views, rendered.triangleCount, rendered.bodyCount));
  }

  static function analyzeMillwork(plan:Plan):Result<materia.cabinetry.BuildingMillwork.BuildingMillworkReport, String> {
    try {
      return Ok(BuildingMillwork.analyze(plan, framing: FramingPipeline.extension()));
    } catch (error:Exception) {
      return Err(error.message);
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

  static function ensureDir(dir:String):Result<Void, CommandError> {
    if (dir == "" || dir == "." || Files.metadata(dir).isOk()) return Ok();
    final parent = Path.of(dir).parent();
    if (parent != null) {
      final pStr = parent.toString();
      if (pStr != "" && pStr != dir && !Files.metadata(pStr).isOk()) _ = try ensureDir(pStr);
    }
    return switch Files.createDirectory(Path.of(dir)) {
      case Ok(_): Ok();
      case Err(e):
        Files.metadata(dir).isOk()
          ? Ok() : Err(CommandError("io_failed", 'Cannot create directory "$dir": ${e.describe()}'));
    };
  }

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
      } else if (!lastDash && out.byteLength() > 0) {
        out.append("-");
        lastDash = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("-")) result = result.removeSuffix("-");
    return result;
  }

  static function round2(v:Float):Float return v.roundTo(2);
  static function round3(v:Float):Float return v.roundTo(3);
}
