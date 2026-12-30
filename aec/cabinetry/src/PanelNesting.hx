package materia.cabinetry;

import materia.cabinetry.CabinetUnits.CabinetHardware;
import materia.cabinetry.CabinetUnits.EdgeBanding;
import materia.cabinetry.CabinetUnits.EdgeBandingSummary;
import materia.cabinetry.CabinetUnits.GrainDirection;
import materia.cabinetry.CabinetUnits.PanelCutout;
import materia.cabinetry.CabinetUnits.PanelDado;
import materia.cabinetry.CabinetUnits.PanelDrill;
import materia.cabinetry.CabinetUnits.PanelPiece;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.DrawingLayer;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.Svg;
import materia.spatial.Vec2;
import std.Comparison;
import std.collections.ReadonlyArray;
import std.text.Numbers;
import std.text.StringBuilder;

/** Sheet-stock cutting process controlling default nesting kerf between adjacent panels. */
enum SheetCuttingMode {
  /** Nested-based CNC router (8 mm default kerf clearing a 6 mm bit). */
  CncRouter;
  /** Sliding-table or beam panel saw (4 mm blade kerf). */
  PanelSaw;
}

/** Standard sheet-stock board specification for 2D CNC/panel-saw nesting. */
struct SheetBoardSpec implements Equatable {
  /** Sheet length along X (primary grain direction when `grainLocked` is true) in mm. */
  public final lengthMm:Float = 2800.0;
  /** Sheet width along Y in mm. */
  public final widthMm:Float = 2070.0;
  /** Nominal board thickness in mm (e.g. 18, 16, or 8 mm). */
  public final thicknessMm:Float = 18.0;
  /** Saw blade or router bit kerf spacing between adjacent cuts in mm. */
  public final kerfMm:Float = 4.0;
  /** Perimeter squaring trim margin removed from all four board edges in mm. */
  public final trimMarginMm:Float = 10.0;
  /** When true, panels with a declared grain direction cannot be rotated across the sheet grain. */
  public final grainLocked:Bool = false;

  /**
   * Standard European/Portuguese 2800 x 2070 mm sheet board configured for `mode`
   * (`CncRouter` = 8 mm bit kerf or `toolDiameterMm + 2 mm`; `PanelSaw` = 4 mm blade kerf).
   */
  public static function forMode(mode:SheetCuttingMode, thicknessMm:Float = 18.0,
      grainLocked:Bool = false, ?toolDiameterMm:Float):SheetBoardSpec {
    return switch mode {
      case CncRouter:
        final kerfMm = toolDiameterMm == null ? 8.0 : (toolDiameterMm + 2.0).roundTo(2);
        final trimMm = toolDiameterMm == null ? 10.0 : Math.max(10.0, toolDiameterMm * 0.5 + 2.0);
        SheetBoardSpec(2800.0, 2070.0, thicknessMm, kerfMm, trimMm, grainLocked);
      case PanelSaw:
        euroStandard(thicknessMm, grainLocked);
    };
  }

  /** Standard European/Portuguese melamine board for panel saw (2800 x 2070 mm, 4 mm saw kerf). */
  public static function euroStandard(thicknessMm:Float = 18.0, grainLocked:Bool = false):SheetBoardSpec
    return SheetBoardSpec(2800.0, 2070.0, thicknessMm, 4.0, 10.0, grainLocked);

  /** Standard European/Portuguese melamine board spaced for CNC router nesting (2800 x 2070 mm, 8 mm bit kerf). */
  public static function euroCnc(thicknessMm:Float = 18.0, kerfMm:Float = 8.0,
      grainLocked:Bool = false):SheetBoardSpec
    return SheetBoardSpec(2800.0, 2070.0, thicknessMm, kerfMm, 10.0, grainLocked);

  /** Standard 8x4 ft sheet board (2440 x 1220 mm). */
  public static function plywoodStandard(thicknessMm:Float = 18.0, grainLocked:Bool = false):SheetBoardSpec
    return SheetBoardSpec(2440.0, 1220.0, thicknessMm, 4.0, 10.0, grainLocked);
}

/** One panel placement on a nested CNC cutting sheet (coordinates in mm from sheet bottom-left). */
struct PlacedPanel {
  public final panelId:String;
  public final unitId:String;
  public final label:String;
  public final x:Float;
  public final y:Float;
  /** Placed extent along the sheet X axis (mm). */
  public final width:Float;
  /** Placed extent along the sheet Y axis (mm). */
  public final height:Float;
  /** True when the panel was rotated 90 degrees from its `(lengthMm, widthMm)` blank. */
  public final rotated:Bool;
  public final thicknessMm:Float;
  /**
   * Four-edge banding flags already transformed into placed-panel `(width, height)` coordinates:
   * `front` = bottom edge (`y = 0`), `back` = top edge (`y = height`), `bottom` = left edge (`x = 0`),
   * `top` = right edge (`x = width`). When `rotated == true`, blank edges are transposed via `(x, y) -> (y, x)`.
   */
  public final banding:EdgeBanding;
  /** Internal rectangular cutouts already transformed into placed-panel `(x, y, width, height)` coordinates (mm). */
  public final cutouts:ReadonlyArray<PanelCutout> = [];
  /** Vertical drills/bores already transformed into placed-panel `(x, y)` coordinates (mm). */
  public final drills:ReadonlyArray<PanelDrill> = [];
  /** Blind rectangular dados already transformed into placed-panel `(x, y, width, height)` coordinates (mm). */
  public final dados:ReadonlyArray<PanelDado> = [];

  public function areaM2():Float return width * height / 1e6;
}

/** One nested sheet stock board with all placed panel cuts and utilization metrics. */
struct NestedSheet {
  public final sheetIndex:Int;
  public final material:String;
  public final thicknessMm:Float;
  public final boardLengthMm:Float;
  public final boardWidthMm:Float;
  public final trimMarginMm:Float;
  public final kerfMm:Float;
  public final placements:Array<PlacedPanel>;
  public final usedAreaM2:Float;
  public final wasteAreaM2:Float;
  /** Fraction of gross sheet area occupied by cut panels, in `(0, 1]`. */
  public final utilization:Float;
  /** Percentage of gross sheet area occupied by cut panels (`0..100`). */
  public final utilizationPercent:Float;
}

/** Complete 2D panel nesting result across all material/thickness sheet groups. */
struct NestingResult {
  public final sheets:Array<NestedSheet>;
  public final sheetCount:Int;
  public final panelCount:Int;
  public final totalBoardAreaM2:Float;
  public final totalUsedAreaM2:Float;
  public final totalWasteAreaM2:Float;
  /** Overall utilization fraction across all sheets, in `[0, 1]`. */
  public final utilization:Float;
  /** Overall utilization percentage (`0..100`). */
  public final utilizationPercent:Float;
  public final edgeBandingByThickness:Array<EdgeBandingSummary>;
  public final totalEdgeBandingM:Float;
}

private struct FreeRect {
  public final x:Float;
  public final y:Float;
  public final w:Float;
  public final h:Float;
}

private typedef OpenSheet = {
  final material:String;
  final thicknessMm:Float;
  final placements:Array<PlacedPanel>;
  final freeRects:Array<FreeRect>;
}

private typedef PlacementFit = {
  final sheetIndex:Int;
  final rectIndex:Int;
  final w:Float;
  final h:Float;
  final rotated:Bool;
  final shortSideScore:Float;
  final areaScore:Float;
}

/** Deterministic 2D guillotine sheet-stock panel nesting with R12 DXF and SVG cutting-sheet output. */
class PanelNesting {
  static inline final EPS = 1e-6;

  /**
   * Nest panel blanks onto sheet boards grouped deterministically by `(material, thicknessMm)`.
   * Uses guillotine cuts with kerf and trim margins; rejects panels exceeding usable board dimensions.
   */
  public static function nest(panels:Array<PanelPiece>, board:SheetBoardSpec):Result<NestingResult, String> {
    if (!Math.isFinite(board.lengthMm) || !Math.isFinite(board.widthMm) || board.lengthMm <= 0.0
      || board.widthMm <= 0.0 || board.thicknessMm <= 0.0) {
      return Err("SheetBoardSpec requires positive finite length, width, and thickness");
    }
    if (board.kerfMm < 0.0 || board.trimMarginMm < 0.0) {
      return Err("SheetBoardSpec kerf and trim margin cannot be negative");
    }
    final usableL = board.lengthMm - 2.0 * board.trimMarginMm;
    final usableW = board.widthMm - 2.0 * board.trimMarginMm;
    if (usableL <= EPS || usableW <= EPS) {
      return Err("SheetBoardSpec trim margin leaves no usable cutting area");
    }

    final banding = CabinetHardware.summarizeEdgeBanding(panels);
    var totalBandingM = 0.0;
    for (entry in banding) totalBandingM += entry.lengthM;

    if (panels.length == 0) {
      return Ok(NestingResult([], 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, banding, CabinetModel.round3(totalBandingM)));
    }

    // Group panels deterministically by (material, thicknessMm).
    final groups:Array<{material:String, thicknessMm:Float, items:Array<PanelPiece>}> = [];
    for (panel in panels) {
      if (!Math.isFinite(panel.lengthMm) || !Math.isFinite(panel.widthMm) || panel.lengthMm <= 0.0
        || panel.widthMm <= 0.0 || panel.thicknessMm <= 0.0) {
        return Err('Panel "${panel.id}" has invalid dimensions');
      }
      if (!fitsUsableBoard(panel, usableL, usableW, board.grainLocked)) {
        return Err('Panel "${panel.id}" (${panel.lengthMm}x${panel.widthMm} mm) exceeds usable board area (${usableL}x${usableW} mm)');
      }
      final t = CabinetModel.round3(panel.thicknessMm);
      var matched = false;
      for (group in groups) {
        if (group.material == panel.material && Math.abs(group.thicknessMm - t) < EPS) {
          group.items.push(panel);
          matched = true;
          break;
        }
      }
      if (!matched) groups.push({material: panel.material, thicknessMm: t, items: [panel]});
    }

    groups.sort((a, b) -> {
      final matCmp = Comparison.compare(a.material, b.material);
      if (matCmp != 0) return matCmp;
      return Comparison.compare(a.thicknessMm, b.thicknessMm);
    });

    final resultSheets:Array<NestedSheet> = [];
    final sheetAreaM2 = board.lengthMm * board.widthMm / 1e6;
    var totalUsedM2 = 0.0;

    for (group in groups) {
      final sorted = group.items.copy();
      sorted.sort(comparePanelPriority);

      final openSheets:Array<OpenSheet> = [];
      for (panel in sorted) {
        final fit = findBestPlacement(openSheets, panel, board.grainLocked);
        if (fit != null) {
          applyPlacement(openSheets[fit.sheetIndex], fit, panel, board.kerfMm);
        } else {
          final fresh:OpenSheet = {
            material: group.material,
            thicknessMm: group.thicknessMm,
            placements: [],
            freeRects: [FreeRect(board.trimMarginMm, board.trimMarginMm, usableL, usableW)]
          };
          final freshFit = findBestPlacement([fresh], panel, board.grainLocked);
          if (freshFit == null) {
            return Err('Panel "${panel.id}" (${panel.lengthMm}x${panel.widthMm} mm) cannot be placed on board');
          }
          applyPlacement(fresh, freshFit, panel, board.kerfMm);
          openSheets.push(fresh);
        }
      }

      for (open in openSheets) {
        var usedM2 = 0.0;
        for (placed in open.placements) usedM2 += placed.areaM2();
        totalUsedM2 += usedM2;
        final wasteM2 = Math.max(0.0, sheetAreaM2 - usedM2);
        final util = sheetAreaM2 > 0.0 ? usedM2 / sheetAreaM2 : 0.0;
        resultSheets.push(NestedSheet(resultSheets.length + 1, open.material, open.thicknessMm, board.lengthMm,
          board.widthMm, board.trimMarginMm, board.kerfMm, open.placements, CabinetModel.round3(usedM2),
          CabinetModel.round3(wasteM2), util.roundTo(4), (util * 100.0).roundTo(2)));
      }
    }

    final totalBoardM2 = sheetAreaM2 * resultSheets.length;
    final totalWasteM2 = Math.max(0.0, totalBoardM2 - totalUsedM2);
    final overallUtil = totalBoardM2 > 0.0 ? totalUsedM2 / totalBoardM2 : 0.0;

    return Ok(NestingResult(resultSheets, resultSheets.length, panels.length, CabinetModel.round3(totalBoardM2),
      CabinetModel.round3(totalUsedM2), CabinetModel.round3(totalWasteM2), overallUtil.roundTo(4),
      (overallUtil * 100.0).roundTo(2), banding, CabinetModel.round3(totalBandingM)));
  }

  /**
   * Build a `Drawing2D` representation of one nested board (board outline on `REFERENCE`, cuts on `OUTLINE`,
   * dados on `DADO`, bores on `DRILL`, edge-banding callouts on `BANDING`, and labels on `TEXT`).
   */
  public static function toDrawing(sheet:NestedSheet):Drawing2D {
    final entities:Array<DrawingEntity> = [];
    final refLayer = DrawingLayer.Process("REFERENCE");

    // Outer raw sheet board boundary on REFERENCE layer.
    appendRect(entities, refLayer, 0.0, 0.0, sheet.boardLengthMm, sheet.boardWidthMm);

    // Usable trim margin boundary on ETCH layer when trimMarginMm > 0.
    if (sheet.trimMarginMm > EPS) {
      final innerW = sheet.boardLengthMm - 2.0 * sheet.trimMarginMm;
      final innerH = sheet.boardWidthMm - 2.0 * sheet.trimMarginMm;
      if (innerW > EPS && innerH > EPS) {
        appendRect(entities, DrawingLayer.Etch, sheet.trimMarginMm, sheet.trimMarginMm, innerW, innerH);
      }
    }

    // Sheet header annotation above the top edge on TEXT layer.
    final header = sanitizeAscii('SHEET ${sheet.sheetIndex} | ${sheet.material} ${formatDim(sheet.thicknessMm)}mm'
      + ' | ${formatDim(sheet.boardLengthMm)}x${formatDim(sheet.boardWidthMm)}mm'
      + ' | ${Numbers.fixed(sheet.utilizationPercent, 1)}%');
    entities.push(Label(DrawingLayer.Text, Vec2(sheet.trimMarginMm, sheet.boardWidthMm + 25.0), 30.0, header));

    // Cut rectangles on OUTLINE, dados on DADO, drills on DRILL, edge banding on BANDING, and part labels on TEXT.
    final dadoLayer = DrawingLayer.Process("DADO");
    final drillLayer = DrawingLayer.Process("DRILL");
    final bandingLayer = DrawingLayer.Process("BANDING");
    for (p in sheet.placements) {
      appendRect(entities, DrawingLayer.Outline, p.x, p.y, p.width, p.height);
      appendBandingCallouts(entities, bandingLayer, p);
      for (c in p.cutouts) {
        appendRect(entities, DrawingLayer.Outline, p.x + c.xMm, p.y + c.yMm, c.lengthMm, c.widthMm);
      }
      for (d in p.dados) {
        if (d.lengthMm > EPS && d.widthMm > EPS) {
          appendRect(entities, dadoLayer, p.x + d.xMm, p.y + d.yMm, d.lengthMm, d.widthMm);
        }
      }
      for (b in p.drills) {
        if (b.diameterMm > EPS) {
          entities.push(Curve(drillLayer, Segment.arc(Vec2(p.x + b.xMm, p.y + b.yMm), b.diameterMm * 0.5, 0.0,
            2.0 * Math.PI)));
        }
      }
      final rotTag = p.rotated ? " [R]" : "";
      final text = sanitizeAscii('${p.panelId} ${formatDim(p.width)}x${formatDim(p.height)}$rotTag');
      final textH = Math.max(8.0, Math.min(24.0, Math.min(p.height * 0.18, p.width * 0.06)));
      final insetX = Math.min(12.0, p.width * 0.08);
      final labelY = p.y + p.height * 0.5 - textH * 0.5;
      entities.push(Label(DrawingLayer.Text, Vec2(p.x + insetX, Math.max(p.y + 4.0, labelY)), textH, text));
    }

    return Drawing2D(entities);
  }

  /** Emit clean AutoCAD R12 ASCII DXF for one nested CNC cutting sheet. */
  public static function toDxf(sheet:NestedSheet):String return Dxf.write(toDrawing(sheet));

  /** Emit millimetre-scale SVG cutting diagram for one nested CNC cutting sheet. */
  public static function toSvg(sheet:NestedSheet):String return Svg.write(toDrawing(sheet));

  static function appendRect(entities:Array<DrawingEntity>, layer:DrawingLayer, x:Float, y:Float, w:Float,
      h:Float):Void {
    final p0 = Vec2(x, y);
    final p1 = Vec2(x + w, y);
    final p2 = Vec2(x + w, y + h);
    final p3 = Vec2(x, y + h);
    entities.push(Curve(layer, Segment.line(p0, p1)));
    entities.push(Curve(layer, Segment.line(p1, p2)));
    entities.push(Curve(layer, Segment.line(p2, p3)));
    entities.push(Curve(layer, Segment.line(p3, p0)));
  }

  /**
   * Draw inset edge-banding callout lines (`6 mm` inside each banded edge, `10 mm` from corners) on `layer`.
   * Placed-panel edge convention: `front` -> `y = p.y` (bottom), `back` -> `y = p.y + p.height` (top),
   * `bottom` -> `x = p.x` (left), `top` -> `x = p.x + p.width` (right).
   */
  static function appendBandingCallouts(entities:Array<DrawingEntity>, layer:DrawingLayer, p:PlacedPanel):Void {
    final eb = p.banding;
    if (!eb.front && !eb.back && !eb.top && !eb.bottom) return;
    final minDim = Math.min(p.width, p.height);
    final edgeOffset = Math.min(6.0, minDim * 0.25);
    final cornerInset = Math.min(10.0, minDim * 0.25);
    if (edgeOffset <= EPS) return;

    final hx0 = p.x + cornerInset;
    final hx1 = p.x + p.width - cornerInset;
    if (hx1 - hx0 > EPS && p.height > 2.0 * edgeOffset + EPS) {
      if (eb.front) {
        final y = p.y + edgeOffset;
        entities.push(Curve(layer, Segment.line(Vec2(hx0, y), Vec2(hx1, y))));
      }
      if (eb.back) {
        final y = p.y + p.height - edgeOffset;
        entities.push(Curve(layer, Segment.line(Vec2(hx0, y), Vec2(hx1, y))));
      }
    }

    final vy0 = p.y + cornerInset;
    final vy1 = p.y + p.height - cornerInset;
    if (vy1 - vy0 > EPS && p.width > 2.0 * edgeOffset + EPS) {
      if (eb.bottom) {
        final x = p.x + edgeOffset;
        entities.push(Curve(layer, Segment.line(Vec2(x, vy0), Vec2(x, vy1))));
      }
      if (eb.top) {
        final x = p.x + p.width - edgeOffset;
        entities.push(Curve(layer, Segment.line(Vec2(x, vy0), Vec2(x, vy1))));
      }
    }
  }

  /**
   * Transform `EdgeBanding` flags under the `(x, y) -> (y, x)` transpose used when `rotated == true`:
   * `front` (`y = 0`) <-> `bottom` (`x = 0`) and `back` (`y = width`) <-> `top` (`x = length`).
   */
  static function transposeBanding(eb:EdgeBanding):EdgeBanding
    return EdgeBanding(front: eb.bottom, back: eb.top, top: eb.back, bottom: eb.front,
      tapeThicknessMm: eb.tapeThicknessMm);

  static function allowedOrientations(panel:PanelPiece, grainLocked:Bool):Array<{w:Float, h:Float, rotated:Bool}> {
    if (!grainLocked) {
      if (Math.abs(panel.lengthMm - panel.widthMm) < EPS) {
        return [{w: panel.lengthMm, h: panel.widthMm, rotated: false}];
      }
      return [
        {w: panel.lengthMm, h: panel.widthMm, rotated: false},
        {w: panel.widthMm, h: panel.lengthMm, rotated: true}
      ];
    }
    return switch panel.grain {
      case AlongLength: [{w: panel.lengthMm, h: panel.widthMm, rotated: false}];
      case AlongWidth: [{w: panel.widthMm, h: panel.lengthMm, rotated: true}];
      case None:
        [
          {w: panel.lengthMm, h: panel.widthMm, rotated: false},
          {w: panel.widthMm, h: panel.lengthMm, rotated: true}
        ];
    };
  }

  static function fitsUsableBoard(panel:PanelPiece, usableL:Float, usableW:Float, grainLocked:Bool):Bool {
    for (o in allowedOrientations(panel, grainLocked)) {
      if (o.w <= usableL + EPS && o.h <= usableW + EPS) return true;
    }
    return false;
  }

  static function comparePanelPriority(a:PanelPiece, b:PanelPiece):Int {
    final maxA = Math.max(a.lengthMm, a.widthMm);
    final maxB = Math.max(b.lengthMm, b.widthMm);
    final maxCmp = Comparison.compare(maxB, maxA);
    if (maxCmp != 0) return maxCmp;
    final areaCmp = Comparison.compare(b.lengthMm * b.widthMm, a.lengthMm * a.widthMm);
    if (areaCmp != 0) return areaCmp;
    return Comparison.compare(a.id, b.id);
  }

  static function findBestPlacement(sheets:Array<OpenSheet>, panel:PanelPiece,
      grainLocked:Bool):Null<PlacementFit> {
    final orientations = allowedOrientations(panel, grainLocked);
    var best:Null<PlacementFit> = null;

    for (sIdx in 0...sheets.length) {
      final rects = sheets[sIdx].freeRects;
      for (rIdx in 0...rects.length) {
        final r = rects[rIdx];
        for (o in orientations) {
          if (o.w <= r.w + EPS && o.h <= r.h + EPS) {
            final remW = Math.max(0.0, r.w - o.w);
            final remH = Math.max(0.0, r.h - o.h);
            final shortSide = Math.min(remW, remH);
            final areaScore = r.w * r.h - o.w * o.h;
            final candidate:PlacementFit = {
              sheetIndex: sIdx,
              rectIndex: rIdx,
              w: o.w,
              h: o.h,
              rotated: o.rotated,
              shortSideScore: shortSide,
              areaScore: areaScore
            };
            if (best == null || isBetterFit(candidate, best)) {
              best = candidate;
            }
          }
        }
      }
    }
    return best;
  }

  static function isBetterFit(a:PlacementFit, b:PlacementFit):Bool {
    if (a.sheetIndex != b.sheetIndex) return a.sheetIndex < b.sheetIndex;
    if (Math.abs(a.shortSideScore - b.shortSideScore) > EPS) return a.shortSideScore < b.shortSideScore;
    if (Math.abs(a.areaScore - b.areaScore) > EPS) return a.areaScore < b.areaScore;
    return a.rectIndex < b.rectIndex;
  }

  static function applyPlacement(sheet:OpenSheet, fit:PlacementFit, panel:PanelPiece, kerfMm:Float):Void {
    final rect = sheet.freeRects[fit.rectIndex];
    sheet.freeRects.splice(fit.rectIndex, 1);

    final placedCutouts:Array<PanelCutout> = [for (c in panel.cutouts) if (fit.rotated) {
      PanelCutout(c.id, c.kind, CabinetModel.round3(c.yMm), CabinetModel.round3(c.xMm),
        CabinetModel.round3(c.widthMm), CabinetModel.round3(c.lengthMm));
    } else {
      PanelCutout(c.id, c.kind, CabinetModel.round3(c.xMm), CabinetModel.round3(c.yMm),
        CabinetModel.round3(c.lengthMm), CabinetModel.round3(c.widthMm));
    }];
    final placedDrills:Array<PanelDrill> = [for (b in panel.drills) if (fit.rotated) {
      PanelDrill(b.id, b.kind, CabinetModel.round3(b.yMm), CabinetModel.round3(b.xMm), b.diameterMm, b.depthMm);
    } else {
      PanelDrill(b.id, b.kind, CabinetModel.round3(b.xMm), CabinetModel.round3(b.yMm), b.diameterMm, b.depthMm);
    }];
    final placedDados:Array<PanelDado> = [for (d in panel.dados) if (fit.rotated) {
      PanelDado(d.id, d.kind, CabinetModel.round3(d.yMm), CabinetModel.round3(d.xMm),
        CabinetModel.round3(d.widthMm), CabinetModel.round3(d.lengthMm), d.depthMm);
    } else {
      PanelDado(d.id, d.kind, CabinetModel.round3(d.xMm), CabinetModel.round3(d.yMm),
        CabinetModel.round3(d.lengthMm), CabinetModel.round3(d.widthMm), d.depthMm);
    }];
    final placedBanding = fit.rotated ? transposeBanding(panel.banding) : panel.banding;
    sheet.placements.push(PlacedPanel(panel.id, panel.unitId, panel.label, CabinetModel.round3(rect.x),
      CabinetModel.round3(rect.y), CabinetModel.round3(fit.w), CabinetModel.round3(fit.h), fit.rotated,
      panel.thicknessMm, placedBanding, placedCutouts, placedDrills, placedDados));

    // Guillotine split with saw kerf guarantee: both child rectangles stay disjoint and kerf-separated.
    final remW = rect.w - fit.w - kerfMm;
    final remH = rect.h - fit.h - kerfMm;
    if (remW >= remH) {
      if (remW > EPS) {
        sheet.freeRects.push(FreeRect(rect.x + fit.w + kerfMm, rect.y, remW, rect.h));
      }
      if (remH > EPS) {
        sheet.freeRects.push(FreeRect(rect.x, rect.y + fit.h + kerfMm, fit.w, remH));
      }
    } else {
      if (remH > EPS) {
        sheet.freeRects.push(FreeRect(rect.x, rect.y + fit.h + kerfMm, rect.w, remH));
      }
      if (remW > EPS) {
        sheet.freeRects.push(FreeRect(rect.x + fit.w + kerfMm, rect.y, remW, fit.h));
      }
    }
  }

  static function formatDim(v:Float):String {
    final rounded = v.roundTo(1);
    if (Math.abs(rounded - Math.floor(rounded)) < 1e-6) {
      return Numbers.fixed(rounded, 0);
    }
    return Numbers.fixed(rounded, 1);
  }

  static function sanitizeAscii(text:String):String {
    final out = StringBuilder();
    for (cp in text.codePoints()) {
      if (cp >= 32 && cp <= 126) {
        out.appendChar(cp);
      } else {
        out.append("?");
      }
    }
    return out.toString();
  }
}
