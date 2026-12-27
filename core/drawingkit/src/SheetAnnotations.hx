package drawingkit;

import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.PaperPosition;
import drawingkit.Sheet.Viewport;
import drawingkit.Sheet.ViewportTransform;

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
 * Pure 2D drafting annotation, section-cut, and detail-view emitters operating on `drawingkit.Sheet`.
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

  /** Emit an ISO 1101 GD&T feature-control frame with leader line on `sheet`. */
  public static function appendGdtFrame(sheet:Sheet, g:GdtSpec):Void {
    final cells = [g.symbol, g.tolerance];
    if (g.datumA.trim() != "") cells.push(g.datumA.trim());
    if (g.datumB.trim() != "") cells.push(g.datumB.trim());
    final h = 6.0;
    final widths = [for (c in cells) Math.max(6.0, c.codePointCount() * 2.1 + 3.0)];
    sheet.addMark(Line(g.x, g.y + h * 0.5, g.targetX, g.targetY, "#334155", 0.2),
      MarkStyle(styleName: "callout-leader"));
    final gdtStyle = MarkStyle(styleName: "gdt");
    var cursor = g.x;
    for (i in 0...cells.length) {
      final cw = widths[i];
      sheet.addMark(Box(cursor, g.y, cw, h, "#ffffff", 0.25), gdtStyle);
      sheet.addMark(Label(cursor + cw * 0.5, g.y + h * 0.5, cells[i], 2.4, Sheet.dark), gdtStyle);
      cursor += cw;
    }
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

    // Native circular detail border + caption bar.
    push(Circle(centerPx, centerPy, detailPaperR, Sheet.accent, 0.28),
      MarkStyle(dashArray: "3.0 1.5", styleName: "detail-ring"));
    final captionTop = vpH - captionH;
    push(Line(0.0, captionTop, vpW, captionTop, Sheet.accent, 0.35), MarkStyle(styleName: "caption-rule"));
    push(Label(vpW * 0.35, vpH - 5.0, 'Detail ${spec.label}', 3.0, Sheet.dark),
      MarkStyle(styleName: "view-title"));
    push(Label(vpW * 0.78, vpH - 5.0, 'Scale ${formatNum(spec.magnification)}x', 2.6, Sheet.accent),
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
        | "callout-leader" | "callout-arrow" | "callout-label" | "balloon" | "gdt"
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
