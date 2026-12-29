package materia.cabinetry;

import materia.cabinetry.PanelNesting.NestedSheet;
import materia.cabinetry.PanelNesting.NestingResult;
import materia.cabinetry.PanelNesting.PlacedPanel;
import materia.cnc.CncController;
import materia.cnc.CncDialect;
import materia.cnc.CncPost;
import materia.cnc.CncPost.CncPostDialect;
import materia.spatial.Vec3;
import std.Comparison;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.MoveKind;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.SpindleDirection;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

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
  /** Holding tabs per panel on the final breakthrough pass (`0` disables tabs). */
  public final tabCount:Int = 2;
  /** Width of each holding tab along the perimeter in mm. */
  public final tabWidthMm:Float = 12.0;
  /** Remaining material height of each holding tab above sheet bottom in mm. */
  public final tabHeightMm:Float = 2.5;
  /** Extra breakthrough allowance into the sacrificial spoilboard below sheet bottom in mm. */
  public final spoilboardClearanceMm:Float = 0.2;
  /** Target controller post dialect: `"grbl"`, `"linuxcnc"`, or `"fanuc"`. */
  public final dialect:String = "grbl";
  /** When true, drill System-32 vertical shelf-pin bores on side/gable panels before perimeter profiling. */
  public final includeDrilling:Bool = false;
  /** Shelf-pin drill bit diameter in mm (standard European System-32 = 5 mm). */
  public final drillDiameterMm:Float = 5.0;
  /** Shelf-pin bore depth below sheet top in mm. */
  public final shelfPinDepthMm:Float = 12.0;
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
}

/** Complete pure-data CNC toolpath program, posted G-code, summary, and filename for one sheet. */
struct SheetCncProgram {
  public final summary:SheetCncSummary;
  public final program:ToolpathProgram;
  public final gcode:String;
  public final filename:String;
}

/** Closed outward-CCW triangle mesh in metres (stock-centred frame) representing expected finished panels. */
struct TargetTriangleMesh {
  public final positions:Array<Float>;
  public final indices:Array<Int>;
}

private typedef DrillHole = {
  final xMm:Float;
  final yMm:Float;
  final panelId:String;
}

private typedef TabInterval = {
  final startMm:Float;
  final endMm:Float;
}

private typedef ProfileEdge = {
  final x0:Float;
  final y0:Float;
  final x1:Float;
  final y1:Float;
  final length:Float;
}

/** Depths, feeds and provenance shared by every edge of one profile pass. */
private typedef EdgeCut = {
  final zMm:Float;
  final tabZMm:Float;
  final feedMmMin:Float;
  final plungeMmMin:Float;
  final featureRef:String;
}

private class MotionBuilder {
  public final ops:Array<ToolpathOp> = [];
  public var cutLengthMm:Float = 0.0;
  public var rapidLengthMm:Float = 0.0;
  public var estimatedMinutes:Float = 0.0;
  public var curX:Float;
  public var curY:Float;
  public var curZ:Float;
  var opIndex:Int = 1;

  public function new(startX:Float, startY:Float, startZ:Float, final rapidRateMmMin:Float) {
    curX = startX;
    curY = startY;
    curZ = startZ;
  }

  public function nextProv(?featureRef:String):Provenance {
    final p = Provenance.cam(opIndex, featureRef);
    opIndex++;
    return p;
  }

  public function pushOp(op:ToolpathOp):Void ops.push(op);

  public function rapidTo(xMm:Float, yMm:Float, zMm:Float, kind:MoveKind = Rapid, ?featureRef:String):Void {
    final dx = xMm - curX;
    final dy = yMm - curY;
    final dz = zMm - curZ;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist <= 1e-6) return;
    ops.push(ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(curX / 1000.0, curY / 1000.0, curZ / 1000.0),
      Vec3(xMm / 1000.0, yMm / 1000.0, zMm / 1000.0)),
      0.0, 0.0, nextProv(featureRef)));
    rapidLengthMm += dist;
    estimatedMinutes += dist / rapidRateMmMin;
    curX = xMm;
    curY = yMm;
    curZ = zMm;
  }

  public function linearTo(xMm:Float, yMm:Float, zMm:Float, feedMmMin:Float, kind:MoveKind = Cut,
      ?featureRef:String):Void {
    final dx = xMm - curX;
    final dy = yMm - curY;
    final dz = zMm - curZ;
    final dist = Math.sqrt(dx * dx + dy * dy + dz * dz);
    if (dist <= 1e-6) return;
    ops.push(ToolpathOp.Move(kind,
      PathGeometry.Line(Vec3(curX / 1000.0, curY / 1000.0, curZ / 1000.0),
      Vec3(xMm / 1000.0, yMm / 1000.0, zMm / 1000.0)),
      feedMmMin / 60000.0, 0.0, nextProv(featureRef)));
    cutLengthMm += dist;
    estimatedMinutes += dist / feedMmMin;
    curX = xMm;
    curY = yMm;
    curZ = zMm;
  }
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
  static inline final SYSTEM32_PITCH_MM = 32.0;
  static inline final SYSTEM32_EDGE_SETBACK_MM = 37.0;
  static inline final SYSTEM32_END_MARGIN_MM = 128.0;
  static inline final ROUTER_TOOL_NUMBER = 1;
  static inline final DRILL_TOOL_NUMBER = 2;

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
    final passCount = ordered.length == 0 ? 0
      : Math.max(1, Math.ceil(totalDepthMm / cfg.cutDepthPerPassMm)).toInt();
    final radius = cfg.toolDiameterMm * 0.5;

    final drillHoles:Array<DrillHole> = cfg.includeDrilling ? collectShelfPinBores(ordered, sheet.thicknessMm) : [];
    final hasDrilling = drillHoles.length > 0;

    final tools = ToolLibrary();
    final routerFluteM = Math.max(0.035, (sheet.thicknessMm + cfg.spoilboardClearanceMm + 6.0) / 1000.0);
    tools.set(Tool(ROUTER_TOOL_NUMBER, 0.0, cfg.toolDiameterMm / 1000.0, null, routerFluteM, routerFluteM + 0.025));
    if (hasDrilling) {
      final drillFluteM = Math.max(0.03, (cfg.shelfPinDepthMm + 10.0) / 1000.0);
      tools.set(Tool(DRILL_TOOL_NUMBER, 0.0, cfg.drillDiameterMm / 1000.0, null, drillFluteM, drillFluteM + 0.02));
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

    if (ordered.length == 0) {
      motion.pushOp(ToolpathOp.ToolChange(ROUTER_TOOL_NUMBER, motion.nextProv("tool:router")));
      motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      motion.pushOp(ToolpathOp.End(motion.nextProv("program:end")));
    } else {
      // 1. Optional System-32 vertical shelf-pin drilling before any perimeter release cuts.
      if (hasDrilling) {
        final boreDepthMm = Math.min(cfg.shelfPinDepthMm, Math.max(1.0, sheet.thicknessMm - 3.0));
        if (boreDepthMm + EPS < cfg.shelfPinDepthMm) {
          warnings.push('Sheet ${sheet.sheetIndex}: shelf-pin bore depth clamped from '
            + '${formatDim(cfg.shelfPinDepthMm)} mm to ${formatDim(boreDepthMm)} mm for '
            + '${formatDim(sheet.thicknessMm)} mm board.');
        }
        motion.pushOp(ToolpathOp.ToolChange(DRILL_TOOL_NUMBER, motion.nextProv("tool:drill")));
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Clockwise, cfg.spindleRpm, motion.nextProv("spindle:on")));
        for (i in 0...drillHoles.length) {
          final hole = drillHoles[i];
          final ref = 'drill:${hole.panelId}';
          final traverseZ = i == 0 ? highZ : clearZ;
          if (motion.curZ < traverseZ - EPS) {
            motion.rapidTo(motion.curX, motion.curY, traverseZ, MoveKind.Retract, ref);
          }
          motion.rapidTo(hole.xMm, hole.yMm, motion.curZ, MoveKind.Rapid, ref);
          motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Rapid, ref);
          motion.linearTo(hole.xMm, hole.yMm, -boreDepthMm, cfg.plungeMmMin, MoveKind.Plunge, ref);
          motion.rapidTo(hole.xMm, hole.yMm, clearZ, MoveKind.Retract, ref);
        }
        motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, "drill:done");
        motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Off, 0.0, motion.nextProv("spindle:off")));
      }

      // 2. Internal cutouts (before outer release) and outer perimeter profile cuts (small panels first).
      motion.pushOp(ToolpathOp.ToolChange(ROUTER_TOOL_NUMBER, motion.nextProv("tool:router")));
      motion.pushOp(ToolpathOp.Spindle(SpindleDirection.Clockwise, cfg.spindleRpm, motion.nextProv("spindle:on")));

      final passDepths = computePassDepths(totalDepthMm, passCount);
      final tabsEnabled = cfg.tabCount > 0 && cfg.tabWidthMm > EPS && cfg.tabHeightMm > EPS;
      final tabZMm = clampTabZ(sheet.thicknessMm, cfg.tabHeightMm, -totalDepthMm);

      for (panel in ordered) {
        // 2a. Internal through-cutouts (e.g. sink/hob worktop openings) offset INWARD by tool radius,
        // machined while the panel is still fully held by the uncut outer sheet.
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
          final cutEdges:Array<ProfileEdge> = [
            {x0: cx0, y0: cy0, x1: cx1, y1: cy0, length: cx1 - cx0},
            {x0: cx1, y0: cy0, x1: cx1, y1: cy1, length: cy1 - cy0},
            {x0: cx1, y0: cy1, x1: cx0, y1: cy1, length: cx1 - cx0},
            {x0: cx0, y0: cy1, x1: cx0, y1: cy0, length: cy1 - cy0}
          ];
          final cutTabs = tabsEnabled ? planTabsForEdges(cutEdges, cfg.tabCount, cfg.tabWidthMm) : [[], [], [], []];
          motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, cutRef);
          motion.rapidTo(cx0, cy0, highZ, MoveKind.Rapid, cutRef);
          motion.rapidTo(cx0, cy0, clearZ, MoveKind.Rapid, cutRef);
          for (pIdx in 0...passDepths.length) {
            final zMm = passDepths[pIdx];
            final isFinalPass = pIdx == passDepths.length - 1;
            motion.linearTo(cx0, cy0, zMm, cfg.plungeMmMin, MoveKind.Plunge, cutRef);
            for (eIdx in 0...cutEdges.length) {
              final edge = cutEdges[eIdx];
              final tabs = isFinalPass ? cutTabs[eIdx] : [];
              emitProfileEdge(motion, edge, tabs,
                {zMm: zMm, tabZMm: tabZMm, feedMmMin: cfg.feedMmMin, plungeMmMin: cfg.plungeMmMin, featureRef: cutRef});
            }
          }
          motion.rapidTo(cx0, cy0, highZ, MoveKind.Retract, cutRef);
        }

        // 2b. Outer perimeter release cut offset OUTWARD by tool radius.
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
        if (x1 - x0 <= EPS || y1 - y0 <= EPS) {
          warnings.push('Panel "${panel.panelId}": degenerate profile rectangle skipped.');
          continue;
        }

        final edges:Array<ProfileEdge> = [
          {x0: x0, y0: y0, x1: x1, y1: y0, length: x1 - x0},
          {x0: x1, y0: y0, x1: x1, y1: y1, length: y1 - y0},
          {x0: x1, y0: y1, x1: x0, y1: y1, length: x1 - x0},
          {x0: x0, y0: y1, x1: x0, y1: y0, length: y1 - y0}
        ];
        final edgeTabs = tabsEnabled ? planTabsForEdges(edges, cfg.tabCount, cfg.tabWidthMm) : [[], [], [], []];

        // Rapid safely to the panel entry corner at highZ, then drop to rapidClearanceZMm.
        motion.rapidTo(motion.curX, motion.curY, highZ, MoveKind.Retract, ref);
        motion.rapidTo(x0, y0, highZ, MoveKind.Rapid, ref);
        motion.rapidTo(x0, y0, clearZ, MoveKind.Rapid, ref);

        for (pIdx in 0...passDepths.length) {
          final zMm = passDepths[pIdx];
          final isFinalPass = pIdx == passDepths.length - 1;
          motion.linearTo(x0, y0, zMm, cfg.plungeMmMin, MoveKind.Plunge, ref);

          for (eIdx in 0...edges.length) {
            final edge = edges[eIdx];
            final tabs = isFinalPass ? edgeTabs[eIdx] : [];
            emitProfileEdge(motion, edge, tabs,
              {zMm: zMm, tabZMm: tabZMm, feedMmMin: cfg.feedMmMin, plungeMmMin: cfg.plungeMmMin, featureRef: ref});
          }
        }

        motion.rapidTo(x0, y0, highZ, MoveKind.Retract, ref);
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
      warnings, cutoutCount);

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
    if (cfg.tabCount < 0 || !Math.isFinite(cfg.tabWidthMm) || cfg.tabWidthMm < 0.0
      || !Math.isFinite(cfg.tabHeightMm) || cfg.tabHeightMm < 0.0) {
      throw Exception("RouterProfile holding tab dimensions cannot be negative");
    }
    if (cfg.includeDrilling && (!Math.isFinite(cfg.drillDiameterMm) || cfg.drillDiameterMm <= 0.0
      || !Math.isFinite(cfg.shelfPinDepthMm) || cfg.shelfPinDepthMm <= 0.0)) {
      throw Exception("RouterProfile drillDiameterMm and shelfPinDepthMm must be positive when includeDrilling is true");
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

  static function computePassDepths(totalDepthMm:Float, passCount:Int):Array<Float> {
    final out:Array<Float> = [];
    for (i in 1...(passCount + 1)) {
      final depth = i == passCount ? totalDepthMm : round3(totalDepthMm * i / passCount);
      out.push(-depth);
    }
    return out;
  }

  static function clampTabZ(thicknessMm:Float, tabHeightMm:Float, finalZMm:Float):Float {
    final raw = -(thicknessMm - tabHeightMm);
    if (raw > 0.0) return 0.0;
    if (raw < finalZMm) return finalZMm;
    return round3(raw);
  }

  static function planTabsForEdges(edges:Array<ProfileEdge>, tabCount:Int,
      tabWidthMm:Float):Array<Array<TabInterval>> {
    final result:Array<Array<TabInterval>> = [[], [], [], []];
    if (tabCount <= 0 || tabWidthMm <= EPS) return result;

    // Prioritize the two longest opposite edges so 2 tabs always balance symmetrically across the panel.
    final horizontalLonger = edges[0].length >= edges[1].length;
    final priorityOrder = horizontalLonger ? [0, 2, 1, 3] : [1, 3, 0, 2];

    final counts = [0, 0, 0, 0];
    var eligibleAny = false;
    for (idx in priorityOrder) {
      if (maxTabsOnEdge(edges[idx].length, tabWidthMm) > 0) {
        eligibleAny = true;
        break;
      }
    }
    if (!eligibleAny) return result;

    var remaining = tabCount;
    var safety = 0;
    while (remaining > 0 && safety < tabCount * 4 + 4) {
      safety++;
      var placedThisRound = false;
      for (idx in priorityOrder) {
        if (remaining <= 0) break;
        final cap = maxTabsOnEdge(edges[idx].length, tabWidthMm);
        if (counts[idx] < cap) {
          counts[idx]++;
          remaining--;
          placedThisRound = true;
        }
      }
      if (!placedThisRound) break;
    }

    for (eIdx in 0...4) {
      final k = counts[eIdx];
      if (k <= 0) continue;
      final len = edges[eIdx].length;
      final halfW = tabWidthMm * 0.5;
      for (j in 0...k) {
        final center = len * (j + 1) / (k + 1);
        final start = round3(Math.max(1.0, center - halfW));
        final end = round3(Math.min(len - 1.0, center + halfW));
        if (end - start > EPS) {
          result[eIdx].push({startMm: start, endMm: end});
        }
      }
    }
    return result;
  }

  static function maxTabsOnEdge(edgeLengthMm:Float, tabWidthMm:Float):Int {
    final cornerMargin = Math.min(10.0, edgeLengthMm * 0.15);
    final usable = edgeLengthMm - 2.0 * cornerMargin;
    if (usable < tabWidthMm + 2.0) return 0;
    return Math.max(1, Math.floor(usable / (tabWidthMm + 10.0))).toInt();
  }

  static function emitProfileEdge(motion:MotionBuilder, edge:ProfileEdge, tabs:Array<TabInterval>,
      cut:EdgeCut):Void {
    final zMm = cut.zMm;
    final tabZMm = cut.tabZMm;
    final feedMmMin = cut.feedMmMin;
    final plungeMmMin = cut.plungeMmMin;
    final featureRef = cut.featureRef;
    if (tabs.length == 0 || tabZMm <= zMm + EPS) {
      motion.linearTo(edge.x1, edge.y1, zMm, feedMmMin, MoveKind.Cut, featureRef);
      return;
    }
    final ux = (edge.x1 - edge.x0) / edge.length;
    final uy = (edge.y1 - edge.y0) / edge.length;

    for (tab in tabs) {
      final sx = round3(edge.x0 + ux * tab.startMm);
      final sy = round3(edge.y0 + uy * tab.startMm);
      final ex = round3(edge.x0 + ux * tab.endMm);
      final ey = round3(edge.y0 + uy * tab.endMm);
      // Cut to tab entry, lift to tabZMm, traverse across tab, plunge back to final depth.
      motion.linearTo(sx, sy, zMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(sx, sy, tabZMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(ex, ey, tabZMm, feedMmMin, MoveKind.Cut, featureRef);
      motion.linearTo(ex, ey, zMm, plungeMmMin, MoveKind.Plunge, featureRef);
    }
    motion.linearTo(edge.x1, edge.y1, zMm, feedMmMin, MoveKind.Cut, featureRef);
  }

  static function collectShelfPinBores(panels:Array<PlacedPanel>, sheetThicknessMm:Float):Array<DrillHole> {
    if (sheetThicknessMm < 14.0) return [];
    final holes:Array<DrillHole> = [];
    for (panel in panels) {
      if (!isSideGablePanel(panel)) continue;
      // Gable blanks have lengthMm = cabinet height, widthMm = cabinet depth.
      // When unrotated: X runs along height (`panel.width`), Y runs along depth (`panel.height`).
      // When rotated 90 deg: X runs along depth (`panel.width`), Y runs along height (`panel.height`).
      final heightSpan = panel.rotated ? panel.height : panel.width;
      final depthSpan = panel.rotated ? panel.width : panel.height;
      if (heightSpan < 256.0 || depthSpan < 150.0) continue;

      final endMargin = heightSpan >= 2.0 * SYSTEM32_END_MARGIN_MM + SYSTEM32_PITCH_MM
        ? SYSTEM32_END_MARGIN_MM : 64.0;
      final usableHeight = heightSpan - 2.0 * endMargin;
      if (usableHeight < SYSTEM32_PITCH_MM) continue;
      final holeSteps = Math.floor(usableHeight / SYSTEM32_PITCH_MM);
      final colOffsets = [SYSTEM32_EDGE_SETBACK_MM, depthSpan - SYSTEM32_EDGE_SETBACK_MM];

      for (col in colOffsets) {
        if (col <= 10.0 || col >= depthSpan - 10.0) continue;
        for (step in 0...(holeSteps + 1)) {
          final alongH = endMargin + step * SYSTEM32_PITCH_MM;
          final hx = round3(panel.x + (panel.rotated ? col : alongH));
          final hy = round3(panel.y + (panel.rotated ? alongH : col));
          holes.push({xMm: hx, yMm: hy, panelId: panel.panelId});
        }
      }
    }
    return holes;
  }

  static function isSideGablePanel(panel:PlacedPanel):Bool {
    final idLower = panel.panelId.toLowerCase();
    final labelLower = panel.label.toLowerCase();
    if (idLower.contains("drawer") || labelLower.contains("drawer")) return false;
    return idLower.endsWith("/left") || idLower.endsWith("/right") || idLower == "left" || idLower == "right";
  }

  /**
   * Build a closed outward-CCW triangle mesh (in metres, centred in the sheet's stock frame) representing every
   * placed panel on `sheet`, subtracting any internal rectangular `cutouts`. Suitable for `materia.stock.Stock.fromTriangles`
   * deviation and gouge verification without any CAD/OCCT dependency.
   */
  public static function targetPanelMesh(sheet:NestedSheet):TargetTriangleMesh {
    final positions:Array<Float> = [];
    final indices:Array<Int> = [];
    final cx = sheet.boardLengthMm * 0.5;
    final cy = sheet.boardWidthMm * 0.5;
    final halfT = sheet.thicknessMm * 0.5;
    final z0 = -halfT / 1000.0;
    final z1 = halfT / 1000.0;

    for (panel in sheet.placements) {
      if (panel.cutouts.length == 0) {
        appendOutwardBox(positions, indices, (panel.x - cx) / 1000.0, (panel.y - cy) / 1000.0, z0,
          (panel.x + panel.width - cx) / 1000.0, (panel.y + panel.height - cy) / 1000.0, z1);
        continue;
      }
      final xs:Array<Float> = [0.0, panel.width];
      final ys:Array<Float> = [0.0, panel.height];
      for (c in panel.cutouts) {
        final ax = Math.max(0.0, Math.min(panel.width, c.xMm));
        final bx = Math.max(0.0, Math.min(panel.width, c.xMm + c.lengthMm));
        final ay = Math.max(0.0, Math.min(panel.height, c.yMm));
        final by = Math.max(0.0, Math.min(panel.height, c.yMm + c.widthMm));
        if (bx - ax > EPS && by - ay > EPS) {
          xs.push(ax);
          xs.push(bx);
          ys.push(ay);
          ys.push(by);
        }
      }
      final ux = uniqueSorted(xs);
      final uy = uniqueSorted(ys);
      for (ix in 0...(ux.length - 1)) {
        final x0 = ux[ix];
        final x1 = ux[ix + 1];
        final midX = (x0 + x1) * 0.5;
        for (iy in 0...(uy.length - 1)) {
          final y0 = uy[iy];
          final y1 = uy[iy + 1];
          final midY = (y0 + y1) * 0.5;
          var insideCutout = false;
          for (c in panel.cutouts) {
            if (midX > c.xMm + EPS && midX < c.xMm + c.lengthMm - EPS && midY > c.yMm + EPS
              && midY < c.yMm + c.widthMm - EPS) {
              insideCutout = true;
              break;
            }
          }
          if (!insideCutout) {
            appendOutwardBox(positions, indices, (panel.x + x0 - cx) / 1000.0, (panel.y + y0 - cy) / 1000.0, z0,
              (panel.x + x1 - cx) / 1000.0, (panel.y + y1 - cy) / 1000.0, z1);
          }
        }
      }
    }
    return TargetTriangleMesh(positions, indices);
  }

  static function uniqueSorted(values:Array<Float>):Array<Float> {
    final sorted = values.copy();
    sorted.sort((a, b) -> Comparison.compare(a, b));
    final out:Array<Float> = [];
    for (v in sorted) {
      if (out.length == 0 || Math.abs(v - out[out.length - 1]) > 1e-4) out.push(v);
    }
    return out;
  }

  static function appendOutwardBox(positions:Array<Float>, indices:Array<Int>, minX:Float, minY:Float, minZ:Float,
      maxX:Float, maxY:Float, maxZ:Float):Void {
    final base = (positions.length / 3).toInt();
    final verts = [
      minX, minY, minZ,
      maxX, minY, minZ,
      maxX, maxY, minZ,
      minX, maxY, minZ,
      minX, minY, maxZ,
      maxX, minY, maxZ,
      maxX, maxY, maxZ,
      minX, maxY, maxZ
    ];
    for (v in verts) positions.push(v);
    // Outward counter-clockwise faces: bottom (-Z), top (+Z), south (-Y), north (+Y), west (-X), east (+X).
    final tris = [
      0, 3, 2, 0, 2, 1,
      4, 5, 6, 4, 6, 7,
      0, 1, 5, 0, 5, 4,
      3, 7, 6, 3, 6, 2,
      0, 4, 7, 0, 7, 3,
      1, 2, 6, 1, 6, 5
    ];
    for (t in tris) indices.push(base + t);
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
