package app.editor;

import drawingkit.Sheet;
import drawingkit.Sheet.Mark;
import drawingkit.Sheet.MarkStyle;
import drawingkit.Sheet.PaperContent;
import drawingkit.Sheet.Viewport;
import projectkit.drawing.DrawingProjection.ProjectedDrawingView;

/** Exact affine mapping between a projected view's model mm and its placed `Viewport` paper mm. */
typedef DrawingViewTransform = {
  final viewId:String;
  final view:ProjectedDrawingView;
  final viewport:Viewport;
  final scaleFactor:Float;
  final minX:Float;
  final maxY:Float;
  final originX:Float; // viewport-local X of model minX
  final originY:Float; // viewport-local Y of model maxY
}

/** A snap target on a composed sheet (projected vertex, edge midpoint, or detected circle/bore). */
typedef DrawingSnapTarget = {
  final viewId:String;
  /** `"vertex"`, `"midpoint"`, or `"circle"`. */
  final kind:String;
  final modelX:Float;
  final modelY:Float;
  final paperX:Float;
  final paperY:Float;
  /** Radius in model mm when `kind == "circle"`, otherwise `0.0`. */
  final radiusModel:Float;
}

/**
 * Pure 2D mechanical drawing geometry helpers:
 * - Exact model-to-paper viewport transforms (matching `DrawingSvgExporter.toViewport`)
 * - Projected vertex, midpoint, and circular-bore snap target extraction
 * - ISO 128-40 `A—A` cutting-plane arrows on parent orthographic views
 * - Exact segment-to-circle clipping and magnified circular Detail View generation
 */
class MechanicalDrawingGeometry {
  static inline final PAD_X_MM:Float = 6.0;
  static inline final PAD_TOP_MM:Float = 4.0;
  static inline final DIM_TOP_EXTRA_MM:Float = 7.0;
  static inline final DIM_LEFT_EXTRA_MM:Float = 8.0;
  static inline final CALLOUT_GAP_MM:Float = 7.0;
  static inline final CALLOUT_CHAR_WIDTH_MM:Float = 1.65;
  static inline final CALLOUT_PITCH_MM:Float = 4.0;

  /** Compute exact model-to-paper transforms for every projected view placed on `sheet`. */
  public static function computeViewTransforms(sheet:Sheet, views:Array<ProjectedDrawingView>,
      scaleFactor:Float, showDimensions:Bool):Map<String, DrawingViewTransform> {
    final result = new Map<String, DrawingViewTransform>();
    final viewById = new Map<String, ProjectedDrawingView>();
    for (v in views) viewById.set(v.viewId, v);

    for (vp in sheet.views) {
      final proj = viewById.get(vp.id);
      if (proj == null) continue;
      final frame = geometryFrame(proj);
      final padLeft = PAD_X_MM + (showDimensions ? DIM_LEFT_EXTRA_MM : 0.0);
      final padTop = PAD_TOP_MM + (showDimensions ? DIM_TOP_EXTRA_MM : 0.0);
      final drawnWidth = frame.spanX * scaleFactor;
      final drawnHeight = frame.spanY * scaleFactor;
      final callouts = proj.callouts;
      final hasCallouts = callouts.length > 0;
      var maxCalloutWidth = 0.0;
      for (c in callouts) maxCalloutWidth = Math.max(maxCalloutWidth, c.text.codePointCount() * CALLOUT_CHAR_WIDTH_MM);
      final calloutMinHeight = hasCallouts ? (callouts.length - 1) * CALLOUT_PITCH_MM + 4.0 : 0.0;
      final bodyHeight = Math.max(drawnHeight, calloutMinHeight);
      final geomOffsetY = (bodyHeight - drawnHeight) / 2.0;
      final rawContentWidth = padLeft + drawnWidth + (hasCallouts ? CALLOUT_GAP_MM + maxCalloutWidth : 0.0) + PAD_X_MM;
      final vpWidth = Math.max(55.0, rawContentWidth);
      final geomOffsetX = rawContentWidth < vpWidth ? (vpWidth - rawContentWidth) / 2.0 : 0.0;

      result.set(vp.id, {
        viewId: vp.id,
        view: proj,
        viewport: vp,
        scaleFactor: scaleFactor,
        minX: frame.minX,
        maxY: frame.maxY,
        originX: padLeft + geomOffsetX,
        originY: padTop + geomOffsetY
      });
    }
    return result;
  }

  /** Map a model-space point `(mx, my)` inside `t` to sheet paper coordinates `(x, y)`. */
  public static function modelToPaper(t:DrawingViewTransform, mx:Float, my:Float):{x:Float, y:Float} {
    return {
      x: t.viewport.x + t.originX + (mx - t.minX) * t.scaleFactor,
      y: t.viewport.y + t.originY + (t.maxY - my) * t.scaleFactor
    };
  }

  /** Map a sheet paper coordinate `(px, py)` inside `t` back to model mm `(x, y)`. */
  public static function paperToModel(t:DrawingViewTransform, px:Float, py:Float):{x:Float, y:Float} {
    final s = t.scaleFactor > 1e-9 ? t.scaleFactor : 1.0;
    return {
      x: t.minX + (px - t.viewport.x - t.originX) / s,
      y: t.maxY - (py - t.viewport.y - t.originY) / s
    };
  }

  /** Extract projected vertices, edge midpoints, and circular hole/arc snap targets across all views. */
  public static function extractSnapTargets(transforms:Map<String, DrawingViewTransform>):Array<DrawingSnapTarget> {
    final targets:Array<DrawingSnapTarget> = [];
    for (t in transforms) {
      final seenVerts = new Map<String, Bool>();
      final visibleSegs:Array<{x1:Float, y1:Float, x2:Float, y2:Float}> = [];
      for (line in t.view.lines) {
        if (line.style != "visible" && line.style != "section" && line.style != "thread-major") continue;
        visibleSegs.push({x1: line.x1, y1: line.y1, x2: line.x2, y2: line.y2});
        // Add unique endpoints as vertex snap targets.
        for (pt in [{x: line.x1, y: line.y1}, {x: line.x2, y: line.y2}]) {
          final k = '${Math.fround(pt.x * 100)},${Math.fround(pt.y * 100)}';
          if (seenVerts.exists(k)) continue;
          seenVerts.set(k, true);
          final paper = modelToPaper(t, pt.x, pt.y);
          targets.push({
            viewId: t.viewId,
            kind: "vertex",
            modelX: pt.x,
            modelY: pt.y,
            paperX: paper.x,
            paperY: paper.y,
            radiusModel: 0.0
          });
        }
        // Add midpoint snap target for longer straight edges (> 4 mm).
        final dx = line.x2 - line.x1, dy = line.y2 - line.y1;
        if (dx * dx + dy * dy >= 16.0) {
          final mx = (line.x1 + line.x2) * 0.5, my = (line.y1 + line.y2) * 0.5;
          final paper = modelToPaper(t, mx, my);
          targets.push({
            viewId: t.viewId,
            kind: "midpoint",
            modelX: mx,
            modelY: my,
            paperX: paper.x,
            paperY: paper.y,
            radiusModel: 0.0
          });
        }
      }

      // Detect circular bores/bosses from chained equal-radius tessellated arcs.
      for (circle in detectCircles(visibleSegs)) {
        final paper = modelToPaper(t, circle.cx, circle.cy);
        targets.push({
          viewId: t.viewId,
          kind: "circle",
          modelX: circle.cx,
          modelY: circle.cy,
          paperX: paper.x,
          paperY: paper.y,
          radiusModel: circle.r
        });
      }
    }
    return targets;
  }

  /** Find the nearest snap target within `maxPaperRadiusMm` (preferring circles when `circlesOnly` is true). */
  public static function nearestSnap(targets:Array<DrawingSnapTarget>, paperX:Float, paperY:Float,
      maxPaperRadiusMm:Float = 6.0, circlesOnly:Bool = false, ?viewId:String):Null<DrawingSnapTarget> {
    var best:Null<DrawingSnapTarget> = null;
    var bestDist = maxPaperRadiusMm;
    for (t in targets) {
      if (circlesOnly && t.kind != "circle") continue;
      if (viewId != null && t.viewId != viewId) continue;
      final dx = t.paperX - paperX, dy = t.paperY - paperY;
      final d = Math.sqrt(dx * dx + dy * dy);
      if (d <= bestDist) {
        bestDist = d;
        best = t;
      }
      // For circles, also allow clicking near the rim of the circle!
      if (t.kind == "circle") {
        // Approximate paper radius using distance to center vs scaled rim; handled cleanly by caller via rim check too.
      }
    }
    return best;
  }

  /** Find the nearest detected circular feature by clicking near either its center OR its projected rim. */
  public static function nearestCircleSnap(targets:Array<DrawingSnapTarget>,
      transforms:Map<String, DrawingViewTransform>,
      paperX:Float, paperY:Float, maxPaperRadiusMm:Float = 8.0):Null<DrawingSnapTarget> {
    var best:Null<DrawingSnapTarget> = null;
    var bestDist = maxPaperRadiusMm;
    for (t in targets) {
      if (t.kind != "circle") continue;
      final tr = transforms.get(t.viewId);
      if (tr == null) continue;
      final dx = t.paperX - paperX, dy = t.paperY - paperY;
      final centerDist = Math.sqrt(dx * dx + dy * dy);
      final paperR = t.radiusModel * tr.scaleFactor;
      final rimDist = Math.abs(centerDist - paperR);
      final d = Math.min(centerDist, rimDist);
      if (d <= bestDist) {
        bestDist = d;
        best = t;
      }
    }
    return best;
  }

  /**
   * Draw an ISO 128-40 cutting-plane line `A—A` with viewing direction arrows on the parent
   * orthographic view that sees the section plane edge-on. Returns the parent viewport id if drawn.
   */
  public static function appendSectionCutLine(_sheet:Sheet, transforms:Map<String, DrawingViewTransform>,
      sectionAxis:Int, boundsCenter:Array<Float>):Null<String> {
    // Pick the canonical parent view that cuts across `sectionAxis`:
    // axis 1 (Y cut, looking along -Y): horizontal cut line across Top view (at y = centerY).
    // axis 0 (X cut, looking along +X): vertical cut line across Front or Top view (at x = centerX).
    // axis 2 (Z cut, looking along +Z): horizontal cut line across Front or Right view (at z = centerZ).
    final parentId = if (sectionAxis == 1) {
      transforms.exists("Top") ? "Top" : (transforms.exists("Right") ? "Right" : null);
    } else if (sectionAxis == 0) {
      transforms.exists("Front") ? "Front" : (transforms.exists("Top") ? "Top" : null);
    } else {
      transforms.exists("Front") ? "Front" : (transforms.exists("Right") ? "Right" : null);
    };
    if (parentId == null) return null;
    final tr = transforms.get(parentId);
    if (tr == null) return null;

    final vp = tr.viewport;
    final frame = geometryFrame(tr.view);
    final isHorizontal = (sectionAxis == 1 && parentId == "Top") || sectionAxis == 2;
    final cutStyle = new MarkStyle(dashArray: "6.0 1.5 1.2 1.5", styleName: "centre");
    final arrowStyle = new MarkStyle(styleName: "section");
    final labelStyle = new MarkStyle(styleName: "callout-label");

    if (isHorizontal) {
      final cutModelY = sectionAxis == 1 ? boundsCenter[1] : boundsCenter[2];
      final yLocal = tr.originY + (tr.maxY - cutModelY) * tr.scaleFactor;
      final x0 = Math.max(2.0, tr.originX - 4.0);
      final x1 = Math.min(vp.width - 2.0, tr.originX + frame.spanX * tr.scaleFactor + 4.0);
      vp.addMark(Line(x0, yLocal, x1, yLocal, Sheet.accent, 0.35), cutStyle);
      // Arrows pointing upward (towards retained half)
      final arrowDir = -1.0;
      for (ax in [x0 + 1.5, x1 - 1.5]) {
        vp.addMark(Line(ax, yLocal, ax, yLocal + arrowDir * 5.5, Sheet.dark, 0.32), arrowStyle);
        vp.addMark(Line(ax, yLocal + arrowDir * 5.5, ax - 1.2, yLocal + arrowDir * 3.5, Sheet.dark, 0.3), arrowStyle);
        vp.addMark(Line(ax, yLocal + arrowDir * 5.5, ax + 1.2, yLocal + arrowDir * 3.5, Sheet.dark, 0.3), arrowStyle);
        vp.addMark(Label(ax, yLocal + arrowDir * 7.8, "A", 3.0, Sheet.dark), labelStyle);
      }
    } else {
      final cutModelX = sectionAxis == 0 ? boundsCenter[0] : boundsCenter[1];
      final xLocal = tr.originX + (cutModelX - tr.minX) * tr.scaleFactor;
      final y0 = Math.max(2.0, tr.originY - 4.0);
      final y1 = Math.min(vp.height - 12.0, tr.originY + frame.spanY * tr.scaleFactor + 4.0);
      vp.addMark(Line(xLocal, y0, xLocal, y1, Sheet.accent, 0.35), cutStyle);
      final arrowDir = 1.0;
      for (ay in [y0 + 1.5, y1 - 1.5]) {
        vp.addMark(Line(xLocal, ay, xLocal + arrowDir * 5.5, ay, Sheet.dark, 0.32), arrowStyle);
        vp.addMark(Line(xLocal + arrowDir * 5.5, ay, xLocal + arrowDir * 3.5, ay - 1.2, Sheet.dark, 0.3), arrowStyle);
        vp.addMark(Line(xLocal + arrowDir * 5.5, ay, xLocal + arrowDir * 3.5, ay + 1.2, Sheet.dark, 0.3), arrowStyle);
        vp.addMark(Label(xLocal + arrowDir * 7.8, ay, "A", 3.0, Sheet.dark), labelStyle);
      }
    }
    return parentId;
  }

  /**
   * Build a circular magnified Detail View (`Detail B`, etc.) clipped from `parentTransform`,
   * draw the dashed callout circle + label on the parent viewport, and return the new `Viewport`.
   */
  public static function buildDetailViewport(sheet:Sheet, parentTransform:DrawingViewTransform, id:String,
      label:String, cxModel:Float, cyModel:Float, radiusModel:Float, magnification:Float):Null<Viewport> {
    if (radiusModel <= 0.5 || magnification <= 1.0) return null;
    final parentVp = parentTransform.viewport;
    final calloutPaper = modelToPaper(parentTransform, cxModel, cyModel);
    final calloutLocalX = calloutPaper.x - parentVp.x;
    final calloutLocalY = calloutPaper.y - parentVp.y;
    final calloutLocalR = Math.max(3.0, radiusModel * parentTransform.scaleFactor);

    // Draw dashed detail callout ring + letter on parent viewport.
    final ringStyle = new MarkStyle(dashArray: "2.0 1.2", styleName: "centre");
    final segs = 28;
    for (k in 0...segs) {
      final a0 = (k / segs) * Math.PI * 2.0;
      final a1 = ((k + 1) / segs) * Math.PI * 2.0;
      parentVp.addMark(Line(calloutLocalX + Math.cos(a0) * calloutLocalR,
        calloutLocalY + Math.sin(a0) * calloutLocalR,
        calloutLocalX + Math.cos(a1) * calloutLocalR,
        calloutLocalY + Math.sin(a1) * calloutLocalR,
        Sheet.accent, 0.25), ringStyle);
    }
    parentVp.addMark(Label(calloutLocalX + calloutLocalR + 3.0, calloutLocalY - calloutLocalR * 0.6, label, 3.0,
      Sheet.accent), new MarkStyle(styleName: "callout-label"));

    // Build magnified detail viewport in paper mm, stepping radius down if the sheet is crowded.
    final detailScale = parentTransform.scaleFactor * magnification;
    final idealPaperR = Math.max(14.0, Math.min(34.0, radiusModel * detailScale));
    final pad = 5.0;
    final captionH = 10.0;
    var detailPaperR = idealPaperR;
    var vpW = 0.0;
    var vpH = 0.0;
    var pos:Null<drawingkit.Sheet.PaperPosition> = null;
    for (candidateR in [idealPaperR, idealPaperR * 0.8, idealPaperR * 0.65, 15.0, 12.0, 9.0]) {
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
    final effScale = detailPaperR / radiusModel;

    final marks:Array<Mark> = [];
    final styles = new Map<Int, MarkStyle>();
    function push(mark:Mark, ?style:MarkStyle):Void {
      final idx = marks.length;
      marks.push(mark);
      if (style != null) styles.set(idx, style);
    }

    final centerPx = vpW * 0.5;
    final centerPy = pad + detailPaperR;
    // Clip and emit every line from the parent projected view inside the circle.
    for (line in parentTransform.view.lines) {
      final clipped = clipSegmentToCircle(line.x1, line.y1, line.x2, line.y2, cxModel, cyModel, radiusModel);
      if (clipped == null) continue;
      final px1 = centerPx + (clipped.x1 - cxModel) * effScale;
      final py1 = centerPy - (clipped.y1 - cyModel) * effScale;
      final px2 = centerPx + (clipped.x2 - cxModel) * effScale;
      final py2 = centerPy - (clipped.y2 - cyModel) * effScale;
      final isHidden = line.style == "hidden" || line.style == "thread-minor";
      final isCentre = line.style == "centre" || line.style == "center";
      final ink = line.style == "section-hatch" ? "#475569" : (isCentre ? Sheet.accent : Sheet.dark);
      final stroke = line.style == "section" ? 0.35 : (isHidden || line.style == "section-hatch" ? 0.16 : 0.25);
      final dash = isHidden ? "1.5 1.0" : (isCentre ? "4.0 1.0 0.8 1.0" : null);
      push(Line(px1, py1, px2, py2, ink, stroke), new MarkStyle(dashArray: dash, styleName: line.style));
    }

    // Circular detail frame ring.
    final frameSegs = 40;
    for (k in 0...frameSegs) {
      final a0 = (k / frameSegs) * Math.PI * 2.0;
      final a1 = ((k + 1) / frameSegs) * Math.PI * 2.0;
      push(Line(centerPx + Math.cos(a0) * detailPaperR,
        centerPy + Math.sin(a0) * detailPaperR,
        centerPx + Math.cos(a1) * detailPaperR,
        centerPy + Math.sin(a1) * detailPaperR,
        Sheet.accent, 0.28), new MarkStyle(dashArray: "3.0 1.5", styleName: "centre"));
    }

    // Caption bar matching standard mechanical views.
    final captionTop = vpH - captionH;
    push(Line(0.0, captionTop, vpW, captionTop, Sheet.accent, 0.35), new MarkStyle(styleName: "caption-rule"));
    final magText = '${magnification.roundTo(1)}x';
    push(Label(vpW * 0.35, vpH - 5.0, 'Detail $label', 3.0, Sheet.dark), new MarkStyle(styleName: "view-title"));
    push(Label(vpW * 0.78, vpH - 5.0, 'Scale $magText', 2.6, Sheet.accent), new MarkStyle(styleName: "view-scale"));

    final content = new PaperContent(vpW, vpH, marks, styles);
    return new Viewport(id, "", pos.x, pos.y, 1, 0, 0, 0, 0, content:);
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

  /** Detect circular features (holes, bosses, fillets) from short chained tessellated edge segments. */
  public static function detectCircles(segs:Array<{x1:Float, y1:Float, x2:Float, y2:Float}>):Array<{
    cx:Float,
    cy:Float,
    r:Float
  }> {
    // Build adjacency of short arc-like segments and fit circumcircles to connected triplets.
    final adj = new Map<String, Array<{x:Float, y:Float, ox:Float, oy:Float}>>();
    function key(x:Float, y:Float):String return '${Math.fround(x * 1000)},${Math.fround(y * 1000)}';
    function addEdge(ax:Float, ay:Float, bx:Float, by:Float):Void {
      final k = key(ax, ay);
      var list = adj.get(k);
      if (list == null) {
        list = [];
        adj.set(k, list);
      }
      list.push({x: ax, y: ay, ox: bx, oy: by});
    }
    for (s in segs) {
      final dx = s.x2 - s.x1, dy = s.y2 - s.y1;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (len < 0.05 || len > 12.0) continue;
      addEdge(s.x1, s.y1, s.x2, s.y2);
      addEdge(s.x2, s.y2, s.x1, s.y1);
    }

    final candidates = new Map<String, {cx:Float, cy:Float, r:Float, votes:Int}>();
    for (neighbors in adj) {
      if (neighbors.length != 2) continue;
      final p1 = neighbors[0];
      final p0x = p1.ox, p0y = p1.oy;
      final p1x = p1.x, p1y = p1.y;
      final p2x = neighbors[1].ox, p2y = neighbors[1].oy;
      final fit = circumcircle(p0x, p0y, p1x, p1y, p2x, p2y);
      if (fit == null || fit.r < 0.5 || fit.r > 2000.0) continue;
      final ck = '${Math.fround(fit.cx * 10)},${Math.fround(fit.cy * 10)},${Math.fround(fit.r * 10)}';
      final cur = candidates.get(ck);
      if (cur == null) {
        candidates.set(ck, {cx: fit.cx, cy: fit.cy, r: fit.r, votes: 1});
      }
      else {
        final n = cur.votes + 1;
        candidates.set(ck, {
          cx: (cur.cx * cur.votes + fit.cx) / n,
          cy: (cur.cy * cur.votes + fit.cy) / n,
          r: (cur.r * cur.votes + fit.r) / n,
          votes: n
        });
      }
    }

    final out:Array<{cx:Float, cy:Float, r:Float}> = [];
    for (c in candidates) {
      if (c.votes >= 4) out.push({cx: c.cx, cy: c.cy, r: c.r});
    }
    return out;
  }

  static function circumcircle(ax:Float, ay:Float, bx:Float, by:Float, cx:Float,
      cy:Float):Null<{
        cx:Float,
        cy:Float,
        r:Float
      }> {
    final d = 2.0 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
    if (Math.abs(d) < 1e-6) return null;
    final a2 = ax * ax + ay * ay;
    final b2 = bx * bx + by * by;
    final c2 = cx * cx + cy * cy;
    final ux = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d;
    final uy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d;
    final r = Math.sqrt((ax - ux) * (ax - ux) + (ay - uy) * (ay - uy));
    return Math.isFinite(r) ? {cx: ux, cy: uy, r: r} : null;
  }

  static function geometryFrame(drawing:ProjectedDrawingView):{
    minX:Float,
    minY:Float,
    maxX:Float,
    maxY:Float,
    spanX:Float,
    spanY:Float
  } {
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY;
    for (line in drawing.lines) {
      minX = Math.min(minX, Math.min(line.x1, line.x2));
      minY = Math.min(minY, Math.min(line.y1, line.y2));
      maxX = Math.max(maxX, Math.max(line.x1, line.x2));
      maxY = Math.max(maxY, Math.max(line.y1, line.y2));
    }
    if (!Math.isFinite(minX)) {
      minX = drawing.bounds.minX;
      minY = drawing.bounds.minY;
      maxX = drawing.bounds.maxX;
      maxY = drawing.bounds.maxY;
    }
    return {
      minX: minX,
      minY: minY,
      maxX: maxX,
      maxY: maxY,
      spanX: Math.max(1e-3, maxX - minX),
      spanY: Math.max(1e-3, maxY - minY)
    };
  }
}
