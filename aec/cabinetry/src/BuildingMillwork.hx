package materia.cabinetry;

import materia.arch.FramingExtension;
import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceLayout.ServicePoint;
import materia.arch.ServiceLayout.ServiceRoutes;
import materia.bim.core.CabinetRun;
import materia.bim.core.CabinetRun.CabinetSlot;
import materia.bim.core.CabinetRun.CabinetSlotKind;
import materia.bim.core.FootprintPart;
import materia.bim.core.Space;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.cabinetry.CabinetMepAudit;
import materia.cabinetry.CabinetMepAudit.CabinetMepIssue;
import materia.cabinetry.CabinetMepAudit.MepAuditConfig;
import materia.cabinetry.CabinetMepAudit.MepAuditInput;
import materia.cabinetry.CabinetMepAudit.MepIssueSeverity;
import materia.cabinetry.CabinetMepAudit.MepServiceKind;
import materia.cabinetry.CabinetMepAudit.MepServicePoint;
import materia.cabinetry.CabinetMepAudit.PlacedMillworkUnit;
import materia.cabinetry.CabinetModel;
import materia.cabinetry.CabinetModel.CabinetPlan;
import materia.cabinetry.CabinetModel.CabinetSpec;
import materia.cabinetry.CabinetUnits;
import materia.cabinetry.CabinetUnits.BaseCabinetSpec;
import materia.cabinetry.CabinetUnits.CountertopCutoutSpec;
import materia.cabinetry.CabinetUnits.CountertopSpec;
import materia.cabinetry.CabinetUnits.EdgeBanding;
import materia.cabinetry.CabinetUnits.GrainDirection;
import materia.cabinetry.CabinetUnits.HardwareSchedule;
import materia.cabinetry.CabinetUnits.MillworkKind;
import materia.cabinetry.CabinetUnits.MillworkUnit;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.cabinetry.CabinetUnits.TallCabinetSpec;
import materia.cabinetry.CabinetUnits.WallCabinetSpec;
import materia.cabinetry.PanelCnc;
import materia.cabinetry.PanelCnc.HoldDownStrategy;
import materia.cabinetry.PanelCnc.RouterProfile;
import materia.cabinetry.PanelCnc.SheetCncProgram;
import materia.cabinetry.PanelNesting;
import materia.cabinetry.PanelNesting.NestingResult;
import materia.cabinetry.PanelNesting.SheetBoardSpec;
import materia.cabinetry.PanelNesting.SheetCuttingMode;
import std.Comparison;
import std.text.Numbers;
import std.text.StringBuilder;

/** Traceability metadata linking one derived `MillworkUnit` back to its host storey and wall or room. */
struct MillworkUnitOrigin {
  public final unitId:String;
  public final label:String;
  public final levelId:String;
  public final levelLabel:String;
  public final hostId:String;
  public final hostLabel:String;
}

/** Typed millwork units, world-mm placed coordinates, and origins derived from one wall-hosted `CabinetRun`. */
struct DerivedWallCabinetRun {
  public final units:Array<MillworkUnit>;
  public final placed:Array<PlacedMillworkUnit>;
  public final origins:Array<MillworkUnitOrigin>;
}

/** One CNC nested cutting-sheet AutoCAD R12 DXF entry ready to emit into a delivery package. */
struct MillworkSheetDxf {
  public final name:String;
  public final material:String;
  public final thicknessMm:Float;
  public final sheetIndex:Int;
  public final dxf:String;
}

/** One exportable millwork artifact (`cut-list.csv`, `hardware-bom.csv`, `mep-audit.csv`, `part-labels.csv`, or `sheet-*.dxf`). */
struct MillworkExportFile {
  public final name:String;
  public final mimeType:String;
  public final content:String;
}

/** Closed CNC hold-down mode shared across CLI, MCP, handover packages, `aec/web`, and desktop UI. */
enum CncHoldDownMode:String {
  /** Manual holding tabs on the final breakthrough pass (clamp / screw spoilboard routers). */
  Tabs = "tabs";
  /** Vacuum-table 0.3 mm onion-skin roughing + final skim breakthrough pass. */
  OnionSkin = "onion-skin";
  /** Direct full-depth release without tabs or onion skin. */
  None = "none";
}

/** Pure-data CNC router export options shared across CLI, MCP, handover packages, and `aec/web`. */
struct CncExportOptions implements Equatable {
  /** Controller post dialect: `""` (no G-code), `"grbl"`, `"linuxcnc"`, or `"fanuc"`. */
  public final dialect:String = "";
  /** Enable multi-tool shop-floor boring (`T2` 5 mm System-32 shelf pins + `T3` 35 mm hinge cups) & ramped entries. */
  public final bores:Bool = false;
  /** Sheet hold-down strategy (`Tabs`, `OnionSkin`, or `None`). */
  public final holdDown:CncHoldDownMode = CncHoldDownMode.Tabs;
  /** Optional explicit `RouterProfile` override (takes precedence when supplied). */
  public final profile:Null<RouterProfile> = null;

  public function enabled():Bool return dialect.trim() != "" || profile != null;

  /** Validate `dialect` and resolve the concrete `RouterProfile` (or `null` when disabled). */
  public function resolveProfile():Result<Null<RouterProfile>, String> {
    if (!enabled()) return Ok(null);
    final rawDialect = dialect.trim();
    final normDialect = if (rawDialect != "") {
      try BuildingMillwork.validateCncDialect(rawDialect);
    } else {
      "";
    };
    if (profile != null) {
      final resolvedDialect = normDialect != "" ? normDialect
        : try BuildingMillwork.validateCncDialect(profile.dialect);
      var p = profile with {dialect: resolvedDialect};
      if (bores) p = p with {includeDrilling: true, includeHingeBores: true, includeDados: true};
      switch holdDown {
        case OnionSkin:
          p = p with {holdDown: HoldDownStrategy.OnionSkin(0.3)};
        case None:
          p = p with {holdDown: HoldDownStrategy.None};
        case Tabs:
      }
      return Ok(p);
    }
    return Ok(switch holdDown {
      case OnionSkin:
        bores ? RouterProfile.vacuumTable(normDialect)
          : RouterProfile(holdDown: HoldDownStrategy.OnionSkin(0.3), rampLengthMm: 24.0, dialect: normDialect);
      case Tabs:
        bores ? RouterProfile.shopFloor(normDialect)
          : RouterProfile(holdDown: HoldDownStrategy.Tabs(2, 12.0, 2.5), dialect: normDialect);
      case None:
        bores ? RouterProfile.shopFloor(normDialect) with {holdDown: HoldDownStrategy.None}
          : RouterProfile(holdDown: HoldDownStrategy.None, dialect: normDialect);
    });
  }
}

/** Package-friendly summary of one cabinetry-vs-MEP coordination finding. */
struct MillworkIssueSummary {
  public final severity:String;
  public final code:String;
  public final unitId:String;
  public final serviceId:String;
  public final message:String;
}

/** Complete pure-data millwork report for a building: units, hardware BOM, 2D CNC nesting, and MEP clearance audit. */
struct BuildingMillworkReport {
  public final units:Array<MillworkUnit>;
  public final placedUnits:Array<PlacedMillworkUnit>;
  public final origins:Array<MillworkUnitOrigin>;
  public final hardware:HardwareSchedule;
  public final nesting:Null<NestingResult>;
  public final nestingError:Null<String>;
  public final mepIssues:Array<CabinetMepIssue>;

  /** True when the building contains at least one derived millwork unit. */
  public function hasMillwork():Bool return units.length > 0;

  /** Total nested sheet-stock board count across all material and thickness groups. */
  public function sheetCount():Int return nesting?.sheetCount ?? 0;

  /** Overall 2D sheet-stock nesting utilization percentage (`0..100`). */
  public function utilizationPercent():Float return nesting?.utilizationPercent ?? 0.0;

  /** Count of error-severity cabinetry-vs-MEP coordination findings. */
  public function mepErrorCount():Int return mepIssues.count(i -> i.severity == MepIssueSeverity.Error);

  /** Count of warning-severity cabinetry-vs-MEP coordination findings. */
  public function mepWarningCount():Int return mepIssues.count(i -> i.severity == MepIssueSeverity.Warning);

  /** Total gross panel blank surface area across all units in square metres. */
  public function totalBoardAreaM2():Float {
    var total = 0.0;
    for (unit in units) total += unit.boardAreaM2();
    return CabinetModel.round3(total);
  }

  /** Total panel piece count across all millwork units. */
  public function panelCount():Int {
    var total = 0;
    for (unit in units) total += unit.panels.length;
    return total;
  }

  /** Plain-string summaries of every cabinetry-vs-MEP finding (no `materia.cabinetry` import needed by callers). */
  public function issueSummaries():Array<MillworkIssueSummary> {
    return [for (i in mepIssues) MillworkIssueSummary(i.severity == MepIssueSeverity.Error ? "error" : "warning",
      i.code, i.unitId, i.serviceId, i.message)];
  }
}

private typedef MillworkAccumulator = {
  final units:Array<MillworkUnit>;
  final placed:Array<PlacedMillworkUnit>;
  final origins:Array<MillworkUnitOrigin>;
}

private typedef FurnitureFaceMatch = {
  final face:String;
  final facing:String;
  final alongY:Bool;
  final backAtMax:Bool;
}

private typedef SheetGroupCount = {
  final material:String;
  final thicknessMm:Float;
  final boardLengthMm:Float;
  final boardWidthMm:Float;
  var count:Int;
}

/**
 * Pure-data building millwork bridge connecting `materia.bim.core.CabinetRun` wall runs and kitchen
 * cabinetry layouts to `materia.cabinetry` (`CabinetUnits`, `CabinetHardware`, `PanelNesting`, and
 * `CabinetMepAudit`) for deterministic cut lists, hardware BOMs, R12 CNC nesting DXFs, and MEP checks.
 */
class BuildingMillwork {
  static inline final WORKTOP_THICKNESS_MM = 38.0;
  static inline final WORKTOP_ELEVATION_MM = 870.0;
  static inline final RUN_OVERHANG_MM = 40.0;
  static inline final DEFAULT_PLINTH_MM = 150.0;

  /** Empty millwork report used when a building has no cabinetry runs or kitchen millwork. */
  public static function empty():BuildingMillworkReport
    return BuildingMillworkReport([], [], [], CabinetHardware.summarize([]), null, null, []);

  /**
   * Analyze all wall-hosted `CabinetRun`s and kitchen cabinetry fixtures in `plan`, producing
   * CNC millwork units, hardware & edge-banding BOM, 2D sheet-stock nesting, and MEP clearance audit.
   */
  public static function analyze(plan:Plan, ?board:SheetBoardSpec,
      ?auditConfig:MepAuditConfig, ?framing:FramingExtension):BuildingMillworkReport {
    final acc:MillworkAccumulator = {units: [], placed: [], origins: []};

    for (storey in plan.building.storeys) {
      for (wall in storey.walls) {
        for (run in wall.allCabinetRuns()) appendWallCabinetRun(acc, storey, wall, run);
      }
      for (space in storey.spaces) {
        appendSpaceMillwork(acc, plan, storey, space);
      }
    }

    if (acc.units.length == 0) return empty();

    final hardware = CabinetHardware.summarize(acc.units);

    // Nest all sheet-stock carcass, shelf, plinth, back, and front panels (postformed 38 mm worktops are linear stock).
    final nestablePanels:Array<PanelPiece> = [];
    for (unit in acc.units) {
      if (unit.kind == Countertop) continue;
      for (panel in unit.panels) nestablePanels.push(panel);
    }

    var nesting:Null<NestingResult> = null;
    var nestingError:Null<String> = null;
    if (nestablePanels.length > 0) {
      final spec = board ?? SheetBoardSpec.forMode(CncRouter);
      switch PanelNesting.nest(nestablePanels, spec) {
        case Ok(res): nesting = res;
        case Err(msg): nestingError = msg;
      }
    }

    final servicePoints = mepServicePoints(plan, framing);
    final cfg = auditConfig ?? MepAuditConfig();
    final mepIssues = CabinetMepAudit.audit(MepAuditInput(acc.placed, plan.building.serviceBoxes,
      plan.building.serviceFrames, servicePoints, cfg));

    return BuildingMillworkReport(acc.units, acc.placed, acc.origins, hardware, nesting, nestingError, mepIssues);
  }

  /** Deterministic CNC panel cut-list CSV across every millwork unit in `report`. */
  public static function cutListCsv(report:BuildingMillworkReport):String {
    final out = StringBuilder();
    out.append("panel_id,unit_id,role,material,thickness_mm,length_mm,width_mm,edge_banding,tape_mm,grain\n");
    for (unit in report.units) {
      final role = millworkKindName(unit.kind);
      for (panel in unit.panels) {
        final edges = formatEdgeBandingFlags(panel.banding);
        final tapeMm = edges == "none" ? "0" : formatNumber(panel.banding.tapeThicknessMm);
        out.append('${csvCell(panel.id)},${csvCell(panel.unitId)},${csvCell(role)},${csvCell(panel.material)},'
          + '${formatNumber(panel.thicknessMm)},${formatNumber(panel.lengthMm)},${formatNumber(panel.widthMm)},'
          + '${csvCell(edges)},$tapeMm,${grainName(panel.grain)}\n');
      }
    }
    return out.toString();
  }

  /**
   * Deterministic hardware, edge-banding, and nested sheet-stock board BOM CSV.
   * Covers hinges, drawer slide pairs, handles, shelf pins, plinth legs, wall brackets,
   * edge-banding metres by tape thickness, and nested sheet counts by material/thickness.
   */
  public static function hardwareBomCsv(report:BuildingMillworkReport):String {
    final out = StringBuilder();
    out.append("code,description,quantity,unit\n");
    for (item in report.hardware.items) {
      out.append('${csvCell(item.code)},${csvCell(item.label)},${item.quantity},${csvCell(item.unit)}\n');
    }
    for (eb in report.hardware.edgeBandingByThickness) {
      final tok = formatTokenNumber(eb.tapeThicknessMm);
      final desc = 'Edge banding tape (${formatNumber(eb.tapeThicknessMm)} mm)';
      out.append('${csvCell('edge_banding_${tok}mm')},${csvCell(desc)},${Numbers.fixed(eb.lengthM, 3)},m\n');
    }
    final nesting = report.nesting;
    if (nesting != null) {
      for (group in groupNestedSheets(nesting)) {
        final matSlug = slugify(group.material);
        final thickTok = formatTokenNumber(group.thicknessMm);
        final code = 'sheet_${matSlug}_${thickTok}mm';
        final desc = 'Sheet stock ${group.material} (${formatNumber(group.thicknessMm)} mm · '
          + '${formatNumber(group.boardLengthMm)}x${formatNumber(group.boardWidthMm)} mm)';
        out.append('${csvCell(code)},${csvCell(desc)},${group.count},sheet\n');
      }
    }
    return out.toString();
  }

  /**
   * Emit one AutoCAD R12 DXF cutting diagram (`millwork/sheet-01-<material>-<thickness>mm.dxf`)
   * per nested sheet in `report.nesting`.
   */
  public static function sheetDxfs(report:BuildingMillworkReport):Array<MillworkSheetDxf> {
    final nesting = report.nesting;
    return nesting == null ? [] : sheetDxfsForNesting(nesting);
  }

  static function sheetDxfsForNesting(nesting:NestingResult):Array<MillworkSheetDxf> {
    final out:Array<MillworkSheetDxf> = [];
    for (sheet in nesting.sheets) {
      final idx = sheet.sheetIndex < 10 ? '0${sheet.sheetIndex}' : '${sheet.sheetIndex}';
      final matSlug = slugify(sheet.material);
      final thickTok = formatTokenNumber(sheet.thicknessMm);
      final name = 'millwork/sheet-$idx-$matSlug-${thickTok}mm.dxf';
      out.push(MillworkSheetDxf(name, sheet.material, sheet.thicknessMm, sheet.sheetIndex,
        PanelNesting.toDxf(sheet)));
    }
    return out;
  }

  /** Deterministic cabinetry-vs-MEP coordination audit CSV across every finding in `report`. */
  public static function mepAuditCsv(report:BuildingMillworkReport):String {
    final out = StringBuilder();
    out.append("severity,code,unit_id,service_id,message\n");
    for (issue in report.mepIssues) {
      final sev = issue.severity == MepIssueSeverity.Error ? "error" : "warning";
      out.append('$sev,${csvCell(issue.code)},${csvCell(issue.unitId)},${csvCell(issue.serviceId)},'
        + '${csvCell(issue.message)}\n');
    }
    return out.toString();
  }

  /**
   * Deterministic outfeed thermal-label CSV emitting one row per placed nested panel, matching the
   * exported sheet indices, placed `(width, height)`, rotation flag, transposed edge-banding edges,
   * and bore/dado counts 1:1 with the nested DXFs and CNC `.nc` programs.
   */
  public static function partLabelsCsv(report:BuildingMillworkReport, ?nesting:NestingResult):String {
    final out = StringBuilder();
    out.append("sheet_index,panel_id,unit_id,label,material,thickness_mm,width_mm,height_mm,rotated,"
      + "edge_banding,tape_mm,drill_count,dado_count\n");
    final active = nesting ?? report.nesting;
    if (active == null) return out.toString();
    for (sheet in active.sheets) {
      for (p in sheet.placements) {
        final edges = formatEdgeBandingFlags(p.banding);
        final tapeMm = edges == "none" ? "0" : formatNumber(p.banding.tapeThicknessMm);
        out.append('${sheet.sheetIndex},${csvCell(p.panelId)},${csvCell(p.unitId)},${csvCell(p.label)},'
          + '${csvCell(sheet.material)},${formatNumber(p.thicknessMm)},${formatNumber(p.width)},'
          + '${formatNumber(p.height)},${p.rotated ? "true" : "false"},${csvCell(edges)},$tapeMm,'
          + '${p.drills.length},${p.dados.length}\n');
      }
    }
    return out.toString();
  }

  /** Validate and normalize a CNC post dialect string (`"grbl"`, `"linuxcnc"`, or `"fanuc"`). */
  public static function validateCncDialect(raw:String):Result<String, String> {
    return PanelCnc.parseDialect(raw).map(PanelCnc.dialectName);
  }

  /** Parse and normalize a CNC hold-down mode string (`"tabs"`, `"onion-skin"`, or `"none"`). */
  public static function parseCncHoldDown(raw:String):Result<CncHoldDownMode, String> {
    return switch raw.trim().toLowerCase() {
      case "" | "tabs": Ok(CncHoldDownMode.Tabs);
      case "onion-skin" | "onionskin" | "vacuum": Ok(CncHoldDownMode.OnionSkin);
      case "none": Ok(CncHoldDownMode.None);
      default: Err('Unsupported CNC hold-down "$raw" (expected "tabs", "onion-skin", or "none")');
    };
  }

  /**
   * Default CNC sheet-stock specification whose kerf and trim margin clear `profile.toolDiameterMm`.
   */
  public static function cncBoardSpec(?profile:RouterProfile, thicknessMm:Float = 18.0,
      grainLocked:Bool = false):SheetBoardSpec {
    final cfg = profile ?? RouterProfile();
    return SheetBoardSpec.forMode(CncRouter, thicknessMm, grainLocked, cfg.toolDiameterMm);
  }

  /**
   * Analyze all cabinetry millwork in `plan` directly using CNC-safe router kerf for `profile`.
   */
  public static function analyzeForCnc(plan:Plan, ?profile:RouterProfile,
      ?auditConfig:MepAuditConfig):BuildingMillworkReport
    return analyze(plan, cncBoardSpec(profile), auditConfig);

  /**
   * Return a CNC-safe `NestingResult` for `report` whose kerf clears `profile.toolDiameterMm`
   * (`kerfMm >= PanelCnc.recommendedKerfMm(profile)`), re-nesting with `cncBoardSpec`
   * when `report.nesting` used a narrower panel-saw kerf.
   */
  public static function cncNesting(report:BuildingMillworkReport, ?profile:RouterProfile):Null<NestingResult> {
    final existing = report.nesting;
    if (existing == null || existing.sheets.length == 0) return existing;
    final cfg = profile ?? RouterProfile();
    final minKerf = PanelCnc.recommendedKerfMm(cfg);
    var kerfOk = true;
    for (sheet in existing.sheets) {
      if (sheet.kerfMm + 1e-6 < minKerf) {
        kerfOk = false;
        break;
      }
    }
    if (kerfOk) return existing;
    final nestablePanels:Array<PanelPiece> = [];
    for (unit in report.units) {
      if (unit.kind == Countertop) continue;
      for (panel in unit.panels) nestablePanels.push(panel);
    }
    if (nestablePanels.length == 0) return existing;
    final first = existing.sheets[0];
    final cncBoard = SheetBoardSpec(first.boardLengthMm, first.boardWidthMm, first.thicknessMm, minKerf,
      Math.max(first.trimMarginMm, cfg.toolDiameterMm * 0.5 + 2.0), false);
    return switch PanelNesting.nest(nestablePanels, cncBoard) {
      case Ok(res): res;
      case Err(_): existing;
    };
  }

  /** Generate pure-data CNC router toolpath programs and G-code for every CNC-nested sheet in `report`. */
  public static function sheetCncPrograms(report:BuildingMillworkReport,
      ?profile:RouterProfile):Array<SheetCncProgram> {
    final nesting = cncNesting(report, profile);
    if (nesting == null) return [];
    return PanelCnc.generateAll(nesting, profile);
  }

  /** Deterministic CNC sheet program summary CSV (metrics, cutouts, dados, drills, hinge bores, pass count, time, warnings). */
  public static function cncSummaryCsv(programs:Array<SheetCncProgram>):String {
    final out = StringBuilder();
    out.append("sheet_index,filename,material,thickness_mm,dialect,panel_count,cutout_count,dado_count,"
      + "drill_count,hinge_bore_count,pass_count,cut_length_mm,rapid_length_mm,estimated_minutes,warnings\n");
    for (prog in programs) {
      final s = prog.summary;
      final warnText = s.warnings.join(" | ");
      out.append('${s.sheetIndex},${csvCell(prog.filename)},${csvCell(s.material)},${formatNumber(s.thicknessMm)},'
        + '${csvCell(s.dialect)},${s.panelCount},${s.cutoutCount},${s.dadoCount},${s.drillCount},'
        + '${s.hingeBoreCount},${s.passCount},${Numbers.fixed(s.cutLengthMm, 2)},'
        + '${Numbers.fixed(s.rapidLengthMm, 2)},${Numbers.fixed(s.estimatedMinutes, 2)},${csvCell(warnText)}\n');
    }
    return out.toString();
  }

  /**
   * Build the complete flat set of millwork export artifacts (`cut-list.csv`, `hardware-bom.csv`,
   * `mep-audit.csv`, `part-labels.csv`, and nested CNC `sheet-*.dxf` files) ready for disk or
   * client-side download.
   *
   * When `cnc` is supplied and enabled (`cnc.dialect` non-empty or `cnc.profile != null`), uses
   * CNC-safe router kerf spacing so `part-labels.csv`, DXFs, and `cnc/<filename>` G-code share
   * identical placements, and appends `cnc/cnc-summary.csv` plus per-sheet `cnc/*.nc` programs
   * configured with `cnc.bores` and `cnc.holdDown` (`"tabs"`, `"onion-skin"`, or `"none"`).
   */
  public static function exportFiles(report:BuildingMillworkReport,
      ?cnc:CncExportOptions):Array<MillworkExportFile> {
    if (!report.hasMillwork()) return [];
    final files:Array<MillworkExportFile> = [
      MillworkExportFile("cut-list.csv", "text/csv", cutListCsv(report)),
      MillworkExportFile("hardware-bom.csv", "text/csv", hardwareBomCsv(report)),
      MillworkExportFile("mep-audit.csv", "text/csv", mepAuditCsv(report))
    ];
    final effectiveProfile = if (cnc != null) {
      switch cnc.resolveProfile() {
        case Ok(p): p;
        case Err(msg): throw Exception(msg);
      }
    } else {
      null;
    };
    if (effectiveProfile == null) {
      files.push(MillworkExportFile("part-labels.csv", "text/csv", partLabelsCsv(report, report.nesting)));
      for (sheet in sheetDxfs(report)) {
        files.push(MillworkExportFile(sheet.name.removePrefix("millwork/"), "application/dxf", sheet.dxf));
      }
      return files;
    }

    final nesting = cncNesting(report, effectiveProfile);
    files.push(MillworkExportFile("part-labels.csv", "text/csv", partLabelsCsv(report, nesting)));
    if (nesting != null) {
      for (sheet in sheetDxfsForNesting(nesting)) {
        files.push(MillworkExportFile(sheet.name.removePrefix("millwork/"), "application/dxf", sheet.dxf));
      }
      final programs = PanelCnc.generateAll(nesting, effectiveProfile);
      if (programs.length > 0) {
        files.push(MillworkExportFile("cnc/cnc-summary.csv", "text/csv", cncSummaryCsv(programs)));
        for (prog in programs) {
          files.push(MillworkExportFile('cnc/${prog.filename}', "text/plain", prog.gcode));
        }
      }
    }
    return files;
  }

  /** Concise Markdown summary of units, nested sheet counts, utilization %, edge banding, hardware, and MEP status. */
  public static function summaryMarkdown(report:BuildingMillworkReport):String {
    if (!report.hasMillwork()) return "No millwork units.";
    final sheets = report.sheetCount();
    final util = Numbers.fixed(report.utilizationPercent(), 1);
    final banding = Numbers.fixed(report.hardware.totalEdgeBandingM, 2);
    final hw = report.hardware;
    return 'Millwork: **${report.units.length} units** · **$sheets nested sheets** ($util% utilization) · '
      + '**$banding m** edge banding · ${hw.hingeCount} hinges, ${hw.drawerSlidePairs} slide pairs, '
      + '${hw.handleCount} handles, ${hw.shelfPinCount} shelf pins, ${hw.plinthLegCount} plinth legs, '
      + '${hw.wallBracketSets} wall bracket sets · ${report.mepErrorCount()} MEP errors, '
      + '${report.mepWarningCount()} warnings.';
  }

  /**
   * Derive typed `MillworkUnit`s, world-mm `PlacedMillworkUnit`s, and origins for one wall-hosted
   * `CabinetRun` (single source of truth shared between `BuildingMillwork.analyze`, BIM Inspector
   * `CabinetRunView`, and live `CabinetToolState` MEP clearance checks).
   */
  public static function deriveWallCabinetRun(storey:Storey, wall:Wall, run:CabinetRun,
      ?kindOverride:MillworkKind):DerivedWallCabinetRun {
    final outUnits:Array<MillworkUnit> = [];
    final outPlaced:Array<PlacedMillworkUnit> = [];
    final outOrigins:Array<MillworkUnitOrigin> = [];
    final slots = run.resolvedSlots();
    if (slots.length < 1) return DerivedWallCabinetRun(outUnits, outPlaced, outOrigins);

    final alongY = wall.vertical;
    final near = wall.assembly.thickness * 0.5;
    final startAlong = (alongY ? wall.y : wall.x) * 1.0 + run.along;
    final facing = if (alongY)(run.positiveSide ? "west" : "east") else (run.positiveSide ? "north" : "south");
    final backAtMax = alongY ? run.positiveSide : !run.positiveSide;
    final runLabel = if (run.label.trim() != "") {
      run.label.trim();
    } else if (run.isWallRun()) {
      'Wall run #${run.id}';
    } else {
      'Cabinet run #${run.id}';
    };
    final hostLabel = '${storey.label} / ${wall.label}';

    function wallBaseX(depth:Float):Float {
      if (!alongY) return 0.0;
      return run.positiveSide ? wall.x - near - depth : wall.x + near;
    }

    function wallBaseY(depth:Float):Float {
      if (alongY) return 0.0;
      return run.positiveSide ? wall.y + near : wall.y - near - depth;
    }

    // Legacy uniform floor run: keep exact CabinetModel.fromCabinetPlan output for backward compatibility.
    final isLegacyFloor = run.slots.length == 0 && !run.isWallRun();
    final legacyCabPlan = if (isLegacyFloor) {
      final modelKind = switch kindOverride {
        case SinkBase: "sink_base";
        case HobBase: "hob_base";
        default: "base";
      };
      CabinetModel.plan(CabinetSpec(modelKind, CabinetModel.STANDARD_WIDTH_MM, CabinetModel.STANDARD_DEPTH_MM,
        CabinetModel.STANDARD_HEIGHT_MM, DEFAULT_PLINTH_MM, CabinetModel.MODULAR_PLINTH_RECESS_MM,
        CabinetModel.PANEL_THICKNESS_MM, CabinetModel.BACK_THICKNESS_MM, "slab", facing, false, true, true));
    } else {
      null;
    };

    final placedSlots:Array<{slot:CabinetSlot, offsetAlong:Float, widthMm:Float}> = [];
    var cursorAlong = 0.0;
    for (i in 0...slots.length) {
      final slot = slots[i];
      final idx = i + 1;
      final slotWidth = slot.widthMm * 1.0;
      final unitId = run.slots.length > 0 ? '${run.id}/${slot.id}' : '${run.id}/cab_$idx';
      final unitLabel = run.slots.length > 0 && slot.label.trim() != "" ? slot.label.trim() : '$runLabel #$idx';
      final unit = buildRunSlotUnit(unitId, unitLabel, slot, run, facing, kindOverride, legacyCabPlan);
      final ux = alongY ? wallBaseX(unit.depthMm) : startAlong + cursorAlong;
      final uy = alongY ? startAlong + cursorAlong : wallBaseY(unit.depthMm);
      final uz = storey.elevation * 1.0 + unit.elevationMm;
      outUnits.push(unit);
      outPlaced.push(PlacedMillworkUnit(unit, ux, uy, uz, alongY, backAtMax));
      outOrigins.push(MillworkUnitOrigin(unitId, unitLabel, storey.id, storey.label, wall.id, hostLabel));
      placedSlots.push({slot: slot, offsetAlong: cursorAlong, widthMm: slotWidth});
      cursorAlong += slotWidth;
    }

    // Upper wall runs emit zero countertops. Floor runs group maximal contiguous base-height spans (breaking at tall).
    if (!run.isWallRun()) {
      final spans:Array<{startIdx:Int, endIdx:Int}> = [];
      var idx = 0;
      while (idx < placedSlots.length) {
        if (!isCountertopSlot(placedSlots[idx].slot.kind)) {
          idx++;
          continue;
        }
        final startIdx = idx;
        while (idx + 1 < placedSlots.length && isCountertopSlot(placedSlots[idx + 1].slot.kind)) {
          idx++;
        }
        spans.push({startIdx: startIdx, endIdx: idx});
        idx++;
      }

      final baseDepth = CabinetModel.STANDARD_DEPTH_MM;
      final totalWorktopDepth = baseDepth + RUN_OVERHANG_MM;
      for (spanIdx in 0...spans.length) {
        final span = spans[spanIdx];
        final spanOffset = placedSlots[span.startIdx].offsetAlong;
        var spanLength = 0.0;
        for (j in span.startIdx...(span.endIdx + 1)) spanLength += placedSlots[j].widthMm;

        final cutouts:Array<CountertopCutoutSpec> = [];
        for (j in span.startIdx...(span.endIdx + 1)) {
          final entry = placedSlots[j];
          final cutKind = switch entry.slot.kind {
            case Sink: "sink";
            case Hob: "hob";
            case Base | Drawer | Tall | Wall: "";
          };
          if (cutKind == "") continue;
          final relStart = entry.offsetAlong - spanOffset;
          final cutW = CabinetModel.round3(Math.min(cutKind == "sink" ? 500.0 : 480.0, entry.widthMm - 120.0));
          final cutD = CabinetModel.round3(Math.min(cutKind == "sink" ? 440.0 : 460.0, totalWorktopDepth - 120.0));
          if (cutW < 100.0 || cutD < 100.0) continue;
          final offX = CabinetModel.round3(relStart + (entry.widthMm - cutW) * 0.5);
          final offY = CabinetModel.round3((totalWorktopDepth - cutD) * 0.5);
          cutouts.push(CountertopCutoutSpec('${entry.slot.id}_cutout', cutKind, offX, offY, cutW, cutD));
        }

        final ctId = spans.length == 1 ? '${run.id}/worktop' : '${run.id}/worktop_${spanIdx + 1}';
        final ctLabel = spans.length == 1 ? '$runLabel worktop' : '$runLabel worktop ${spanIdx + 1}';
        final ctSpec = CountertopSpec(ctId, label: ctLabel, runLengthMm: spanLength, baseDepthMm: baseDepth,
          thicknessMm: WORKTOP_THICKNESS_MM, elevationMm: WORKTOP_ELEVATION_MM, frontOverhangMm: RUN_OVERHANG_MM,
          cutouts:);
        if (CabinetUnits.countertop(ctSpec) is Ok(ct)) {
          final baseX = wallBaseX(baseDepth);
          final baseY = wallBaseY(baseDepth);
          final ctX = if (alongY) {
            backAtMax ? baseX - RUN_OVERHANG_MM : baseX;
          } else {
            startAlong + spanOffset;
          };
          final ctY = if (alongY) {
            startAlong + spanOffset;
          } else {
            backAtMax ? baseY - RUN_OVERHANG_MM : baseY;
          };
          outUnits.push(ct);
          outPlaced.push(PlacedMillworkUnit(ct, ctX, ctY, storey.elevation + WORKTOP_ELEVATION_MM, alongY, backAtMax));
          outOrigins.push(MillworkUnitOrigin(ctId, ctLabel, storey.id, storey.label, wall.id, hostLabel));
        }
      }
    }
    return DerivedWallCabinetRun(outUnits, outPlaced, outOrigins);
  }

  static function isCountertopSlot(kind:CabinetSlotKind):Bool return switch kind {
    case Base | Drawer | Sink | Hob: true;
    case Tall | Wall: false;
  };

  static function buildRunSlotUnit(unitId:String, unitLabel:String, slot:CabinetSlot, run:CabinetRun, facing:String,
      kindOverride:Null<MillworkKind>, legacyCabPlan:Null<CabinetPlan>):MillworkUnit {
    final width = slot.widthMm * 1.0;
    final effectiveKind = run.isWallRun() ? CabinetSlotKind.Wall : slot.kind;
    switch effectiveKind {
      case Wall:
        final wallSpec = WallCabinetSpec(unitId, label: unitLabel, widthMm: width,
          mountElevationMm: run.elevationMm * 1.0, shelfCount: slot.shelves);
        if (CabinetUnits.wallCabinet(wallSpec) is Ok(built)) return built;
      case Tall:
        final tallSpec = TallCabinetSpec(unitId, label: unitLabel, widthMm: width,
          adjustableShelfCount: slot.shelves > 1 ? slot.shelves : 4, niches: []);
        if (CabinetUnits.tallCabinet(tallSpec) is Ok(built)) return built;
      case Base | Drawer | Sink | Hob:
    }
    if (legacyCabPlan != null) {
      if (kindOverride == DrawerBase) {
        final drawerSpec = BaseCabinetSpec(unitId, label: unitLabel, kind: DrawerBase, widthMm: width,
          depthMm: CabinetModel.STANDARD_DEPTH_MM, heightMm: CabinetModel.STANDARD_HEIGHT_MM,
          plinthHeightMm: DEFAULT_PLINTH_MM, drawerCount: 3);
        if (CabinetUnits.baseCabinet(drawerSpec) is Ok(built)) return built;
      }
      return CabinetUnits.fromCabinetPlan(unitId, unitLabel, legacyCabPlan);
    }
    final baseKind:MillworkKind = switch effectiveKind {
      case Drawer: DrawerBase;
      case Sink: SinkBase;
      case Hob: HobBase;
      case Base | Tall | Wall: Base;
    };
    final drawers = if (baseKind != DrawerBase) 0 else if (slot.drawers > 0) slot.drawers else 3;
    final baseSpec = BaseCabinetSpec(unitId, label: unitLabel, kind: baseKind, widthMm: width,
      depthMm: CabinetModel.STANDARD_DEPTH_MM, heightMm: CabinetModel.STANDARD_HEIGHT_MM,
      plinthHeightMm: DEFAULT_PLINTH_MM, shelfCount: slot.shelves, drawerCount: drawers);
    if (CabinetUnits.baseCabinet(baseSpec) is Ok(built)) return built;
    final fallbackSpec = CabinetSpec("base", width, CabinetModel.STANDARD_DEPTH_MM, CabinetModel.STANDARD_HEIGHT_MM,
      DEFAULT_PLINTH_MM, CabinetModel.MODULAR_PLINTH_RECESS_MM, CabinetModel.PANEL_THICKNESS_MM,
      CabinetModel.BACK_THICKNESS_MM, "slab", facing, false, true, true);
    return CabinetUnits.fromCabinetPlan(unitId, unitLabel, CabinetModel.plan(fallbackSpec));
  }

  static function appendWallCabinetRun(acc:MillworkAccumulator, storey:Storey, wall:Wall, run:CabinetRun):Void {
    final derived = deriveWallCabinetRun(storey, wall, run);
    for (u in derived.units) acc.units.push(u);
    for (p in derived.placed) acc.placed.push(p);
    for (o in derived.origins) acc.origins.push(o);
  }

  static function appendSpaceMillwork(acc:MillworkAccumulator, plan:Plan, storey:Storey, space:Space):Void {
    if (space.furniture.length == 0) return;

    final hostLabel = '${storey.label} / ${plan.roomLabel(storey, space)}';
    final counterFixtures:Array<{
      id:String,
      role:String,
      bounds:FootprintPart,
      match:FurnitureFaceMatch
    }> = [];
    var addedAny = false;

    for (item in space.furniture) {
      final role = item.role.trim().toLowerCase().replace("-", "_");
      if (role == "") continue;
      final match = matchFurnitureFace(space, item.bounds);
      if (isCounterSpanRole(role)) {
        counterFixtures.push({id: item.bounds.id, role: role, bounds: item.bounds, match: match});
      }
      final kind = kitchenCabinetKind(role, item.label);
      if (kind == null) continue;

      final b = item.bounds;
      final widthMm = (match.alongY ? b.depth : b.width) * 1.0;
      final depthMm = (match.alongY ? b.width : b.depth) * 1.0;
      final unitId = '${storey.id}/${space.id}/${b.id}';
      final unitLabel = item.label.trim() != "" ? item.label.trim() : b.id;
      final unit = buildFurnitureUnit(unitId, unitLabel, kind, widthMm, depthMm, match.facing);
      if (unit == null) continue;

      final isWall = unit.kind == Wall;
      final uz = storey.elevation + (isWall ? CabinetModel.WALL_UNIT_ELEVATION_MM : 0.0);
      acc.units.push(unit);
      acc.placed.push(PlacedMillworkUnit(unit, b.x * 1.0, b.y * 1.0, uz, match.alongY, match.backAtMax));
      acc.origins.push(MillworkUnitOrigin(unitId, unitLabel, storey.id, storey.label, space.id, hostLabel));
      addedAny = true;
    }

    if (addedAny && counterFixtures.length > 0) {
      appendSpaceCountertops(acc, storey, space, hostLabel, counterFixtures);
    }
  }

  static function buildFurnitureUnit(unitId:String, unitLabel:String, kind:String, widthMm:Float, depthMm:Float,
      facing:String):Null<MillworkUnit> {
    if (widthMm < 120.0 || depthMm < 150.0) return null;
    if (kind == "drawer_base") {
      final spec = BaseCabinetSpec(unitId, label: unitLabel, kind: DrawerBase, widthMm:, depthMm:,
        heightMm: CabinetModel.STANDARD_HEIGHT_MM, plinthHeightMm: DEFAULT_PLINTH_MM, drawerCount: 3);
      if (CabinetUnits.baseCabinet(spec) is Ok(unit)) return unit;
    }
    final isWall = kind == "wall_unit";
    final isTall = kind == "tall";
    final heightMm = isTall ? 2100.0 : CabinetModel.STANDARD_HEIGHT_MM;
    final plinthMm = isWall ? 0.0 : DEFAULT_PLINTH_MM;
    final spec = CabinetSpec(kind, widthMm, depthMm, heightMm, plinthMm, CabinetModel.MODULAR_PLINTH_RECESS_MM,
      CabinetModel.PANEL_THICKNESS_MM, CabinetModel.BACK_THICKNESS_MM, "slab", facing, false, true, true);
    return CabinetUnits.fromCabinetPlan(unitId, unitLabel, CabinetModel.plan(spec));
  }

  static function appendSpaceCountertops(acc:MillworkAccumulator, storey:Storey, space:Space, hostLabel:String,
      fixtures:Array<{id:String, role:String, bounds:FootprintPart, match:FurnitureFaceMatch}>):Void {
    // Group contiguous counter-height fixtures along each face of the room to form continuous worktop runs.
    final faces = ["north", "south", "west", "east"];
    for (face in faces) {
      final alongFace = [for (f in fixtures) if (f.match.face == face) f];
      if (alongFace.length == 0) continue;
      final alongY = face == "west" || face == "east";
      final backAtMax = face == "north" || face == "east";

      alongFace.sort((a, b) -> alongY ? Comparison.compare(a.bounds.y, b.bounds.y)
        : Comparison.compare(a.bounds.x, b.bounds.x));

      var runStart = 0;
      var runIdx = 0;
      while (runStart < alongFace.length) {
        var runEnd = runStart;
        var minX = alongFace[runStart].bounds.x;
        var maxX = alongFace[runStart].bounds.east();
        var minY = alongFace[runStart].bounds.y;
        var maxY = alongFace[runStart].bounds.north();
        while (runEnd + 1 < alongFace.length) {
          final next = alongFace[runEnd + 1].bounds;
          final touches = alongY ? (next.y <= maxY + 2 && Math.abs(next.x - minX) <= 50)
            : (next.x <= maxX + 2 && Math.abs(next.y - minY) <= 50);
          if (!touches) break;
          runEnd++;
          if (next.x < minX) minX = next.x;
          if (next.east() > maxX) maxX = next.east();
          if (next.y < minY) minY = next.y;
          if (next.north() > maxY) maxY = next.north();
        }

        final spanMm = (alongY ? maxY - minY : maxX - minX) * 1.0;
        final depthMm = (alongY ? maxX - minX : maxY - minY) * 1.0;
        if (spanMm >= 300.0 && depthMm >= 300.0) {
          runIdx++;
          final cutouts = buildCutoutsForRun(alongFace, runStart, runEnd, alongY, alongY ? minY : minX, depthMm);
          final suffix = runIdx == 1 ? face : '${face}_$runIdx';
          final ctId = '${storey.id}/${space.id}/worktop_$suffix';
          final ctLabel = '${space.label} $face worktop';
          final ctSpec = CountertopSpec(ctId, label: ctLabel, runLengthMm: spanMm, baseDepthMm: depthMm,
            thicknessMm: WORKTOP_THICKNESS_MM, elevationMm: WORKTOP_ELEVATION_MM, frontOverhangMm: 0.0, cutouts:);
          if (CabinetUnits.countertop(ctSpec) is Ok(ct)) {
            acc.units.push(ct);
            acc.placed.push(PlacedMillworkUnit(ct, minX * 1.0, minY * 1.0, storey.elevation + WORKTOP_ELEVATION_MM,
              alongY, backAtMax));
            acc.origins.push(MillworkUnitOrigin(ctId, ctLabel, storey.id, storey.label, space.id, hostLabel));
          }
        }
        runStart = runEnd + 1;
      }
    }
  }

  static function buildCutoutsForRun(fixtures:Array<{
    id:String,
    role:String,
    bounds:FootprintPart,
    match:FurnitureFaceMatch
  }>, startIdx:Int, endIdx:Int, alongY:Bool, runOriginAlong:Int,
      depthMm:Float):Array<CountertopCutoutSpec> {
    final cutouts:Array<CountertopCutoutSpec> = [];
    for (i in startIdx...(endIdx + 1)) {
      final f = fixtures[i];
      final kind = switch f.role {
        case "sink" | "sink_base": "sink";
        case "hob" | "hob_base": "hob";
        default: "";
      };
      if (kind == "") continue;
      final itemStart = (alongY ? f.bounds.y : f.bounds.x) - runOriginAlong;
      final itemSpan = (alongY ? f.bounds.depth : f.bounds.width) * 1.0;
      final cutW = CabinetModel.round3(Math.min(kind == "sink" ? 500.0 : 480.0, itemSpan - 120.0));
      final cutD = CabinetModel.round3(Math.min(kind == "sink" ? 440.0 : 460.0, depthMm - 120.0));
      if (cutW <= 100.0 || cutD <= 100.0) continue;
      final offX = CabinetModel.round3(itemStart + (itemSpan - cutW) * 0.5);
      final offY = CabinetModel.round3((depthMm - cutD) * 0.5);
      cutouts.push(CountertopCutoutSpec('${f.id}_cutout', kind, offX, offY, cutW, cutD));
    }
    return cutouts;
  }

  /** Project authored BIM service points in `plan` into `CabinetMepAudit` service points. */
  public static function mepServicePoints(plan:Plan, ?framing:FramingExtension):Array<MepServicePoint> {
    final authored = switch ServiceLayout.authoredPoints(plan) {
      case Ok(pts): pts;
      case Err(_): return [];
    };
    final routes:Null<ServiceRoutes> = switch ServiceLayout.routes(plan, plan.framing ?? framing) {
      case Ok(r): r;
      case Err(_): null;
    };

    final result:Array<MepServicePoint> = [];
    for (entry in authored) {
      final pt = entry.point;
      final system = routes?.at(pt)?.system ?? "";
      final kind = mapServiceKind(pt, system);
      if (kind == null) continue;
      final label = pt.label.trim() != "" ? pt.label.trim() : pt.id;
      result.push(MepServicePoint(pt.id, label, kind, pt.x, pt.y, pt.z));
    }
    return result;
  }

  static function mapServiceKind(pt:ServicePoint, system:String):Null<MepServiceKind> {
    switch pt.device {
      case "light" | "street-entry" | "roof-entry" | "outdoor-unit":
        return null;
      case "board":
        return ElectricalBoard;
      case "cabinet":
        return TelecomBox;
      case "socket" | "outlet" | "main-outlet" | "switch":
        return ElectricalSocket;
      default:
    }
    return switch system {
      case "cold": ColdWater;
      case "hot": HotWater;
      case "waste": Drain;
      case "extract": ExtractionHood;
      default: null;
    };
  }

  static function kitchenCabinetKind(role:String, label:String = ""):Null<String> return switch role {
    case "sink" | "sink_base": "sink_base";
    case "hob" | "hob_base": "hob_base";
    case "drawer" | "drawer_base": "drawer_base";
    case "pantry" | "tall": "tall";
    case "wall_unit": "wall_unit";
    case "storage":
      label.toLowerCase().contains("drawer") ? "drawer_base" : "base";
    case "corner" | "base": "base";
    default: null;
  };

  static function isCounterSpanRole(role:String):Bool return switch role {
    case "storage" | "corner" | "base" | "sink" | "sink_base" | "hob" | "hob_base" | "drawer" | "drawer_base"
      | "dishwasher": true;
    default: false;
  };

  static function matchFurnitureFace(space:Space, bounds:FootprintPart):FurnitureFaceMatch {
    final distNorth = Math.abs(space.north() - bounds.north());
    final distSouth = Math.abs(bounds.y - space.y);
    final distWest = Math.abs(bounds.x - space.x);
    final distEast = Math.abs(space.east() - bounds.east());
    var best = distNorth;
    var result:FurnitureFaceMatch = {face: "north", facing: "south", alongY: false, backAtMax: true};
    if (distSouth < best) {
      best = distSouth;
      result = {face: "south", facing: "north", alongY: false, backAtMax: false};
    }
    if (distWest < best) {
      best = distWest;
      result = {face: "west", facing: "east", alongY: true, backAtMax: false};
    }
    if (distEast < best) {
      result = {face: "east", facing: "west", alongY: true, backAtMax: true};
    }
    return result;
  }

  static function groupNestedSheets(nesting:NestingResult):Array<SheetGroupCount> {
    final groups:Array<SheetGroupCount> = [];
    for (sheet in nesting.sheets) {
      var found = false;
      for (i in 0...groups.length) {
        final g = groups[i];
        if (g.material == sheet.material && Math.abs(g.thicknessMm - sheet.thicknessMm) < 1e-6) {
          groups[i] = {
            material: g.material,
            thicknessMm: g.thicknessMm,
            boardLengthMm: g.boardLengthMm,
            boardWidthMm: g.boardWidthMm,
            count: g.count + 1
          };
          found = true;
          break;
        }
      }
      if (!found) {
        groups.push({
          material: sheet.material,
          thicknessMm: sheet.thicknessMm,
          boardLengthMm: sheet.boardLengthMm,
          boardWidthMm: sheet.boardWidthMm,
          count: 1
        });
      }
    }
    return groups;
  }

  static function millworkKindName(kind:MillworkKind):String return switch kind {
    case Base: "base";
    case SinkBase: "sink_base";
    case HobBase: "hob_base";
    case DrawerBase: "drawer_base";
    case Wall: "wall";
    case TallPantry: "tall_pantry";
    case TallAppliance: "tall_appliance";
    case Countertop: "countertop";
  };

  static function grainName(grain:GrainDirection):String return switch grain {
    case AlongLength: "along_length";
    case AlongWidth: "along_width";
    case None: "none";
  };

  static function formatEdgeBandingFlags(eb:EdgeBanding):String {
    final parts:Array<String> = [];
    if (eb.front) parts.push("front");
    if (eb.back) parts.push("back");
    if (eb.top) parts.push("top");
    if (eb.bottom) parts.push("bottom");
    return parts.length == 0 ? "none" : parts.join("+");
  }

  static function formatNumber(v:Float):String {
    final rounded = v.roundTo(2);
    if (Math.abs(rounded - Math.floor(rounded)) < 1e-6) {
      return Numbers.fixed(rounded, 0);
    }
    final oneDec = v.roundTo(1);
    if (Math.abs(rounded - oneDec) < 1e-6) {
      return Numbers.fixed(oneDec, 1);
    }
    return Numbers.fixed(rounded, 2);
  }

  static function formatTokenNumber(v:Float):String return formatNumber(v).replace(".", "p");

  static function slugify(text:String):String {
    final lower = text.toLowerCase();
    final out = StringBuilder();
    var lastDash = true;
    for (cp in lower.codePoints()) {
      final isAlnum = (cp >= "a".code && cp <= "z".code) || (cp >= "0".code && cp <= "9".code);
      if (isAlnum) {
        out.appendChar(cp);
        lastDash = false;
      } else if (!lastDash) {
        out.append("-");
        lastDash = true;
      }
    }
    final raw = out.toString();
    if (raw == "") return "board";
    return raw.endsWith("-") ? raw.slice(raw.startIndex(), raw.utf8Bytes().textIndex(raw.byteLength() - 1)) : raw;
  }

  static function csvCell(text:String):String {
    if (!text.contains(",") && !text.contains('"') && !text.contains("\n") && !text.contains("\r")) return text;
    return '"' + text.replace('"', '""') + '"';
  }
}
