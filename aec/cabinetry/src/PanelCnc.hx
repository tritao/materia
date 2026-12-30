package materia.cabinetry;

import materia.cabinetry.CabinetUnits.PanelDado;
import materia.cabinetry.PanelCncMotion.LoopEmitContext;
import materia.cabinetry.PanelCncMotion.LoopPassSpec;
import materia.cabinetry.PanelCncMotion.MotionBuilder;
import materia.cabinetry.PanelCncMotion.ProfileEdge;
import materia.cabinetry.PanelCncMotion.TabInterval;
import materia.cabinetry.PanelNesting.NestedSheet;
import materia.cabinetry.PanelNesting.NestingResult;
import materia.cabinetry.PanelNesting.PlacedPanel;
import materia.cnc.CncController;
import materia.cnc.CncDialect;
import materia.cnc.CncPost;
import materia.cnc.CncPost.CncPostDialect;
import materia.spatial.Vec3;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;
import std.Comparison;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;

/** Workholding strategy keeping nested panels anchored to the spoilboard during breakthrough cuts. */
enum HoldDownStrategy implements Equatable {
  /** Leave `count` sacrificial bridges (`widthMm` wide, `heightMm` tall) on the final breakthrough pass. */
  Tabs(count:Int, widthMm:Float, heightMm:Float);
  /** Rough all panels down to `skinThicknessMm` above spoilboard to keep vacuum seal, then skim-cut through. */
  OnionSkin(skinThicknessMm:Float);
  /** Full breakthrough on every panel without holding tabs or an onion-skin skim pass. */
  None;
}

/** Pure-data woodworking CNC router cutting profile (all lengths in mm, feeds in mm/min). */
struct RouterProfile implements Equatable {
  /** Router end-mill diameter in mm (default 6 mm compression/spiral bit). */
  public final toolDiameterMm:Float = 6.0;
  /** Maximum axial step-down per profile pass in mm. */
  public final cutDepthPerPassMm:Float = 6.0;
  /** Spindle speed in RPM. */
  public final spindleRpm:Float = 18000.0;
  /** Lateral cutting feed rate in mm/min. */
  public final feedMmMin:Float = 3000.0;
  /** Vertical plunge feed rate in mm/min. */
  public final plungeMmMin:Float = 900.0;
  /** High safe Z retract height above top of sheet (`Z = 0`) in mm. */
  public final safeZMm:Float = 20.0;
  /** Rapid traverse clearance height above top of sheet (`Z = 0`) in mm. */
  public final rapidClearanceZMm:Float = 5.0;
  /** Workholding strategy for final breakthrough passes (holding tabs, vacuum onion-skin, or none). */
  public final holdDown:HoldDownStrategy = HoldDownStrategy.Tabs(2, 12.0, 2.5);
  /** Linear XY ramp lead-in distance per pass in mm (`0` disables ramping and plunges vertically). */
  public final rampLengthMm:Float = 0.0;
  /** Extra breakthrough allowance into the sacrificial spoilboard below sheet bottom in mm. */
  public final spoilboardClearanceMm:Float = 0.2;
  /** Target controller post dialect: `"grbl"`, `"linuxcnc"`, or `"fanuc"`. */
  public final dialect:String = "grbl";
  /** When true, drill System-32 vertical shelf-pin bores (`T2`) before perimeter profiling. */
  public final includeDrilling:Bool = false;
  /** Shelf-pin drill bit diameter in mm (standard European System-32 = 5 mm). */
  public final drillDiameterMm:Float = 5.0;
  /** Default shelf-pin bore depth below sheet top in mm. */
  public final shelfPinDepthMm:Float = 12.0;
  /** When true, bore 35 mm concealed hinge cups (`T3`) on door panels before profiling. */
  public final includeHingeBores:Bool = false;
  /** Hinge-cup boring bit diameter in mm (standard European concealed hinge = 35 mm). */
  public final hingeBoreDiameterMm:Float = 35.0;
  /** Default hinge-cup bore depth below sheet top in mm. */
  public final hingeBoreDepthMm:Float = 12.5;
  /** When true, mill blind back-panel and drawer-bottom dados (`T1`) before cutouts and outer release. */
  public final includeDados:Bool = true;

  /**
   * Full shop-floor CNC profile with 24 mm ramped lead-ins, holding tabs, System-32 drilling (`T2`),
   * 35 mm hinge cups (`T3`), and blind dados (`T1`).
   */
  public static function shopFloor(dialect:String = "grbl"):RouterProfile
    return RouterProfile(rampLengthMm: 24.0, dialect:, includeDrilling: true, includeHingeBores: true,
      includeDados: true);

  /**
   * Vacuum-table CNC profile using a 0.3 mm onion-skin rough/skim strategy, 24 mm ramped lead-ins,
   * System-32 drilling (`T2`), 35 mm hinge cups (`T3`), and blind dados (`T1`).
   */
  public static function vacuumTable(dialect:String = "linuxcnc"):RouterProfile
    return RouterProfile(holdDown: HoldDownStrategy.OnionSkin(0.3), rampLengthMm: 24.0, dialect:,
      includeDrilling: true, includeHingeBores: true, includeDados: true);
}

/** Summary metrics and diagnostics for one generated CNC sheet program. */
struct SheetCncSummary {
  public final sheetIndex:Int;
  public final material:String;
  public final thicknessMm:Float;
  public final panelCount:Int;
  public final passCount:Int;
  public final cutLengthMm:Float;
  public final rapidLengthMm:Float;
  public final estimatedMinutes:Float;
  public final dialect:String;
  public final warnings:ReadonlyArray<String>;
  public final cutoutCount:Int = 0;
  public final dadoCount:Int = 0;
  public final drillCount:Int = 0;
  public final hingeBoreCount:Int = 0;
}

/** Complete pure-data CNC toolpath program, posted G-code, summary, and filename for one sheet. */
struct SheetCncProgram {
  public final summary:SheetCncSummary;
  public final program:ToolpathProgram;
  public final gcode:String;
  public final filename:String;
}

private struct DadoEmitOptions {
  public final cfg:RouterProfile;
  public final highZ:Float;
  public final clearZ:Float;
  public final warnings:Array<String>;
}

private struct PreparedLoop {
  public final edges:Array<ProfileEdge>;
  public final featureRef:String;
}

internal typedef DrillHole = {
  final id:String;
  final xMm:Float;
  final yMm:Float;
  final depthMm:Float;
  final panelId:String;
}

/**
 * Pure-data CNC router toolpath generator and G-code post bridge for nested cabinetry panels.
 *
 * Builds validated `materia.toolpath.path.ToolpathProgram` instances (metres, SI speeds, spoilboard
 * clearance checks) and posts G-code exclusively through `materia.cnc.CncPost`.
 * Zero CAD/OCCT dependencies; portable across `host`, `wasm32`, and `wasm-gc`.
 */
class PanelCnc {
  static inline final EPS = 1e-6;
  static inline final RAPID_RATE_MM_MIN = 6000.0;
  static inline final ROUTER_TOOL_NUMBER = 1;
  static inline final DRILL_TOOL_NUMBER = 2;
  static inline final HINGE_BORE_TOOL_NUMBER = 3;
  static inline final HINGE_PECK_MAX_MM = 6.5;
  static inline final DADO_STEPOVER_RATIO = 0.65;

  /** Parse a case-insensitive router post dialect (`"grbl"`, `"linuxcnc"`, `"fanuc"`) via `materia.cnc.CncPost`. */
  public static function parseDialect(raw:String):Result<CncPostDialect, String> {
    final trimmed = raw.trim().toLowerCase();
    if (trimmed == "") {
      return Err('Unsupported CNC dialect "$raw" (expected "grbl", "linuxcnc", or "fanuc")');
    }
    final normalized = switch trimmed {
      case "linux-cnc" | "emc" | "emc2": "linuxcnc";
      default: trimmed;
    };
    return switch CncPost.parseDialect(normalized, false) {
      case Ok(Grbl): Ok(Grbl);
      case Ok(LinuxCnc): Ok(LinuxCnc);
      case Ok(Fanuc): Ok(Fanuc);
      case Ok(Lathe(_)) | Err(_):
        Err('Unsupported CNC dialect "$raw" (expected "grbl", "linuxcnc", or "fanuc")');
    };
  }

  /** Canonical lowercase string token for a milling `CncPostDialect`. */
  public static function dialectName(dialect:CncPostDialect):String return switch dialect {
    case Grbl: "grbl";
    case LinuxCnc: "linuxcnc";
    case Fanuc: "fanuc";
    case Lathe(diameterMode): diameterMode ? "lathe" : "lathe-radius";
  };

  /** Recommended minimum CNC nesting kerf in mm for `profile` (`toolDiameterMm + 2 mm` clearance). */
  public static function recommendedKerfMm(profile:RouterProfile):Float
    return (profile.toolDiameterMm + 2.0).roundTo(2);

  /** Generate pure-data CNC toolpaths and G-code for every nested sheet in `nesting`. */
  public static function generateAll(nesting:NestingResult, ?profile:RouterProfile):Array<SheetCncProgram> {
    final resolved = profile ?? RouterProfile();
    return [for (sheet in nesting.sheets) generateSheet(sheet, resolved)];
  }

  /**
   * Generate a validated `ToolpathProgram` and posted G-code for one nested cutting sheet.
   *
   * - Orders panels smallest-first to preserve vacuum hold-down.
   * - Optionally runs System-32 vertical shelf-pin bores on side/gable panels before profiling.
   * - Offsets each outer perimeter outward by `toolDiameterMm / 2`, stepping down across passes to
   *   `-(sheet.thicknessMm + spoilboardClearanceMm)` with optional holding tabs on the final pass.
   */
  public static function generateSheet(sheet:NestedSheet, ?profile:RouterProfile):SheetCncProgram {
    final cfg = profile ?? RouterProfile();
    final dialect = switch parseDialect(cfg.dialect) {
      case Ok(d): d;
      case Err(msg): throw Exception(msg);
    };
    validateInputs(sheet, cfg);

    final dialectTok = dialectName(dialect);
    final warnings:Array<String> = [];

    if (sheet.placements.length > 1 && sheet.kerfMm + EPS < cfg.toolDiameterMm) {
      warnings.push('Sheet ${sheet.sheetIndex}: nesting kerf (${formatDim(sheet.kerfMm)} mm) is smaller than '
        + 'router tool diameter (${formatDim(cfg.toolDiameterMm)} mm); adjacent profile cuts may overlap.');
    }

    final ordered = sheet.placements.copy();
    ordered.sort(compareSmallPanelsFirst);

    final highZ = Math.max(cfg.safeZMm, cfg.rapidClearanceZMm);
    final clearZ = Math.min(cfg.safeZMm, cfg.rapidClearanceZMm);
    final totalDepthMm = sheet.thicknessMm + cfg.spoilboardClearanceMm;
    final radius = cfg.toolDiameterMm * 0.5;

    var tabsEnabled = false;
    var tabCount = 0;
    var tabWidthMm = 0.0;
    var tabZMm = -totalDepthMm;
    var useOnionSkin = false;
    var effectiveSkinMm = 0.0;
    switch cfg.holdDown {
      case Tabs(count, widthMm, heightMm):
        tabCount = count;
        tabWidthMm = widthMm;
        tabsEnabled = count > 0 && widthMm > EPS && heightMm > EPS;
        tabZMm = PanelCncMotion.clampTabZ(sheet.thicknessMm, heightMm, -totalDepthMm);
      case OnionSkin(rawSkinMm):
        if (rawSkinMm <= EPS) {
          warnings.push('Sheet ${sheet.sheetIndex}: onion-skin thickness (${formatDim(rawSkinMm)} mm) '
            + 'is non-positive; falling back to no hold-down.');
        } else {
          final maxSkinMm = round3(sheet.thicknessMm * 0.35);
          effectiveSkinMm = Math.min(rawSkinMm, maxSkinMm);
          if (effectiveSkinMm + EPS < rawSkinMm) {
            warnings.push('Sheet ${sheet.sheetIndex}: onion-skin thickness clamped from '
              + '${formatDim(rawSkinMm)} mm to ${formatDim(effectiveSkinMm)} mm '
              + '(max 35% of ${formatDim(sheet.thicknessMm)} mm sheet).');
          }
          useOnionSkin = effectiveSkinMm > EPS;
        }
      case None:
    }

    final roughTotalDepthMm = useOnionSkin ? round3(sheet.thicknessMm - effectiveSkinMm) : totalDepthMm;
    final roughPassCount = ordered.length == 0 ? 0
      : Math.max(1, Math.ceil(roughTotalDepthMm / cfg.cutDepthPerPassMm)).toInt();
    final passCount = if (ordered.length == 0) {
      0;
    } else if (useOnionSkin) {
      roughPassCount + 1;
    } else {
      roughPassCount;
    };

    final drillHoles:Array<DrillHole> = cfg.includeDrilling
      ? collectShelfPinBores(ordered, sheet.thicknessMm, cfg.shelfPinDepthMm) : [];
    final hingeBores:Array<DrillHole> = cfg.includeHingeBores
      ? collectHingeCupBores(ordered, sheet.thicknessMm, cfg.hingeBoreDepthMm) : [];
    final hasDrilling = drillHoles.length > 0;
    final hasHingeBores = hingeBores.length > 0;

    final tools = ToolLibrary();
    final routerFluteM = Math.max(0.035, (sheet.thicknessMm + cfg.spoilboardClearanceMm + 6.0) / 1000.0);
    tools.set(Tool(ROUTER_TOOL_NUMBER, 0.0, cfg.toolDiameterMm / 1000.0, null, routerFluteM, routerFluteM + 0.025));
    if (hasDrilling) {
      final drillFluteM = Math.max(0.03, (cfg.shelfPinDepthMm + 10.0) / 1000.0);
      tools.set(Tool(DRILL_TOOL_NUMBER, 0.0, cfg.drillDiameterMm / 1000.0, null, drillFluteM, drillFluteM + 0.02));
    }
    if (hasHingeBores) {
      final hingeFluteM = Math.max(0.025, (cfg.hingeBoreDepthMm + 8.0) / 1000.0);
      tools.set(Tool(HINGE_BORE_TOOL_NUMBER, 0.0, cfg.hingeBoreDiameterMm / 1000.0, null, hingeFluteM,
        hingeFluteM + 0.025));
    }

    final stock = SetupStock({
      minX: 0.0,
      maxX: sheet.boardLengthMm / 1000.0,
      minY: 0.0,
      maxY: sheet.boardWidthMm / 1000.0,
      top: 0.0,
      bottom: -sheet.thicknessMm / 1000.0,
      safeZ: clearZ / 1000.0,
      spoilboardPlane: -sheet.thicknessMm / 1000.0,
      breakthroughAllowance: cfg.spoilboardClearanceMm / 1000.0
    });
    final setup = Setup("1", Vec3(0.0, 0.0, 0.0), stock);

    final motion = MotionBuilder(0.0, 0.0, highZ, RAPID_RATE_MM_MIN);
    motion.pushOp(ToolpathOp.SetSetup("1", motion.nextProv('sheet:${sheet.sheetIndex}')));
    var cutoutCount = 0;
    var dadoCount = 0;
    var drillCount = 0;
    var hingeBoreCount = 0;

    if (ordered.length == 0) {
      motion.pushOp(ToolpathOp.ToolChange(ROUTER_TOOL_NUMBER, motion.nextProv("tool:router")));
      motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      motion.pushOp(ToolpathOp.End(motion.nextProv("program:end")));
    } else {
      // 1a. Optional System-32 vertical shelf-pin drilling (T2) before any perimeter release cuts.
      if (hasDrilling) {
        final maxSafeDepth = Math.max(1.0, sheet.thicknessMm - 3.0);
        var clampedAny = false;
        motion.pushOp(ToolpathOp.ToolChange(DRILL_TOOL_NUMBER, motion.nextProv("tool:drill")));
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Clockwise, cfg.spindleRpm, motion.nextProv("spindle:on")));
        for (i in 0...drillHoles.length) {
          final hole = drillHoles[i];
          final boreDepthMm = Math.min(hole.depthMm, maxSafeDepth);
          if (boreDepthMm + EPS < hole.depthMm) clampedAny = true;
          final ref = 'drill:${hole.panelId}';
          final traverseZ = i == 0 ? highZ : clearZ;
          if (motion.curZ < traverseZ - EPS) {
            motion.rapidTo(motion.curX, motion.curY, traverseZ, MoveKind.Retract, ref);
          }
          motion.rapidTo(hole.xMm, hole.yMm, motion.curZ, MoveKind.Rapid, ref);
          motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Rapid, ref);
          motion.linearTo(hole.xMm, hole.yMm, -boreDepthMm, cfg.plungeMmMin, MoveKind.Plunge, ref);
          motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Retract, ref);
          drillCount++;
        }
        if (clampedAny) {
          warnings.push('Sheet ${sheet.sheetIndex}: shelf-pin bore depth clamped to ${formatDim(maxSafeDepth)} mm '
            + 'for ${formatDim(sheet.thicknessMm)} mm board.');
        }
        motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, "drill:done");
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      }

      // 1b. Optional 35 mm concealed hinge-cup boring (T3) with chip-clearing peck plunges.
      if (hasHingeBores) {
        final maxSafeHinge = Math.max(1.0, sheet.thicknessMm - 2.5);
        var clampedAny = false;
        motion.pushOp(ToolpathOp.ToolChange(HINGE_BORE_TOOL_NUMBER, motion.nextProv("tool:hinge-bore")));
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Clockwise, cfg.spindleRpm, motion.nextProv("spindle:on")));
        for (i in 0...hingeBores.length) {
          final hole = hingeBores[i];
          final boreDepthMm = Math.min(hole.depthMm, maxSafeHinge);
          if (boreDepthMm + EPS < hole.depthMm) clampedAny = true;
          final ref = 'hinge:${hole.panelId}:${hole.id}';
          final traverseZ = i == 0 ? highZ : clearZ;
          if (motion.curZ < traverseZ - EPS) {
            motion.rapidTo(motion.curX, motion.curY, traverseZ, MoveKind.Retract, ref);
          }
          motion.rapidTo(hole.xMm, hole.yMm, motion.curZ, MoveKind.Rapid, ref);
          motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Rapid, ref);
          final pecks = Math.max(1, Math.ceil(boreDepthMm / HINGE_PECK_MAX_MM)).toInt();
          for (p in 1...(pecks + 1)) {
            final zTarget = p == pecks ? -boreDepthMm : -round3(boreDepthMm * p / pecks);
            motion.linearTo(hole.xMm, hole.yMm, zTarget, cfg.plungeMmMin, MoveKind.Plunge, ref);
            motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Retract, ref);
          }
          hingeBoreCount++;
        }
        if (clampedAny) {
          warnings.push('Sheet ${sheet.sheetIndex}: hinge-cup bore depth clamped to ${formatDim(maxSafeHinge)} mm '
            + 'for ${formatDim(sheet.thicknessMm)} mm board.');
        }
        motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, "hinge:done");
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      }

      // 2. Router T1 operations: blind dados, internal cutouts (before release), and outer perimeters (small panels first).
      motion.pushOp(ToolpathOp.ToolChange(ROUTER_TOOL_NUMBER, motion.nextProv("tool:router")));
      motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Clockwise, cfg.spindleRpm, motion.nextProv("spindle:on")));

      final loopCtx = LoopEmitContext(cfg, highZ, clearZ);
      final emptyTabs:Array<Array<TabInterval>> = [[], [], [], []];

      // 2a. Blind dados across all panels while the sheet is completely uncut for maximum vacuum hold-down.
      if (cfg.includeDados) {
        final dadoOpts = DadoEmitOptions(cfg, highZ, clearZ, warnings);
        for (panel in ordered) {
          for (dado in panel.dados) {
            if (emitPanelDado(motion, sheet, panel, dado, dadoOpts)) {
              dadoCount++;
            }
          }
        }
      }

      // Prepare validated cutout and outer-profile loops once in deterministic small-first order.
      final panelLoops:Array<{cutouts:Array<PreparedLoop>, profile:Null<PreparedLoop>}> = [];
      for (panel in ordered) {
        final cutoutLoops:Array<PreparedLoop> = [];
        for (cutout in panel.cutouts) {
          final cutRef = 'cutout:${panel.panelId}:${cutout.id}';
          final cx0 = round3(panel.x + cutout.xMm + radius);
          final cy0 = round3(panel.y + cutout.yMm + radius);
          final cx1 = round3(panel.x + cutout.xMm + cutout.lengthMm - radius);
          final cy1 = round3(panel.y + cutout.yMm + cutout.widthMm - radius);
          if (cx1 - cx0 <= EPS || cy1 - cy0 <= EPS) {
            warnings.push('Cutout "${cutout.id}" on panel "${panel.panelId}" is too narrow for '
              + '${formatDim(cfg.toolDiameterMm)} mm router bit; skipped.');
            continue;
          }
          if (cx0 < -EPS || cy0 < -EPS || cx1 > sheet.boardLengthMm + EPS || cy1 > sheet.boardWidthMm + EPS) {
            warnings.push('Cutout "${cutout.id}" on panel "${panel.panelId}" exceeds sheet bounds; skipped.');
            continue;
          }
          cutoutCount++;
          cutoutLoops.push(PreparedLoop(PanelCncMotion.rectEdges(cx0, cy0, cx1, cy1), cutRef));
        }

        final ref = 'profile:${panel.panelId}';
        var x0 = panel.x - radius;
        var y0 = panel.y - radius;
        var x1 = panel.x + panel.width + radius;
        var y1 = panel.y + panel.height + radius;

        var clamped = false;
        if (x0 < -EPS) {
          x0 = 0.0;
          clamped = true;
        }
        if (y0 < -EPS) {
          y0 = 0.0;
          clamped = true;
        }
        if (x1 > sheet.boardLengthMm + EPS) {
          x1 = sheet.boardLengthMm;
          clamped = true;
        }
        if (y1 > sheet.boardWidthMm + EPS) {
          y1 = sheet.boardWidthMm;
          clamped = true;
        }
        if (clamped) {
          warnings.push('Panel "${panel.panelId}": outer profile centerline (${formatDim(radius)} mm offset) '
            + 'exceeds sheet bounds (${formatDim(sheet.boardLengthMm)}x${formatDim(sheet.boardWidthMm)} mm); '
            + 'clamped to board envelope.');
        }

        x0 = round3(x0);
        y0 = round3(y0);
        x1 = round3(x1);
        y1 = round3(y1);
        var profileLoop:Null<PreparedLoop> = null;
        if (x1 - x0 <= EPS || y1 - y0 <= EPS) {
          warnings.push('Panel "${panel.panelId}": degenerate profile rectangle skipped.');
        } else {
          profileLoop = PreparedLoop(PanelCncMotion.rectEdges(x0, y0, x1, y1), ref);
        }
        panelLoops.push({cutouts: cutoutLoops, profile: profileLoop});
      }

      if (useOnionSkin) {
        final roughPassDepths = PanelCncMotion.computePassDepths(roughTotalDepthMm, roughPassCount);
        final roughZMm = roughPassDepths[roughPassDepths.length - 1];
        final skimPassDepths = [-round3(totalDepthMm)];

        // 2b. Rough every panel (cutouts then outer perimeter, small-first) down to -(thickness - skinMm)
        //     with no tabs so the unbroken onion skin preserves full vacuum seal across the sheet.
        for (entry in panelLoops) {
          for (cutLoop in entry.cutouts) {
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(cutLoop.edges, roughPassDepths, 0.0, emptyTabs, false,
              tabZMm, cutLoop.featureRef), loopCtx);
          }
          final prof = entry.profile;
          if (prof != null) {
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(prof.edges, roughPassDepths, 0.0, emptyTabs, false,
              tabZMm, prof.featureRef), loopCtx);
          }
        }

        // 2c. Final sheet-wide breakthrough skim pass (small-first) cutting the remaining skin cleanly.
        for (entry in panelLoops) {
          for (cutLoop in entry.cutouts) {
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(cutLoop.edges, skimPassDepths, roughZMm, emptyTabs,
              false, tabZMm, cutLoop.featureRef), loopCtx);
          }
        }
        for (entry in panelLoops) {
          final prof = entry.profile;
          if (prof != null) {
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(prof.edges, skimPassDepths, roughZMm, emptyTabs, false,
              tabZMm, prof.featureRef), loopCtx);
          }
        }
      } else {
        final passDepths = PanelCncMotion.computePassDepths(totalDepthMm, roughPassCount);
        for (entry in panelLoops) {
          for (cutLoop in entry.cutouts) {
            final cutTabs = tabsEnabled ? PanelCncMotion.planTabsForEdges(cutLoop.edges, tabCount, tabWidthMm)
              : emptyTabs;
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(cutLoop.edges, passDepths, 0.0, cutTabs, tabsEnabled,
              tabZMm, cutLoop.featureRef), loopCtx);
          }
          final prof = entry.profile;
          if (prof != null) {
            final edgeTabs = tabsEnabled ? PanelCncMotion.planTabsForEdges(prof.edges, tabCount, tabWidthMm)
              : emptyTabs;
            PanelCncMotion.emitLoopPasses(motion, LoopPassSpec(prof.edges, passDepths, 0.0, edgeTabs, tabsEnabled,
              tabZMm, prof.featureRef), loopCtx);
          }
        }
      }

      motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      motion.pushOp(ToolpathOp.End(motion.nextProv("program:end")));
    }

    final program = ToolpathProgram(motion.ops, tools, [setup]);
    final controller = CncController(CncDialect.LinuxCnc, tools);
    final progNum = '${sheet.sheetIndex}'.padStart(4, "0");
    final comment = 'SHEET $progNum ${sheet.material} ${formatDim(sheet.thicknessMm)}MM';
    final gcode = CncPost.write(program, dialect, controller, sheet.sheetIndex, comment);
    final filename = sheetFilename(sheet, dialectTok);

    final summary = SheetCncSummary(sheet.sheetIndex, sheet.material, sheet.thicknessMm, ordered.length, passCount,
      motion.cutLengthMm.roundTo(2), motion.rapidLengthMm.roundTo(2), motion.estimatedMinutes.roundTo(2), dialectTok,
      warnings, cutoutCount, dadoCount, drillCount, hingeBoreCount);

    return SheetCncProgram(summary, program, gcode, filename);
  }

  static function validateInputs(sheet:NestedSheet, cfg:RouterProfile):Void {
    if (!Math.isFinite(sheet.boardLengthMm) || !Math.isFinite(sheet.boardWidthMm)
      || !Math.isFinite(sheet.thicknessMm) || sheet.boardLengthMm <= 0.0 || sheet.boardWidthMm <= 0.0
      || sheet.thicknessMm <= 0.0) {
      throw Exception('Sheet ${sheet.sheetIndex} requires positive finite board dimensions and thickness');
    }
    if (!Math.isFinite(cfg.toolDiameterMm) || cfg.toolDiameterMm <= 0.0) {
      throw Exception("RouterProfile.toolDiameterMm must be positive and finite");
    }
    if (!Math.isFinite(cfg.cutDepthPerPassMm) || cfg.cutDepthPerPassMm <= 0.0) {
      throw Exception("RouterProfile.cutDepthPerPassMm must be positive and finite");
    }
    if (!Math.isFinite(cfg.spindleRpm) || cfg.spindleRpm <= 0.0) {
      throw Exception("RouterProfile.spindleRpm must be positive and finite");
    }
    if (!Math.isFinite(cfg.feedMmMin) || cfg.feedMmMin <= 0.0 || !Math.isFinite(cfg.plungeMmMin)
      || cfg.plungeMmMin <= 0.0) {
      throw Exception("RouterProfile feed and plunge rates must be positive and finite");
    }
    if (!Math.isFinite(cfg.safeZMm) || cfg.safeZMm <= 0.0 || !Math.isFinite(cfg.rapidClearanceZMm)
      || cfg.rapidClearanceZMm <= 0.0) {
      throw Exception("RouterProfile safeZMm and rapidClearanceZMm must be positive and finite");
    }
    if (!Math.isFinite(cfg.spoilboardClearanceMm) || cfg.spoilboardClearanceMm < 0.0) {
      throw Exception("RouterProfile.spoilboardClearanceMm cannot be negative");
    }
    if (!Math.isFinite(cfg.rampLengthMm) || cfg.rampLengthMm < 0.0) {
      throw Exception("RouterProfile.rampLengthMm cannot be negative");
    }
    switch cfg.holdDown {
      case Tabs(count, widthMm, heightMm):
        if (count < 0 || !Math.isFinite(widthMm) || widthMm < 0.0
          || !Math.isFinite(heightMm) || heightMm < 0.0) {
          throw Exception("RouterProfile holding tab dimensions cannot be negative");
        }
      case OnionSkin(skinThicknessMm):
        if (!Math.isFinite(skinThicknessMm) || skinThicknessMm < 0.0) {
          throw Exception("RouterProfile onion-skin thickness cannot be negative");
        }
      case None:
    }
    if (cfg.includeDrilling && (!Math.isFinite(cfg.drillDiameterMm) || cfg.drillDiameterMm <= 0.0
      || !Math.isFinite(cfg.shelfPinDepthMm) || cfg.shelfPinDepthMm <= 0.0)) {
      throw Exception("RouterProfile drillDiameterMm and shelfPinDepthMm must be positive when includeDrilling is true");
    }
    if (cfg.includeHingeBores && (!Math.isFinite(cfg.hingeBoreDiameterMm) || cfg.hingeBoreDiameterMm <= 0.0
      || !Math.isFinite(cfg.hingeBoreDepthMm) || cfg.hingeBoreDepthMm <= 0.0)) {
      throw Exception("RouterProfile hingeBoreDiameterMm and hingeBoreDepthMm must be positive when includeHingeBores is true");
    }
  }

  static function compareSmallPanelsFirst(a:PlacedPanel, b:PlacedPanel):Int {
    final areaCmp = Comparison.compare(a.areaM2(), b.areaM2());
    if (areaCmp != 0) return areaCmp;
    final idCmp = Comparison.compare(a.panelId, b.panelId);
    if (idCmp != 0) return idCmp;
    final xCmp = Comparison.compare(a.x, b.x);
    if (xCmp != 0) return xCmp;
    return Comparison.compare(a.y, b.y);
  }

  static function emitPanelDado(motion:MotionBuilder, sheet:NestedSheet, panel:PlacedPanel, dado:PanelDado,
      opts:DadoEmitOptions):Bool {
    final cfg = opts.cfg;
    final highZ = opts.highZ;
    final clearZ = opts.clearZ;
    final warnings = opts.warnings;
    if (dado.lengthMm <= EPS || dado.widthMm <= EPS || dado.depthMm <= EPS) return false;
    final horizontal = dado.lengthMm >= dado.widthMm;
    final grooveW = horizontal ? dado.widthMm : dado.lengthMm;
    final radius = cfg.toolDiameterMm * 0.5;
    if (grooveW + EPS < cfg.toolDiameterMm) {
      warnings.push('Dado "${dado.id}" on panel "${panel.panelId}" (${formatDim(grooveW)} mm wide) is narrower than '
        + '${formatDim(cfg.toolDiameterMm)} mm router bit; skipped.');
      return false;
    }

    final maxSafeDepth = Math.max(1.0, sheet.thicknessMm - 2.0);
    final depthMm = Math.min(dado.depthMm, maxSafeDepth);
    if (depthMm + EPS < dado.depthMm) {
      warnings.push('Dado "${dado.id}" on panel "${panel.panelId}" depth clamped from ${formatDim(dado.depthMm)} mm '
        + 'to ${formatDim(depthMm)} mm for ${formatDim(sheet.thicknessMm)} mm board.');
    }

    final openInset = Math.max(0.0, radius - Math.max(0.0, sheet.kerfMm - 0.25));
    final dx0 = panel.x + dado.xMm;
    final dy0 = panel.y + dado.yMm;
    final dx1 = dx0 + dado.lengthMm;
    final dy1 = dy0 + dado.widthMm;

    var longStart:Float;
    var longEnd:Float;
    var wMin:Float;
    var wMax:Float;
    if (horizontal) {
      final startOpen = dado.xMm <= EPS;
      final endOpen = dado.xMm + dado.lengthMm >= panel.width - EPS;
      longStart = Math.max(radius, dx0 + (startOpen ? openInset : radius));
      longEnd = Math.min(sheet.boardLengthMm - radius, dx1 - (endOpen ? openInset : radius));
      wMin = dy0 + radius;
      wMax = dy1 - radius;
    } else {
      final startOpen = dado.yMm <= EPS;
      final endOpen = dado.yMm + dado.widthMm >= panel.height - EPS;
      longStart = Math.max(radius, dy0 + (startOpen ? openInset : radius));
      longEnd = Math.min(sheet.boardWidthMm - radius, dy1 - (endOpen ? openInset : radius));
      wMin = dx0 + radius;
      wMax = dx1 - radius;
    }
    longStart = round3(longStart);
    longEnd = round3(longEnd);
    wMin = round3(wMin);
    wMax = round3(wMax);
    if (longEnd - longStart <= EPS) return false;

    final lanes = computeDadoLanes(wMin, wMax, cfg.toolDiameterMm * DADO_STEPOVER_RATIO);
    final passCount = Math.max(1, Math.ceil(depthMm / cfg.cutDepthPerPassMm)).toInt();
    final passDepths = PanelCncMotion.computePassDepths(depthMm, passCount);
    final ref = 'dado:${panel.panelId}:${dado.id}';

    final startX = horizontal ? longStart : lanes[0];
    final startY = horizontal ? lanes[0] : longStart;
    motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, ref);
    motion.rapidTo(startX, startY, highZ, MoveKind.Rapid, ref);
    motion.rapidTo(startX, startY, clearZ, MoveKind.Rapid, ref);

    var forward = true;
    for (pIdx in 0...passDepths.length) {
      final zMm = passDepths[pIdx];
      if (pIdx > 0) {
        motion.rapidTo(motion.curX, motion.curY, clearZ, MoveKind.Retract, ref);
        motion.rapidTo(startX, startY, clearZ, MoveKind.Rapid, ref);
        forward = true;
      }
      motion.linearTo(startX, startY, zMm, cfg.plungeMmMin, MoveKind.Plunge, ref);
      for (lIdx in 0...lanes.length) {
        final lane = lanes[lIdx];
        final aLong = forward ? longStart : longEnd;
        final bLong = forward ? longEnd : longStart;
        final ax = horizontal ? aLong : lane;
        final ay = horizontal ? lane : aLong;
        final bx = horizontal ? bLong : lane;
        final by = horizontal ? lane : bLong;
        if (lIdx > 0) {
          motion.linearTo(ax, ay, zMm, cfg.feedMmMin, MoveKind.Cut, ref);
        }
        motion.linearTo(bx, by, zMm, cfg.feedMmMin, MoveKind.Cut, ref);
        forward = !forward;
      }
    }
    motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, ref);
    return true;
  }

  static function computeDadoLanes(wMin:Float, wMax:Float, maxStepMm:Float):Array<Float> {
    final span = wMax - wMin;
    if (span <= EPS) return [round3((wMin + wMax) * 0.5)];
    final steps = Math.max(1, Math.ceil(span / Math.max(0.5, maxStepMm))).toInt();
    final out:Array<Float> = [];
    for (i in 0...(steps + 1)) {
      out.push(round3(wMin + span * i / steps));
    }
    return out;
  }

  internal static function collectShelfPinBores(panels:Array<PlacedPanel>, sheetThicknessMm:Float,
      defaultDepthMm:Float):Array<DrillHole> {
    if (sheetThicknessMm < 14.0) return [];
    final holes:Array<DrillHole> = [];
    for (panel in panels) {
      for (b in panel.drills) {
        if (b.kind == "hinge_cup") continue;
        holes.push({
          id: b.id,
          xMm: round3(panel.x + b.xMm),
          yMm: round3(panel.y + b.yMm),
          depthMm: b.depthMm > EPS ? b.depthMm : defaultDepthMm,
          panelId: panel.panelId
        });
      }
    }
    return holes;
  }

  internal static function collectHingeCupBores(panels:Array<PlacedPanel>, sheetThicknessMm:Float,
      defaultDepthMm:Float):Array<DrillHole> {
    if (sheetThicknessMm < 12.0) return [];
    final holes:Array<DrillHole> = [];
    for (panel in panels) {
      for (b in panel.drills) {
        if (b.kind != "hinge_cup") continue;
        holes.push({
          id: b.id,
          xMm: round3(panel.x + b.xMm),
          yMm: round3(panel.y + b.yMm),
          depthMm: b.depthMm > EPS ? b.depthMm : defaultDepthMm,
          panelId: panel.panelId
        });
      }
    }
    return holes;
  }

  static function sheetFilename(sheet:NestedSheet, dialectTok:String):String {
    final idx = sheet.sheetIndex < 10 ? '0${sheet.sheetIndex}' : '${sheet.sheetIndex}';
    final matSlug = slugify(sheet.material);
    final thickTok = formatDim(sheet.thicknessMm).replace(".", "p");
    return 'sheet-$idx-$matSlug-${thickTok}mm-$dialectTok.nc';
  }

  static function round3(v:Float):Float return v.roundTo(3);

  static function formatDim(v:Float):String {
    final rounded = v.roundTo(2);
    if (Math.abs(rounded - Math.floor(rounded)) < EPS) return Numbers.fixed(rounded, 0);
    final one = v.roundTo(1);
    if (Math.abs(rounded - one) < EPS) return Numbers.fixed(one, 1);
    return Numbers.fixed(rounded, 2);
  }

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
    var raw = out.toString();
    if (raw == "") return "board";
    while (raw.endsWith("-")) raw = raw.removeSuffix("-");
    return raw == "" ? "board" : raw;
  }
}
