import McpSession.absolute;
import archkit.BuildingInput.SheetInput;
import archkit.DrawingSet;
import archkit.Plan;
import archkit.ServiceReview;
import archkit.Sheets;
import codes.pt.Rule.RuleResult;
import codes.pt.Rule.RuleStatus;
import deliverykit.BuildingBudget;
import deliverykit.HouseCheck;
import deliverykit.SiteBudget;
import deliverykit.SiteCheck;
import deliverykit.SiteDocument;
import drawingkit.Sheet;
import drawingkit.SheetDxf;
import drawingkit.SheetPdf;
import drawingkit.SheetSvg;
import framingkit.ConnectionAudit;
import framingkit.ManufacturingAudit;
import framingkit.ResolvedFraming;
import framingkit.authoring.FramingAuthoring;
import framingkit.authoring.FramingPipeline;
import materia.commands.CommandError;
import projectkit.authoring.DocumentVariant;
import std.fs.Files;
import std.fs.Path;
import std.rpc.ServiceDispatch;
import std.text.StringBuilder;
import std.time.DateTime;
import supplykit.SupplyCatalog;
import supplykit.SupplyPlan;

/** Parameters for `aec.check_house`. Provide either `path` or `source`. */
@:wire struct AecCheckHouseRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
}

@:wire struct AecBuildingSummary {
  public final id:String;
  public final label:String;
  public final storeys:Int;
  public final spaces:Int;
  public final total_floor_area_m2:Float;
  public final walls:Int;
  public final openings:Int;
  public final roofs:Int;
}

@:wire struct AecFramingHosts {
  public final total:Int;
  public final walls:Int;
  public final floors:Int;
  public final cassettes:Int;
  public final general_roofs:Int;
  public final purlins:Int;
}

@:wire struct AecFramingSummary {
  public final member_count:Int;
  public final shop_member_count:Int;
  public final roof_member_count:Int;
  public final total_steel_kg:Float;
  public final shop_steel_kg:Float;
  public final roof_steel_kg:Float;
  public final hosts:AecFramingHosts;
}

@:wire struct AecServiceClashItem {
  public final run:String;
  public final segment:Int;
  public final other:String;
  public final overlap_mm:Float;
}

@:wire struct AecClashesSummary {
  public final count:Int;
  public final items:Array<AecServiceClashItem>;
}

@:wire struct AecAuditFinding {
  public final severity:String;
  public final code:String;
  public final host:String;
  public final member:String;
  public final connection:String;
  public final detail:String;
}

@:wire struct AecSteelAuditSummary {
  public final errors:Int;
  public final warnings:Int;
  public final verified_pins:Int;
  public final summary:String;
  public final findings:Array<AecAuditFinding>;
}

@:wire struct AecCodeRuleItem {
  public final rule:String;
  public final subject:String;
  public final found:String;
  public final required:String;
  public final status:String;
  public final law:String;
  public final article:String;
}

@:wire struct AecCodesPtSummary {
  public final total:Int;
  public final passed:Int;
  public final failed:Int;
  public final review:Int;
  public final items:Array<AecCodeRuleItem>;
}

/** Structured result returned by `aec.check_house`. */
@:wire struct AecCheckHouseResult {
  public final building:AecBuildingSummary;
  public final framing:AecFramingSummary;
  public final clashes:AecClashesSummary;
  public final steel_audit:AecSteelAuditSummary;
  public final codes_pt:AecCodesPtSummary;
  public final problems:Array<String>;
  public final ok:Bool;
}

/** Parameters for `aec.budget`. Provide either `path` or `source`. */
@:wire struct AecBudgetRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Optional path to a `SupplyCatalog` `.hxon` file for catalog-backed pricing and supply-plan comparison. */
  @:minLength(1) public final catalog_path:Null<String> = null;
}

@:wire struct AecBudgetChapter {
  public final id:String;
  public final title:String;
  public final line_count:Int;
  public final materials_ex_vat:Float;
  public final materials_inc_vat:Float;
  public final labour_ex_vat:Float;
  public final labour_inc_vat:Float;
  public final total_ex_vat:Float;
  public final total_inc_vat:Float;
}

@:wire struct AecSupplyPlanSummary {
  public final parts:Int;
  public final items:Int;
  public final uncovered_count:Int;
  public final unused_count:Int;
  public final chosen_total_inc_vat:Float;
}

/** Structured result returned by `aec.budget`. */
@:wire struct AecBudgetResult {
  public final building_id:String;
  public final building_label:String;
  public final is_residential:Bool;
  public final floor_area_m2:Float;
  public final grand_total_ex_vat:Float;
  public final grand_total_inc_vat:Float;
  public final team_total_inc_vat:Float;
  public final hired_total_inc_vat:Float;
  public final total_materials_ex_vat:Float;
  public final total_materials_inc_vat:Float;
  public final total_labour_ex_vat:Float;
  public final total_labour_inc_vat:Float;
  public final accounted_count:Int;
  public final unresolved_count:Int;
  public final reconciled:Bool;
  public final catalog_applied:Bool;
  public final chapters:Array<AecBudgetChapter>;
  public final supply_plan:Null<AecSupplyPlanSummary>;
}

/** Parameters for `aec.export_sheets`. Provide `path` or `source`, plus `output_path` or `output_dir`. */
@:wire struct AecExportSheetsRequest {
  /** Path to a building `.hxon` file (or variant). */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline building `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve `import` directives when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
  /** Destination file path (for multi-page PDF or single-sheet PDF/SVG/DXF). */
  @:minLength(1) public final output_path:Null<String> = null;
  /** Destination directory for per-sheet SVG/DXF exports or `drawings.pdf`. */
  @:minLength(1) public final output_dir:Null<String> = null;
  /** Export format: `"pdf"`, `"svg"`, or `"dxf"`. */
  @:pattern("^(pdf|svg|dxf|PDF|SVG|DXF)$") public final format:String;
  /** Optional sheet ID or sheet number (e.g. `"A101"`) to export a single sheet instead of the full set. */
  @:minLength(1) public final sheet_id:Null<String> = null;
}

/** Structured result returned by `aec.export_sheets`. */
@:wire struct AecExportSheetsResult {
  public final format:String;
  public final sheet_count:Int;
  public final sheet_ids:Array<String>;
  public final sheet_numbers:Array<String>;
  public final files:Array<String>;
}

/** Parameters for `aec.site_check`. Provide either `path` or `source`. */
@:wire struct AecSiteCheckRequest {
  /** Path to a multi-building `Site` `.hxon` file. */
  @:minLength(1) public final path:Null<String> = null;
  /** Inline `Site` `.hxon` source text. */
  @:minLength(1) public final source:Null<String> = null;
  /** Optional virtual file path used to resolve relative building `source` paths when `source` is provided. */
  @:minLength(1) public final source_path:Null<String> = null;
}

@:wire struct AecSiteBuilding {
  public final id:String;
  public final label:String;
  /** Site X coordinate in millimetres. */
  public final x:Float;
  /** Site Y coordinate in millimetres. */
  public final y:Float;
  /** Site elevation (Z) in millimetres. */
  public final z:Float;
  /** Counterclockwise rotation in degrees. */
  public final yaw:Float;
  public final footprint_m2:Float;
  public final floor_area_m2:Float;
}

@:wire struct AecSiteEarthworks {
  public final present:Bool;
  public final grading_cut_m3:Float;
  public final foundation_excavation_m3:Float;
  public final total_excavation_m3:Float;
  public final formation_fill_m3:Float;
  public final backfill_m3:Float;
  public final total_fill_m3:Float;
  public final buried_concrete_m3:Float;
  public final channel_cut_m3:Float;
  public final net_balance_m3:Float;
  public final excavation_area_m2:Float;
}

/** Structured result returned by `aec.site_check`. */
@:wire struct AecSiteCheckResult {
  public final site_id:String;
  public final site_label:String;
  public final buildings:Array<AecSiteBuilding>;
  public final problems:Array<String>;
  public final ok:Bool;
  public final plot_area_m2:Null<Float>;
  public final buildable_area_m2:Null<Float>;
  public final total_footprint_m2:Float;
  public final total_floor_area_m2:Float;
  public final coverage_ratio:Null<Float>;
  public final coverage_percent:Null<Float>;
  public final floor_area_ratio:Null<Float>;
  public final budget_inc_vat:Float;
  public final budget_hired_inc_vat:Float;
  public final earthworks:AecSiteEarthworks;
}

/** Headless AEC analysis, budgeting, sheet export, and multi-building site verification commands. */
interface AecCommandService {
  /**
   * Run full headless house verification on a building `.hxon` file or source: structural framing,
   * MEP clash review, steel connection audit, and Portuguese building code (`codes-pt`) compliance.
   */
  @:readOnly
  @:name("aec.check_house")
  public function checkHouse(request:AecCheckHouseRequest):Result<AecCheckHouseResult, CommandError>;

  /**
   * Compute a reconciled materials + waste + labour building budget (and residential team-vs-hired
   * rate-sheet totals when applicable), with optional `SupplyCatalog` pricing and supply-plan comparison.
   */
  @:readOnly
  @:name("aec.budget")
  public function budget(request:AecBudgetRequest):Result<AecBudgetResult, CommandError>;

  /**
   * Compose and export architectural delivery sheets to `.pdf`, `.svg`, or `.dxf` (auto-generating
   * a delivery drawing set when the building has no authored sheets).
   */
  @:name("aec.export_sheets")
  public function exportSheets(request:AecExportSheetsRequest):Result<AecExportSheetsResult, CommandError>;

  /**
   * Load and verify a multi-building `Site` `.hxon` document: placed buildings, setbacks, conflicts,
   * access corridors, earthworks balance, coverage ratio, and reconciled site-wide budget.
   */
  @:readOnly
  @:name("aec.site_check")
  public function siteCheck(request:AecSiteCheckRequest):Result<AecSiteCheckResult, CommandError>;
}

function aecCommands(handler:AecCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<AecCommandService>(handler);

class AecCommandHandler implements AecCommandService {
  public function new() {}

  public function checkHouse(request:AecCheckHouseRequest):Result<AecCheckHouseResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final building = plan.building;

    final houseCheck = try HouseCheck.read(plan).mapErr(msg -> CommandError("check_failed", msg));
    var framing:ResolvedFraming;
    try {
      framing = new ResolvedFraming(building);
    } catch (error:Exception) {
      return Err(CommandError("framing_failed", error.message));
    }
    final mfgAudit = try resolveManufacturing(framing);
    final clashList = try ServiceReview.clashes(plan, FramingAuthoring.extension())
      .mapErr(msg -> CommandError("clash_check_failed", msg));
    final steelAudit = new ConnectionAudit(framing);
    final codeResults = try RuleResult.all(plan).mapErr(msg -> CommandError("codes_pt_failed", msg));

    var spaces = 0;
    var walls = 0;
    var openings = 0;
    for (level in building.storeys) {
      spaces += level.spaces.length + level.polygons.length;
      walls += level.walls.length;
      for (wall in level.walls) openings += wall.openings.length;
      for (poly in level.polygons) for (part in poly.parts) openings += part.openings.length;
    }

    final buildingSummary = new AecBuildingSummary(building.id, building.label, building.storeys.length, spaces,
      round3(building.areaM2()), walls, openings, building.roofs.length);

    final hosts = new AecFramingHosts(framing.hosts().length, framing.walls.length, framing.floors.length,
      framing.cassettes.length, framing.generalRoofs.length, framing.purlins.length);
    final framingSummary = new AecFramingSummary(mfgAudit.totalMembers(), mfgAudit.members, mfgAudit.roofMembers,
      round3(mfgAudit.totalKg()), round3(mfgAudit.kg), round3(mfgAudit.roofKg), hosts);

    final clashItems = [
      for (c in clashList) new AecServiceClashItem(c.run, c.segment, c.other, round3(c.overlap))
    ];
    final clashesSummary = new AecClashesSummary(clashItems.length, clashItems);

    final auditFindings = [
      for (f in steelAudit.findings) new AecAuditFinding(f.severity, f.code, f.host, f.member, f.connection, f.detail)
    ];
    final steelAuditSummary = new AecSteelAuditSummary(steelAudit.errors, steelAudit.reviews, steelAudit.verifiedPins,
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
          flaggedRules.push(new AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
        case Review:
          review++;
          flaggedRules.push(new AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
        default:
          review++;
          flaggedRules.push(new AecCodeRuleItem(r.rule, r.subject, r.found, r.required, r.status, r.law.title,
            r.article));
      }
    }
    final codesPtSummary = new AecCodesPtSummary(codeResults.length, passed, failed, review, flaggedRules);

    return Ok(new AecCheckHouseResult(buildingSummary, framingSummary, clashesSummary, steelAuditSummary,
      codesPtSummary, houseCheck.problems, houseCheck.problems.length == 0));
  }

  public function budget(request:AecBudgetRequest):Result<AecBudgetResult, CommandError> {
    final plan = try loadPlan(request.path, request.source, request.source_path);
    final catalog:Null<SupplyCatalog> = if (request.catalog_path != null) {
      final resolvedCatalog = absolute(request.catalog_path);
      final text = try readFile(resolvedCatalog).mapErr(msg -> CommandError("catalog_load_failed", msg));
      try SupplyCatalog.load(text, readFile, resolvedCatalog).mapErr(msg -> CommandError("catalog_load_failed", msg));
    } else {
      null;
    };

    final computed = try BuildingBudget.compute(plan, null, catalog)
      .mapErr(msg -> CommandError("budget_failed", msg));

    final chapters = [
      for (c in computed.byCategory) new AecBudgetChapter(c.category.rawValue, c.title, c.lineCount, c.materialsExVat,
        c.materialsIncVat, c.labourExVat, c.labourIncVat, c.totalExVat, c.totalIncVat)
    ];

    var supplySummary:Null<AecSupplyPlanSummary> = null;
    if (catalog != null) {
      final measures = switch computed.supplies(plan) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (measures != null) {
        switch SupplyPlan.read(catalog, measures, DateTime.now()) {
          case Ok(supplyPlan):
            var itemCount = 0;
            var chosenTotal = 0.0;
            for (part in supplyPlan.parts) {
              for (entry in part.items) {
                itemCount++;
                final best = entry.supply.chosen();
                if (best != null) chosenTotal += best.total();
              }
            }
            supplySummary = new AecSupplyPlanSummary(supplyPlan.parts.length, itemCount, supplyPlan.uncovered.length,
              supplyPlan.unused.length, round2(chosenTotal));
          case Err(_):
        }
      }
    }

    final unresolvedCount = computed.account.unresolved().length;
    final reconciled = computed.account.verify().isOk() && unresolvedCount == 0;

    return Ok(new AecBudgetResult(computed.buildingId, computed.buildingLabel, computed.rateSheet != null,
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
      final page = try Sheets.compose(sheeted, key, null, FramingAuthoring.extension())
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
        final resolved = absolute(outputPath);
        try ensureParentDir(resolved);
        resolved;
      } else {
        final dir = absolute(outputDir ?? ".");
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
        final resolved = absolute(outputPath);
        try ensureParentDir(resolved);
        try writeSingleSheet(pages[0], fmt, resolved);
        files.push(resolved);
      } else {
        final dir = absolute(outputDir ?? ".");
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

    return Ok(new AecExportSheetsResult(fmt, pages.length, sheetIds, sheetNumbers, files));
  }

  public function siteCheck(request:AecSiteCheckRequest):Result<AecSiteCheckResult, CommandError> {
    if (request.path == null && request.source == null) {
      return Err(CommandError("missing_input", 'Provide either "path" or "source"'));
    }
    if (request.path != null && request.source != null) {
      return Err(CommandError("ambiguous_input", 'Provide either "path" or "source", not both'));
    }

    final doc = if (request.path != null) {
      try SiteDocument.load(absolute(request.path)).mapErr(msg -> CommandError("load_failed", msg));
    } else {
      final srcPath = request.source_path == null ? "" : absolute(request.source_path);
      try SiteDocument.loadText(request.source ?? "", readFile, srcPath)
        .mapErr(msg -> CommandError("load_failed", msg));
    };

    final check = SiteCheck.forDocument(doc);
    final budget = try SiteBudget.compute(doc).mapErr(msg -> CommandError("budget_failed", msg));

    final buildings = [
      for (b in doc.site.buildings) new AecSiteBuilding(b.id, b.displayLabel(), b.x, b.y, b.elevation, b.rotationDeg,
        round3(b.footprintAreaM2()), round3(b.building.areaM2()))
    ];
    final ew = budget.earthworks;
    final earthworks = new AecSiteEarthworks(ew.present, round3(ew.gradingCutM3), round3(ew.foundationExcavationM3),
      round3(ew.totalExcavationM3), round3(ew.formationFillM3), round3(ew.backfillM3), round3(ew.totalFillM3),
      round3(ew.buriedConcreteM3), round3(ew.channelCutM3), round3(ew.netBalanceM3), round3(ew.excavationAreaM2));

    return Ok(new AecSiteCheckResult(doc.site.id, doc.site.label, buildings, check.problems,
      check.problems.length == 0, check.plotAreaM2 == null ? null : round3(check.plotAreaM2),
      check.buildableAreaM2 == null ? null : round3(check.buildableAreaM2), round3(check.totalFootprintM2),
      round3(check.totalFloorAreaM2), doc.site.siteCoverageRatio(), check.coveragePercent, check.floorAreaRatio,
      budget.totalSelfEur, budget.totalHiredEur, earthworks));
  }

  static function loadPlan(path:Null<String>, source:Null<String>,
      sourcePath:Null<String>):Result<Plan, CommandError> {
    if (path == null && source == null) {
      return Err(CommandError("missing_input", 'Provide either "path" or "source"'));
    }
    if (path != null && source != null) {
      return Err(CommandError("ambiguous_input", 'Provide either "path" or "source", not both'));
    }
    try {
      if (path != null) {
        final resolved = absolute(path);
        final variant = try DocumentVariant.load(resolved).mapErr(msg -> CommandError("load_failed", msg));
        if (variant != null) {
          return FramingPipeline.loadWithImports(variant.source, readFile, resolved)
            .mapErr(msg -> CommandError("load_failed", variant.explain(msg)));
        }
        return FramingPipeline.loadFile(resolved).mapErr(msg -> CommandError("load_failed", msg));
      }
      final text = source ?? "";
      if (sourcePath != null) {
        return FramingPipeline.loadWithImports(text, readFile, absolute(sourcePath))
          .mapErr(msg -> CommandError("load_failed", msg));
      }
      return FramingPipeline.load(text).mapErr(msg -> CommandError("load_failed", msg));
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
    final out = new StringBuilder();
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

  static function round2(v:Float):Float return Math.fround(v * 100.0) / 100.0;
  static function round3(v:Float):Float return Math.fround(v * 1000.0) / 1000.0;
}
