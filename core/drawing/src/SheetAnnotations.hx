package materia.drawing;

import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.PaperContent;
import materia.drawing.Sheet.PaperPosition;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet.ViewportTransform;

/** Point-to-point linear dimension in sheet paper millimetres. */
struct LinearDimSpec {
  public final id:String;
  public final x1:Float;
  public final y1:Float;
  public final x2:Float;
  public final y2:Float;
  public final offsetMm:Float = 8.0;
  public final label:String = "";
}

/** Associative linear dimension anchored to model millimetres inside a named viewport. */
struct AssocDimSpec {
  public final id:String;
  public final viewId:String;
  public final x1Model:Float;
  public final y1Model:Float;
  public final x2Model:Float;
  public final y2Model:Float;
  public final offsetMm:Float = 8.0;
}

/** Associative diameter (`∅`) or radius (`R`) callout anchored to a circle in a named viewport. */
struct DiameterDimSpec {
  public final id:String;
  public final viewId:String;
  public final cxModel:Float;
  public final cyModel:Float;
  public final radiusModel:Float;
  public final isDiameter:Bool = true;
  public final leaderDx:Float = 12.0;
  public final leaderDy:Float = -10.0;
}

/** Circular BOM / part callout balloon in sheet paper millimetres. */
struct BalloonSpec {
  public final id:String;
  public final itemNumber:String;
  public final x:Float;
  public final y:Float;
  public final targetX:Float;
  public final targetY:Float;
}

/** ISO 1101 GD&T feature-control frame in sheet paper millimetres. */
struct GdtSpec {
  public final id:String;
  public final symbol:String;
  public final tolerance:String;
  public final datumA:String = "";
  public final datumB:String = "";
  public final x:Float;
  public final y:Float;
  public final targetX:Float;
  public final targetY:Float;
  public final datumC:String = "";
  public final modifier:String = "";
}

/** ISO 1302 surface finish / roughness callout symbol in sheet paper millimetres. */
struct SurfaceFinishSpec {
  public final id:String;
  public final ra:String;
  /** `"machined"` (closed triangle bar), `"cast"`/`"unmachined"` (circle in V), or `"any"` (plain checkmark). */
  public final process:String = "machined";
  public final x:Float;
  public final y:Float;
  public final targetX:Float;
  public final targetY:Float;
}

/** ISO 5459 datum feature triangle (`▼ [A]`) in sheet paper millimetres. */
struct DatumSpec {
  public final id:String;
  public final label:String;
  public final x:Float;
  public final y:Float;
  public final targetX:Float;
  public final targetY:Float;
}

/** One component target point in sheet paper millimetres for automatic perimeter BOM balloon layout. */
struct AutoBalloonAnchor {
  public final itemNumber:String;
  public final targetX:Float;
  public final targetY:Float;
}

/** Circular magnified detail view cropped from a parent viewport in model millimetres. */
struct DetailCalloutSpec {
  public final id:String;
  public final label:String;
  public final parentViewId:String;
  public final cxModel:Float;
  public final cyModel:Float;
  public final radiusModel:Float;
  public final magnification:Float = 2.5;
}

/** ISO 128-40 cutting-plane line (`A—A`) with viewing direction arrows in a parent viewport. */
struct SectionCutSpec {
  public final label:String;
  public final parentViewId:String;
  public final startModelX:Float;
  public final startModelY:Float;
  public final endModelX:Float;
  public final endModelY:Float;
  public final lookDirX:Float;
  public final lookDirY:Float;
}

/**
 * Pure 2D drafting annotation, section-cut, and detail-view emitters operating on `materia.drawing.Sheet`.
 * Works identically for architectural and mechanical sheets on both host and Wasm targets.
 */
class SheetAnnotations {
  /** Emit a linear dimension on `sheet` in paper mm (auto-formatting text via `scaleFactor` if `label == ""`). */
  public static function appendLinearDim(sheet:Sheet, dim:LinearDimSpec, ?scaleFactor:Float):Void {
    final dx = dim.x2 - dim.x1;
    final dy = dim.y2 - dim.y1;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4 || !Math.isFinite(len)) return;
    final ux = dx / len;
    final uy = dy / len;
    final nx = -uy;
    final ny = ux;
    final ax = dim.x1 + nx * dim.offsetMm;
    final ay = dim.y1 + ny * dim.offsetMm;
    final bx = dim.x2 + nx * dim.offsetMm;
    final by = dim.y2 + ny * dim.offsetMm;

    final dimStyle = MarkStyle(styleName: "dimension");
    final arrowStyle = MarkStyle(styleName: "dimension-arrow");
    final textStyle = MarkStyle(styleName: "dimension-text");

    sheet.addMark(Line(dim.x1, dim.y1, ax, ay, Sheet.accent, 0.16), dimStyle);
    sheet.addMark(Line(dim.x2, dim.y2, bx, by, Sheet.accent, 0.16), dimStyle);
    sheet.addMark(Line(ax, ay, bx, by, Sheet.accent, 0.22), dimStyle);

    // Arrowheads at both ends of the dimension line.
    final arrowLen = Math.min(2.0, len * 0.25);
    final arrowHalfW = arrowLen * 0.35;
    sheet.addMark(Line(ax, ay, ax + ux * arrowLen + nx * arrowHalfW, ay + uy * arrowLen + ny * arrowHalfW,
      Sheet.accent, 0.2), arrowStyle);
    sheet.addMark(Line(ax, ay, ax + ux * arrowLen - nx * arrowHalfW, ay + uy * arrowLen - ny * arrowHalfW,
      Sheet.accent, 0.2), arrowStyle);
    sheet.addMark(Line(bx, by, bx - ux * arrowLen + nx * arrowHalfW, by - uy * arrowLen + ny * arrowHalfW,
      Sheet.accent, 0.2), arrowStyle);
    sheet.addMark(Line(bx, by, bx - ux * arrowLen - nx * arrowHalfW, by - uy * arrowLen - ny * arrowHalfW,
      Sheet.accent, 0.2), arrowStyle);

    final text = if (dim.label != "") {
      dim.label;
    } else if (scaleFactor != null && scaleFactor > 1e-9) {
      formatNum(len / scaleFactor) + " mm";
    } else {
      formatNum(len) + " mm";
    };
    final mx = (ax + bx) * 0.5;
    final my = (ay + by) * 0.5 - 2.2;
    sheet.addMark(Label(mx, my, text, 2.5, Sheet.accent), textStyle);
  }

  /** Resolve `dim` through its viewport's `ViewportTransform` and emit a model-accurate linear dimension. */
  public static function appendAssocDim(sheet:Sheet, dim:AssocDimSpec):Bool {
    final vp = sheet.viewportById(dim.viewId);
    if (vp == null) return false;
    final p1 = vp.modelToPaper(dim.x1Model, dim.y1Model);
    final p2 = vp.modelToPaper(dim.x2Model, dim.y2Model);
    if (p1 == null || p2 == null) return false;
    final mdx = dim.x2Model - dim.x1Model;
    final mdy = dim.y2Model - dim.y1Model;
    final distMm = Math.sqrt(mdx * mdx + mdy * mdy);
    appendLinearDim(sheet, LinearDimSpec(dim.id, p1.x, p1.y, p2.x, p2.y, dim.offsetMm, formatNum(distMm) + " mm"));
    return true;
  }

  /** Resolve `dim` through its viewport's `ViewportTransform` and emit an associative `∅` or `R` callout. */
  public static function appendDiameterDim(sheet:Sheet, dim:DiameterDimSpec):Bool {
    final vp = sheet.viewportById(dim.viewId);
    if (vp == null) return false;
    final tr = vp.transform;
    if (tr == null || !Math.isFinite(dim.radiusModel) || dim.radiusModel <= 0.0) return false;
    final center = vp.modelToPaper(dim.cxModel, dim.cyModel);
    if (center == null) return false;

    final paperR = dim.radiusModel * tr.scaleFactor;
    final ang = Math.atan2(dim.leaderDy, dim.leaderDx);
    final cosA = Math.cos(ang);
    final sinA = Math.sin(ang);
    final rimX = center.x + cosA * paperR;
    final rimY = center.y + sinA * paperR;
    final endX = rimX + dim.leaderDx;
    final endY = rimY + dim.leaderDy;

    final centerStyle = MarkStyle(styleName: "center");
    final dimStyle = MarkStyle(styleName: "dimension");
    final arrowStyle = MarkStyle(styleName: "dimension-arrow");
    final textStyle = MarkStyle(styleName: "dimension-text");

    sheet.addMark(Line(center.x - 2.0, center.y, center.x + 2.0, center.y, Sheet.accent, 0.16), centerStyle);
    sheet.addMark(Line(center.x, center.y - 2.0, center.x, center.y + 2.0, Sheet.accent, 0.16), centerStyle);
    sheet.addMark(Line(rimX, rimY, endX, endY, Sheet.accent, 0.2), dimStyle);

    // Arrowhead at circle rim pointing inward along leader.
    final ax = cosA * 1.8;
    final ay = sinA * 1.8;
    final px = -sinA * 0.65;
    final py = cosA * 0.65;
    sheet.addMark(Line(rimX, rimY, rimX + ax + px, rimY + ay + py, Sheet.accent, 0.2), arrowStyle);
    sheet.addMark(Line(rimX, rimY, rimX + ax - px, rimY + ay - py, Sheet.accent, 0.2), arrowStyle);

    final landingDir = dim.leaderDx >= 0.0 ? 1.0 : -1.0;
    sheet.addMark(Line(endX, endY, endX + landingDir * 12.0, endY, Sheet.accent, 0.2), dimStyle);
    final label = dim.isDiameter
      ? '∅${formatNum(dim.radiusModel * 2.0)} mm'
      : 'R${formatNum(dim.radiusModel)} mm';
    sheet.addMark(Label(endX + landingDir * 6.0, endY - 2.0, label, 2.5, Sheet.accent), textStyle);
    return true;
  }

  /** Emit a circular numbered callout balloon using native `Mark.Circle` plus leader line and label. */
  public static function appendBalloon(sheet:Sheet, b:BalloonSpec):Void {
    final r = 3.6;
    final dx = b.targetX - b.x;
    final dy = b.targetY - b.y;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len > r + 0.5) {
      final sx = b.x + (dx / len) * r;
      final sy = b.y + (dy / len) * r;
      sheet.addMark(Line(sx, sy, b.targetX, b.targetY, "#334155", 0.2), MarkStyle(styleName: "callout-leader"));
    }
    final balloonStyle = MarkStyle(styleName: "balloon");
    sheet.addMark(Circle(b.x, b.y, r, Sheet.dark, 0.25), balloonStyle);
    sheet.addMark(Label(b.x, b.y, b.itemNumber, 2.5, Sheet.dark), balloonStyle);
  }

  /** Emit an ISO 1101 GD&T feature-control frame with leader arrowhead and up to 3 datums on `sheet`. */
  public static function appendGdtFrame(sheet:Sheet, g:GdtSpec):Void {
    final mod = g.modifier.trim();
    final tolText = mod == "" ? g.tolerance : '${g.tolerance} $mod';
    final cells = [g.symbol, tolText];
    if (g.datumA.trim() != "") cells.push(g.datumA.trim());
    if (g.datumB.trim() != "") cells.push(g.datumB.trim());
    if (g.datumC.trim() != "") cells.push(g.datumC.trim());
    final h = 6.0;
    final widths = [for (c in cells) Math.max(6.0, c.codePointCount() * 2.1 + 3.0)];
    final lx = g.x;
    final ly = g.y + h * 0.5;
    sheet.addMark(Line(lx, ly, g.targetX, g.targetY, "#334155", 0.2),
      MarkStyle(styleName: "callout-leader"));
    appendLeaderArrowhead(sheet, g.targetX, g.targetY, lx, ly, "#334155");
    final gdtStyle = MarkStyle(styleName: "gdt");
    var cursor = g.x;
    for (i in 0...cells.length) {
      final cw = widths[i];
      sheet.addMark(Box(cursor, g.y, cw, h, "#ffffff", 0.25), gdtStyle);
      sheet.addMark(Label(cursor + cw * 0.5, g.y + h * 0.5, cells[i], 2.4, Sheet.dark), gdtStyle);
      cursor += cw;
    }
  }

  /** Emit an ISO 1302 surface finish checkmark symbol with optional bar (machined) or circle (cast). */
  public static function appendSurfaceFinish(sheet:Sheet, sf:SurfaceFinishSpec):Void {
    final style = MarkStyle(styleName: "surface-finish");
    final leaderStyle = MarkStyle(styleName: "callout-leader");
    final dx = sf.targetX - sf.x;
    final dy = sf.targetY - sf.y;
    if (dx * dx + dy * dy > 1.0) {
      sheet.addMark(Line(sf.x, sf.y, sf.targetX, sf.targetY, "#334155", 0.18), leaderStyle);
      appendLeaderArrowhead(sheet, sf.targetX, sf.targetY, sf.x, sf.y, "#334155");
    }

    // Standard 60° ISO 1302 checkmark: apex at (sf.x, sf.y), left short leg 3.2 mm, right long leg 6.4 mm.
    final cos60 = 0.5;
    final sin60 = 0.8660254;
    final shortLen = 3.4;
    final longLen = 6.8;
    final lx = sf.x - shortLen * cos60;
    final ly = sf.y - shortLen * sin60;
    final rx = sf.x + longLen * cos60;
    final ry = sf.y - longLen * sin60;

    sheet.addMark(Line(sf.x, sf.y, lx, ly, Sheet.dark, 0.24), style);
    sheet.addMark(Line(sf.x, sf.y, rx, ry, Sheet.dark, 0.24), style);

    final proc = sf.process.trim().toLowerCase();
    if (proc == "machined" || proc == "removal" || proc == "") {
      // Closed triangle bar connecting top of short leg to mid-point of long leg.
      final midX = sf.x + shortLen * cos60;
      final midY = sf.y - shortLen * sin60;
      sheet.addMark(Line(lx, ly, midX, midY, Sheet.dark, 0.22), style);
    } else if (proc == "cast" || proc == "unmachined" || proc == "prohibited") {
      // Inscribed open circle indicating material removal prohibited.
      sheet.addMark(Circle(sf.x, sf.y - 1.9, 1.05, Sheet.dark, 0.2), style);
    }

    // Horizontal shelf extension for roughness value (e.g. Ra 1.6).
    final raText = sf.ra.trim();
    final shelfLen = Math.max(7.5, raText.codePointCount() * 1.95 + 2.0);
    sheet.addMark(Line(rx, ry, rx + shelfLen, ry, Sheet.dark, 0.22), style);
    if (raText != "") {
      sheet.addMark(Label(rx + shelfLen * 0.5, ry - 1.7, raText, 2.2, Sheet.dark), style);
    }
  }

  /** Emit an ISO 5459 datum feature symbol (filled triangle on target surface + stem + `[A]` box). */
  public static function appendDatum(sheet:Sheet, d:DatumSpec):Void {
    final datumStyle = MarkStyle(styleName: "datum");
    final leaderStyle = MarkStyle(styleName: "callout-leader");
    final boxSize = 5.6;
    final cx = d.x;
    final cy = d.y;
    final dx = d.targetX - cx;
    final dy = d.targetY - cy;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len > 1.0) {
      final ux = dx / len;
      final uy = dy / len;
      final nx = -uy;
      final ny = ux;
      // Stem stops at box boundary edge.
      final stemStartX = cx + ux * (boxSize * 0.5);
      final stemStartY = cy + uy * (boxSize * 0.5);
      final triHeight = Math.min(2.6, len * 0.45);
      final triBaseX = d.targetX - ux * triHeight;
      final triBaseY = d.targetY - uy * triHeight;
      final halfBase = triHeight * 0.65;
      sheet.addMark(Line(stemStartX, stemStartY, triBaseX, triBaseY, Sheet.dark, 0.22), leaderStyle);
      // Filled triangle touching target surface edge (tip at d.targetX, d.targetY).
      sheet.addMark(Polygon([
        {x: d.targetX, y: d.targetY},
        {x: triBaseX + nx * halfBase, y: triBaseY + ny * halfBase},
        {x: triBaseX - nx * halfBase, y: triBaseY - ny * halfBase}
      ], Sheet.dark, 0.2), datumStyle);
    }
    final lbl = d.label.trim() == "" ? "A" : d.label.trim().toUpperCase();
    sheet.addMark(Box(cx - boxSize * 0.5, cy - boxSize * 0.5, boxSize, boxSize, "#ffffff", 0.26), datumStyle);
    sheet.addMark(Label(cx, cy, lbl, 2.7, Sheet.dark), datumStyle);
  }

  /**
   * Compute collision-free, non-crossing perimeter positions for all assembly BOM balloons
   * around `vp`, keeping clear of sheet margins, other viewports, and adjacent balloons.
   */
  public static function layoutAutoBalloons(sheet:Sheet, vp:Viewport, anchors:Array<AutoBalloonAnchor>,
      idPrefix:String = "auto_balloon"):Array<BalloonSpec> {
    if (anchors.length == 0) return [];
    final r = 3.6;
    final minSpacing = 8.6;
    final margin = 10.5;
    final bottomLimit = sheet.height - 32.0 - r;
    final topLimit = margin + r;
    final leftLimit = margin + r;
    final rightLimit = sheet.width - margin - r;
    final offset = 7.5;

    final cx = vp.x + vp.width * 0.5;
    final cy = vp.y + vp.height * 0.5;
    final halfW = Math.max(1.0, vp.width * 0.5);
    final halfH = Math.max(1.0, vp.height * 0.5);

    // Partition anchors onto the nearest perimeter side: 0=right, 1=left, 2=top, 3=bottom.
    final sides:Array<Array<AutoBalloonAnchor>> = [[], [], [], []];
    for (a in anchors) {
      final nx = (a.targetX - cx) / halfW;
      final ny = (a.targetY - cy) / halfH;
      final sideIdx = if (Math.abs(nx) >= Math.abs(ny)) {
        nx >= 0.0 ? 0 : 1;
      } else {
        ny < 0.0 ? 2 : 3;
      };
      sides[sideIdx].push(a);
    }

    // Sort along each side so leader lines stay parallel and never cross.
    sides[0].sort((a, b) -> std.Comparison.compare(a.targetY, b.targetY));
    sides[1].sort((a, b) -> std.Comparison.compare(a.targetY, b.targetY));
    sides[2].sort((a, b) -> std.Comparison.compare(a.targetX, b.targetX));
    sides[3].sort((a, b) -> std.Comparison.compare(a.targetX, b.targetX));

    final placed:Array<{x:Float, y:Float}> = [];
    final out:Array<BalloonSpec> = [];

    function isClear(bx:Float, by:Float):Bool {
      if (bx < leftLimit || bx > rightLimit || by < topLimit || by > bottomLimit) return false;
      for (p in placed) {
        final dx = bx - p.x;
        final dy = by - p.y;
        if (dx * dx + dy * dy < minSpacing * minSpacing) return false;
      }
      for (other in sheet.views) {
        if (other == vp) continue;
        if (bx + r + 0.8 > other.x && bx - r - 0.8 < other.x + other.width
          && by + r + 0.8 > other.y && by - r - 0.8 < other.y + other.height) {
          return false;
        }
      }
      return true;
    }

    function relaxAxis(positions:Array<Float>, lo:Float, hi:Float):Void {
      if (positions.length <= 1) return;
      for (_ in 0...10) {
        var moved = false;
        for (i in 1...positions.length) {
          final needed = positions[i - 1] + minSpacing;
          if (positions[i] < needed) {
            final shift = (needed - positions[i]) * 0.5;
            positions[i - 1] -= shift;
            positions[i] += shift;
            moved = true;
          }
        }
        if (positions[0] < lo) {
          final delta = lo - positions[0];
          for (i in 0...positions.length) positions[i] += delta;
        }
        final last = positions.length - 1;
        if (positions[last] > hi) {
          final delta = positions[last] - hi;
          for (i in 0...positions.length) positions[i] -= delta;
        }
        if (!moved) break;
      }
      for (i in 0...positions.length) {
        positions[i] = Math.max(lo, Math.min(hi, positions[i]));
      }
    }

    function fallbackPosition(idealX:Float, idealY:Float):{x:Float, y:Float} {
      // Spiral outward around the viewport perimeter until finding a clear slot.
      for (ring in 0...4) {
        final ringOff = offset + ring * minSpacing;
        final candXs = [
          Math.min(rightLimit, vp.x + vp.width + ringOff),
          Math.max(leftLimit, vp.x - ringOff)
        ];
        final candYs = [
          Math.max(topLimit, vp.y - ringOff),
          Math.min(bottomLimit, vp.y + vp.height + ringOff)
        ];
        var bestX = Math.max(leftLimit, Math.min(rightLimit, idealX));
        var bestY = Math.max(topLimit, Math.min(bottomLimit, idealY));
        var bestD = Math.POSITIVE_INFINITY;
        // Scan vertical right/left strips
        for (cxStrip in candXs) {
          var py = topLimit;
          while (py <= bottomLimit) {
            if (isClear(cxStrip, py)) {
              final d = (cxStrip - idealX) * (cxStrip - idealX) + (py - idealY) * (py - idealY);
              if (d < bestD) {
                bestD = d;
                bestX = cxStrip;
                bestY = py;
              }
            }
            py += minSpacing;
          }
        }
        // Scan horizontal top/bottom strips
        for (cyStrip in candYs) {
          var px = leftLimit;
          while (px <= rightLimit) {
            if (isClear(px, cyStrip)) {
              final d = (px - idealX) * (px - idealX) + (cyStrip - idealY) * (cyStrip - idealY);
              if (d < bestD) {
                bestD = d;
                bestX = px;
                bestY = cyStrip;
              }
            }
            px += minSpacing;
          }
        }
        if (Math.isFinite(bestD)) return {x: bestX, y: bestY};
      }
      return {
        x: Math.max(leftLimit, Math.min(rightLimit, idealX)),
        y: Math.max(topLimit, Math.min(bottomLimit, idealY))
      };
    }

    var seq = 0;
    for (sideIdx in 0...4) {
      final list = sides[sideIdx];
      if (list.length == 0) continue;
      final isVert = sideIdx == 0 || sideIdx == 1;
      final lo = isVert ? topLimit : leftLimit;
      final hi = isVert ? bottomLimit : rightLimit;
      final coords = [for (a in list) Math.max(lo, Math.min(hi, isVert ? a.targetY : a.targetX))];
      relaxAxis(coords, lo, hi);

      final fixed = switch sideIdx {
        case 0: Math.min(rightLimit, vp.x + vp.width + offset);
        case 1: Math.max(leftLimit, vp.x - offset);
        case 2: Math.max(topLimit, vp.y - offset);
        default: Math.min(bottomLimit, vp.y + vp.height + offset);
      };

      for (i in 0...list.length) {
        final anchor = list[i];
        final idealX = isVert ? fixed : coords[i];
        final idealY = isVert ? coords[i] : fixed;
        final pos = isClear(idealX, idealY) ? {x: idealX, y: idealY} : fallbackPosition(idealX, idealY);
        placed.push(pos);
        out.push(BalloonSpec('${idPrefix}_${seq++}', anchor.itemNumber, pos.x, pos.y, anchor.targetX, anchor.targetY));
      }
    }
    return out;
  }

  static function appendLeaderArrowhead(sheet:Sheet, tipX:Float, tipY:Float, fromX:Float, fromY:Float,
      ink:String):Void {
    final dx = fromX - tipX;
    final dy = fromY - tipY;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1.2) return;
    final ux = dx / len;
    final uy = dy / len;
    final nx = -uy;
    final ny = ux;
    final arrowLen = Math.min(1.8, len * 0.28);
    final arrowHalfW = arrowLen * 0.35;
    final style = MarkStyle(styleName: "callout-arrow");
    sheet.addMark(Line(tipX, tipY, tipX + ux * arrowLen + nx * arrowHalfW, tipY + uy * arrowLen + ny * arrowHalfW,
      ink, 0.2), style);
    sheet.addMark(Line(tipX, tipY, tipX + ux * arrowLen - nx * arrowHalfW, tipY + uy * arrowLen - ny * arrowHalfW,
      ink, 0.2), style);
  }

  /**
   * Emit an ISO 128-40 cutting-plane line (`A—A`) with thick end segments, viewing-direction arrows,
   * and labels on `cut.parentViewId`. Supports horizontal, vertical, and arbitrarily angled cuts.
   */
  public static function appendSectionCut(sheet:Sheet, cut:SectionCutSpec):Bool {
    final vp = sheet.viewportById(cut.parentViewId);
    if (vp == null) return false;
    final tr = vp.transform;
    if (tr == null) return false;

    final x0 = tr.localX(cut.startModelX);
    final y0 = tr.localY(cut.startModelY);
    final x1 = tr.localX(cut.endModelX);
    final y1 = tr.localY(cut.endModelY);
    final dx = x1 - x0;
    final dy = y1 - y0;
    final len = Math.sqrt(dx * dx + dy * dy);
    if (len < 1e-4 || !Math.isFinite(len)) return false;

    final tx = dx / len;
    final ty = dy / len;
    // Map model-space look direction (Y up) into viewport-local paper direction (Y down) and orthogonalize.
    var px = cut.lookDirX;
    var py = -cut.lookDirY;
    final dotT = px * tx + py * ty;
    px -= dotT * tx;
    py -= dotT * ty;
    final pLen = Math.sqrt(px * px + py * py);
    if (pLen < 1e-6) {
      px = -ty;
      py = tx;
    } else {
      px /= pLen;
      py /= pLen;
    }

    final ext = 3.0;
    final sx = x0 - tx * ext;
    final sy = y0 - ty * ext;
    final ex = x1 + tx * ext;
    final ey = y1 + ty * ext;
    final thickLen = Math.min(4.5, (len + ext * 2.0) * 0.25);

    final cutLineStyle = MarkStyle(dashArray: "6.0 1.5 1.2 1.5", styleName: "section-cut");
    final cutSolidStyle = MarkStyle(styleName: "section-cut");
    final labelStyle = MarkStyle(styleName: "callout-label");

    // Long-dash-dot cutting plane line and thick ISO 128-40 end segments.
    vp.addMark(Line(sx, sy, ex, ey, Sheet.accent, 0.32), cutLineStyle);
    vp.addMark(Line(sx, sy, sx + tx * thickLen, sy + ty * thickLen, Sheet.dark, 0.65), cutSolidStyle);
    vp.addMark(Line(ex, ey, ex - tx * thickLen, ey - ty * thickLen, Sheet.dark, 0.65), cutSolidStyle);

    // Viewing-direction arrows and labels at both ends.
    final arrowOrigins = [
      {x: sx + tx * 1.5, y: sy + ty * 1.5},
      {x: ex - tx * 1.5, y: ey - ty * 1.5}
    ];
    for (o in arrowOrigins) {
      final tipX = o.x + px * 5.5;
      final tipY = o.y + py * 5.5;
      final backX = tipX - px * 2.0;
      final backY = tipY - py * 2.0;
      vp.addMark(Line(o.x, o.y, tipX, tipY, Sheet.dark, 0.32), cutSolidStyle);
      vp.addMark(Line(tipX, tipY, backX + tx * 1.2, backY + ty * 1.2, Sheet.dark, 0.3), cutSolidStyle);
      vp.addMark(Line(tipX, tipY, backX - tx * 1.2, backY - ty * 1.2, Sheet.dark, 0.3), cutSolidStyle);
      vp.addMark(Label(o.x + px * 8.0, o.y + py * 8.0, cut.label, 3.0, Sheet.dark), labelStyle);
    }
    return true;
  }

  /**
   * Build a magnified circular Detail `Viewport` clipped from `spec.parentViewId`, attach its own
   * `ViewportTransform` and native `Mark.Circle` border, and draw the dashed callout ring + leader
   * on the parent viewport. Caller pushes the returned viewport onto `sheet.views`.
   */
  public static function buildDetailViewport(sheet:Sheet, spec:DetailCalloutSpec, ?dx:Float,
      ?dy:Float):Null<Viewport> {
    if (!Math.isFinite(spec.radiusModel) || spec.radiusModel <= 0.1
      || !Math.isFinite(spec.magnification) || spec.magnification <= 1.0) {
      return null;
    }
    final parentVp = sheet.viewportById(spec.parentViewId);
    if (parentVp == null) return null;
    final parentTrMaybe = parentVp.transform;
    if (parentTrMaybe == null) return null;
    final parentTr:ViewportTransform = parentTrMaybe;

    final parentMarkCount = parentVp.marks.length;
    final detailScale = parentTr.scaleFactor * spec.magnification;
    final idealPaperR = Math.max(14.0, Math.min(34.0, spec.radiusModel * detailScale));
    final pad = 5.0;
    final captionH = 10.0;
    var detailPaperR = idealPaperR;
    var vpW = 0.0;
    var vpH = 0.0;
    var pos:Null<PaperPosition> = null;
    for (candidateR in [idealPaperR, idealPaperR * 0.8, idealPaperR * 0.65, 15.0, 12.0, 9.0, 8.0]) {
      final r = Math.min(idealPaperR, candidateR);
      final w = Math.max(42.0, r * 2.0 + pad * 2.0);
      final h = r * 2.0 + pad * 2.0 + captionH;
      final slot = sheet.available(w, h);
      if (slot != null) {
        detailPaperR = r;
        vpW = w;
        vpH = h;
        pos = slot;
        break;
      }
    }
    if (pos == null) return null;

    var vpX:Float = pos.x;
    var vpY:Float = pos.y;
    if (dx != null && Math.isFinite(dx)) vpX = Math.max(10.0, Math.min(sheet.width - 10.0 - vpW, vpX + dx));
    if (dy != null && Math.isFinite(dy)) vpY = Math.max(10.0, Math.min(sheet.height - 32.0 - vpH, vpY + dy));

    final effScale = detailPaperR / spec.radiusModel;
    final centerPx = vpW * 0.5;
    final centerPy = pad + detailPaperR;
    final detailTr = ViewportTransform(effScale,
      spec.cxModel - spec.radiusModel,
      spec.cyModel + spec.radiusModel,
      centerPx - detailPaperR,
      centerPy - detailPaperR);

    final marks:Array<Mark> = [];
    final styles = Map<Int, MarkStyle>();
    function push(mark:Mark, ?style:MarkStyle):Void {
      final idx = marks.length;
      marks.push(mark);
      if (style != null) styles.set(idx, style);
    }

    function emitClippedSeg(lx1:Float, ly1:Float, lx2:Float, ly2:Float, ink:String, stroke:Float,
        style:Null<MarkStyle>):Void {
      final clipped = clipSegmentToCircle(parentTr.modelX(lx1), parentTr.modelY(ly1),
        parentTr.modelX(lx2), parentTr.modelY(ly2),
        spec.cxModel, spec.cyModel, spec.radiusModel);
      if (clipped == null) return;
      push(Line(detailTr.localX(clipped.x1), detailTr.localY(clipped.y1),
        detailTr.localX(clipped.x2), detailTr.localY(clipped.y2),
        ink, stroke), style);
    }

    final parentScale = parentTr.scaleFactor > 1e-9 ? parentTr.scaleFactor : 1.0;

    for (index in 0...parentMarkCount) {
      final style = parentVp.markStyles.get(index);
      if (shouldSkipDetailSourceStyle(style)) continue;
      switch parentVp.marks[index] {
        case Line(x1, y1, x2, y2, ink, stroke):
          if (isCaptionRule(parentVp, x1, y1, x2, y2)) continue;
          emitClippedSeg(x1, y1, x2, y2, ink, stroke, style);
        case Box(bx, by, bw, bh, ink, stroke):
          if ((stroke <= 0 && ink != Sheet.dark) || bw <= 1e-5 || bh <= 1e-5) continue;
          final edgeStroke = stroke > 0 ? stroke : 0.22;
          emitClippedSeg(bx, by, bx + bw, by, Sheet.dark, edgeStroke, style);
          emitClippedSeg(bx + bw, by, bx + bw, by + bh, Sheet.dark, edgeStroke, style);
          emitClippedSeg(bx + bw, by + bh, bx, by + bh, Sheet.dark, edgeStroke, style);
          emitClippedSeg(bx, by + bh, bx, by, Sheet.dark, edgeStroke, style);
        case Polygon(points, _, stroke):
          if (points.length < 2) continue;
          final edgeStroke = stroke > 0 ? stroke : 0.2;
          final edgeCount = points.length >= 3 ? points.length : 1;
          for (i in 0...edgeCount) {
            final a = points[i];
            final b = points[(i + 1) % points.length];
            emitClippedSeg(a.x, a.y, b.x, b.y, Sheet.dark, edgeStroke, style);
          }
        case Circle(cx, cy, r, ink, stroke):
          final fillColor = style?.fill;
          final hasFill = fillColor != null && fillColor != "";
          if (!Math.isFinite(r) || r <= 1e-5 || (stroke <= 0 && !hasFill)) continue;
          final mcx = parentTr.modelX(cx);
          final mcy = parentTr.modelY(cy);
          final mr = r / parentScale;
          emitClippedCircleOrArc(push, {
            detailTr: detailTr,
            cropCx: spec.cxModel,
            cropCy: spec.cyModel,
            cropR: spec.radiusModel,
            effScale: effScale
          }, {
            mcx: mcx,
            mcy: mcy,
            mr: mr,
            startDeg: 0.0,
            sweepDeg: 360.0,
            isFullCircle: true,
            ink: ink,
            stroke: stroke,
            style: style
          });
        case Arc(cx, cy, r, startDeg, sweepDeg, ink, stroke):
          if (!Math.isFinite(r) || r <= 1e-5 || !Math.isFinite(startDeg) || !Math.isFinite(sweepDeg)
            || stroke <= 0) {
            continue;
          }
          final mcx = parentTr.modelX(cx);
          final mcy = parentTr.modelY(cy);
          final mr = r / parentScale;
          final isFull = Math.abs(sweepDeg) >= 359.999;
          emitClippedCircleOrArc(push, {
            detailTr: detailTr,
            cropCx: spec.cxModel,
            cropCy: spec.cyModel,
            cropR: spec.radiusModel,
            effScale: effScale
          }, {
            mcx: mcx,
            mcy: mcy,
            mr: mr,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            isFullCircle: isFull,
            ink: ink,
            stroke: stroke,
            style: style
          });
        case Label(_, _, _, _, _) | VerticalLabel(_, _, _, _, _):
      }
    }

    // Native circular detail border + caption bar with exact achieved magnification ratio.
    final actualMag = parentTr.scaleFactor > 1e-9 ? effScale / parentTr.scaleFactor : spec.magnification;
    final scaleCaption = formatDetailScale(actualMag);
    push(Circle(centerPx, centerPy, detailPaperR, Sheet.accent, 0.28),
      MarkStyle(dashArray: "3.0 1.5", styleName: "detail-ring"));
    final captionTop = vpH - captionH;
    push(Line(0.0, captionTop, vpW, captionTop, Sheet.accent, 0.35), MarkStyle(styleName: "caption-rule"));
    push(Label(vpW * 0.34, vpH - 5.0, 'Detail ${spec.label}', 3.0, Sheet.dark),
      MarkStyle(styleName: "view-title"));
    push(Label(vpW * 0.78, vpH - 5.0, scaleCaption, 2.5, Sheet.accent),
      MarkStyle(styleName: "view-scale"));

    // Draw dashed native Circle callout ring + leader + label on parent viewport.
    final calloutLocalX = parentTr.localX(spec.cxModel);
    final calloutLocalY = parentTr.localY(spec.cyModel);
    final calloutLocalR = Math.max(3.0, spec.radiusModel * parentTr.scaleFactor);
    parentVp.addMark(Circle(calloutLocalX, calloutLocalY, calloutLocalR, Sheet.accent, 0.25),
      MarkStyle(dashArray: "2.0 1.2", styleName: "detail-ring"));
    final lx0 = calloutLocalX + calloutLocalR * 0.819;
    final ly0 = calloutLocalY - calloutLocalR * 0.574;
    final lx1 = calloutLocalX + (calloutLocalR + 3.5) * 0.819;
    final ly1 = calloutLocalY - (calloutLocalR + 3.5) * 0.574;
    parentVp.addMark(Line(lx0, ly0, lx1, ly1, Sheet.accent, 0.2), MarkStyle(styleName: "detail-leader"));
    parentVp.addMark(Label(lx1 + 2.2, ly1, spec.label, 3.0, Sheet.accent), MarkStyle(styleName: "callout-label"));

    return Viewport.paper(spec.id, vpX, vpY, PaperContent(vpW, vpH, marks, styles), detailTr);
  }

  /** Exact line-segment to circle `(cx, cy, r)` clip returning the inside portion, or null if disjoint. */
  public static function clipSegmentToCircle(x1:Float, y1:Float, x2:Float, y2:Float, cx:Float, cy:Float,
      r:Float):Null<{
        x1:Float,
        y1:Float,
        x2:Float,
        y2:Float
      }> {
    final dx = x2 - x1, dy = y2 - y1;
    final fx = x1 - cx, fy = y1 - cy;
    final a = dx * dx + dy * dy;
    if (a < 1e-12) return null;
    final b = 2.0 * (fx * dx + fy * dy);
    final c = fx * fx + fy * fy - r * r;
    final disc = b * b - 4.0 * a * c;
    if (disc < 0.0) return null;
    final root = Math.sqrt(disc);
    final t0 = Math.max(0.0, (-b - root) / (2.0 * a));
    final t1 = Math.min(1.0, (-b + root) / (2.0 * a));
    if (t1 - t0 <= 1e-6) return null;
    return {
      x1: x1 + dx * t0,
      y1: y1 + dy * t0,
      x2: x1 + dx * t1,
      y2: y1 + dy * t1
    };
  }

  static function emitClippedCircleOrArc(push:(Mark, ?MarkStyle) -> Void, target:DetailCropTarget,
      arc:DetailArcSource):Void {
    final mcx = arc.mcx;
    final mcy = arc.mcy;
    final mr = arc.mr;
    final startDeg = arc.startDeg;
    final sweepDeg = arc.sweepDeg;
    final isFullCircle = arc.isFullCircle;
    final ink = arc.ink;
    final stroke = arc.stroke;
    final style = arc.style;
    final cropCx = target.cropCx;
    final cropCy = target.cropCy;
    final cropR = target.cropR;
    final dx = cropCx - mcx;
    final dy = cropCy - mcy;
    final d = Math.sqrt(dx * dx + dy * dy);
    final dcx = target.detailTr.localX(mcx);
    final dcy = target.detailTr.localY(mcy);
    final dr = mr * target.effScale;

    // Entire circle/arc lies inside the crop circle.
    if (d + mr <= cropR + 1e-6) {
      if (isFullCircle) push(Circle(dcx, dcy, dr, ink, stroke), style);
      else push(Arc(dcx, dcy, dr, startDeg, sweepDeg, ink, stroke), style);
      return;
    }
    // Completely disjoint or crop circle lies entirely inside the source circle's interior.
    if (d >= cropR + mr - 1e-6 || d + cropR <= mr + 1e-6 || d < 1e-9 || stroke <= 0) return;

    // Exact circle-circle intersection arc in paper-space degrees.
    final cosHalf = ((mr * mr + d * d - cropR * cropR) / (2.0 * mr * d)).clamp(-1.0, 1.0);
    final halfDeg = Math.acos(cosHalf) * 180.0 / Math.PI;
    if (halfDeg <= 1e-3) return;
    final centerPaperDeg = -Math.atan2(dy, dx) * 180.0 / Math.PI;
    final inStart = centerPaperDeg - halfDeg;
    final inEnd = centerPaperDeg + halfDeg;

    if (isFullCircle) {
      push(Arc(dcx, dcy, dr, inStart, halfDeg * 2.0, ink, stroke), style);
      return;
    }

    // Intersect normalized arc span [a0, a1] with [inStart, inEnd] across 360° wraps.
    var a0 = sweepDeg >= 0.0 ? startDeg : startDeg + sweepDeg;
    final aSpan = Math.abs(sweepDeg);
    a0 = ((a0 % 360.0) + 360.0) % 360.0;
    final a1 = a0 + aSpan;
    final w0 = ((inStart % 360.0) + 360.0) % 360.0;
    final w1 = w0 + (inEnd - inStart);
    for (shift in [-360.0, 0.0, 360.0]) {
      final lo = Math.max(a0, w0 + shift);
      final hi = Math.min(a1, w1 + shift);
      if (hi - lo > 1e-3) {
        push(Arc(dcx, dcy, dr, lo, hi - lo, ink, stroke), style);
      }
    }
  }

  static function shouldSkipDetailSourceStyle(style:Null<MarkStyle>):Bool {
    if (style == null) return false;
    final name = style.styleName;
    if (name == null) return false;
    return switch name {
      case "caption-rule" | "view-title" | "view-scale" | "detail-ring" | "detail-leader" | "section-cut"
        | "callout-leader" | "callout-arrow" | "callout-label" | "balloon" | "gdt" | "surface-finish" | "datum"
        | "dimension" | "dimension-arrow" | "dimension-text" | "pitch-dimension" | "dim-dot"
        | "centermark" | "pitch-circle":
        true;
      default:
        false;
    };
  }

  static function isCaptionRule(vp:Viewport, x1:Float, y1:Float, x2:Float, y2:Float):Bool {
    final ruleY = vp.height - 10.0;
    return Math.abs(x1) < 1e-3 && Math.abs(x2 - vp.width) < 1e-3
      && Math.abs(y1 - ruleY) < 1e-3 && Math.abs(y2 - ruleY) < 1e-3;
  }

  static function formatNum(v:Float):String {
    final r = v.roundTo(1);
    return '${Math.abs(r) < 1e-6 ? 0.0 : r}';
  }

  static function formatDetailScale(mag:Float):String {
    final r = mag.roundTo(1);
    return Math.abs(r - Math.round(r)) < 0.05 ? '(${Math.round(r)}:1)' : '(${formatNum(r)}:1)';
  }
}

private typedef DetailCropTarget = {
  detailTr:ViewportTransform,
  cropCx:Float,
  cropCy:Float,
  cropR:Float,
  effScale:Float
}

private typedef DetailArcSource = {
  mcx:Float,
  mcy:Float,
  mr:Float,
  startDeg:Float,
  sweepDeg:Float,
  isFullCircle:Bool,
  ink:String,
  stroke:Float,
  style:Null<MarkStyle>
}
