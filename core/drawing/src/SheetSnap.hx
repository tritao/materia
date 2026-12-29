package materia.drawing;

import materia.drawing.Sheet.MarkStyle;
import materia.drawing.Sheet.Viewport;
import materia.drawing.Sheet.ViewportTransform;

/** A geometry snap target extracted from a `materia.drawing.Sheet` viewport. */
struct SheetSnapTarget {
  public final viewId:String;
  /** `"vertex"`, `"midpoint"`, or `"circle"`. */
  public final kind:String;
  public final modelX:Float;
  public final modelY:Float;
  public final paperX:Float;
  public final paperY:Float;
  /** Circle radius in model millimetres when `kind == "circle"`, otherwise `0.0`. */
  public final radiusModel:Float = 0.0;
  /** Circle radius in paper millimetres when `kind == "circle"`, otherwise `0.0`. */
  public final radiusPaper:Float = 0.0;
}

/**
 * Pure 2D snap target extraction and query helpers over any `materia.drawing.Sheet` whose viewports
 * carry a `ViewportTransform` (both architectural and mechanical drawings).
 */
class SheetSnap {
  /** Extract vertex, midpoint, and circular snap targets from viewports with a `ViewportTransform`. */
  public static function extract(sheet:Sheet, ?includeViewport:(Viewport) -> Bool):Array<SheetSnapTarget> {
    final targets:Array<SheetSnapTarget> = [];
    for (vp in sheet.views) {
      final trMaybe = vp.transform;
      if (trMaybe == null) continue;
      final tr:ViewportTransform = trMaybe;
      if (includeViewport != null && !includeViewport(vp)) continue;

      final seenVerts = Map<String, Bool>();
      final seenMids = Map<String, Bool>();
      final seenCircles = Map<String, Bool>();
      final visibleModelSegs:Array<{x1:Float, y1:Float, x2:Float, y2:Float}> = [];
      final scaleFactor = tr.scaleFactor > 1e-9 ? tr.scaleFactor : 1.0;

      function addVertex(lx:Float, ly:Float):Void {
        final mx = tr.modelX(lx);
        final my = tr.modelY(ly);
        final k = '${Math.fround(mx * 100.0)},${Math.fround(my * 100.0)}';
        if (seenVerts.exists(k)) return;
        seenVerts.set(k, true);
        targets.push(SheetSnapTarget(vp.id, "vertex", mx, my, vp.x + lx, vp.y + ly));
      }

      function addMidpoint(lx1:Float, ly1:Float, lx2:Float, ly2:Float):Void {
        final mx1 = tr.modelX(lx1);
        final my1 = tr.modelY(ly1);
        final mx2 = tr.modelX(lx2);
        final my2 = tr.modelY(ly2);
        final dx = mx2 - mx1;
        final dy = my2 - my1;
        if (dx * dx + dy * dy < 16.0) return;
        final mx = (mx1 + mx2) * 0.5;
        final my = (my1 + my2) * 0.5;
        final k = '${Math.fround(mx * 100.0)},${Math.fround(my * 100.0)}';
        if (seenMids.exists(k)) return;
        seenMids.set(k, true);
        targets.push(SheetSnapTarget(vp.id, "midpoint", mx, my, vp.x + (lx1 + lx2) * 0.5,
          vp.y + (ly1 + ly2) * 0.5));
      }

      function addCircle(mcx:Float, mcy:Float, rModel:Float):Void {
        if (!Math.isFinite(rModel) || rModel <= 1e-4) return;
        final k = '${Math.fround(mcx * 10.0)},${Math.fround(mcy * 10.0)},${Math.fround(rModel * 10.0)}';
        if (seenCircles.exists(k)) return;
        seenCircles.set(k, true);
        final px = vp.x + tr.localX(mcx);
        final py = vp.y + tr.localY(mcy);
        targets.push(SheetSnapTarget(vp.id, "circle", mcx, mcy, px, py, rModel, rModel * scaleFactor));
      }

      for (index in 0...vp.marks.length) {
        if (shouldSkipStyle(vp.markStyles.get(index))) continue;
        switch vp.marks[index] {
          case Line(x1, y1, x2, y2, _, _):
            if (isCaptionRule(vp, x1, y1, x2, y2)) continue;
            final mx1 = tr.modelX(x1);
            final my1 = tr.modelY(y1);
            final mx2 = tr.modelX(x2);
            final my2 = tr.modelY(y2);
            visibleModelSegs.push({x1: mx1, y1: my1, x2: mx2, y2: my2});
            addVertex(x1, y1);
            addVertex(x2, y2);
            addMidpoint(x1, y1, x2, y2);
          case Box(bx, by, bw, bh, _, _):
            if (bw <= 1e-5 || bh <= 1e-5) continue;
            final x1 = bx;
            final y1 = by;
            final x2 = bx + bw;
            final y2 = by + bh;
            addVertex(x1, y1);
            addVertex(x2, y1);
            addVertex(x2, y2);
            addVertex(x1, y2);
            addMidpoint(x1, y1, x2, y1);
            addMidpoint(x2, y1, x2, y2);
            addMidpoint(x2, y2, x1, y2);
            addMidpoint(x1, y2, x1, y1);
          case Polygon(points, _, _):
            if (points.length < 2) continue;
            for (p in points) addVertex(p.x, p.y);
            final edgeCount = points.length >= 3 ? points.length : 1;
            for (i in 0...edgeCount) {
              final a = points[i];
              final b = points[(i + 1) % points.length];
              addMidpoint(a.x, a.y, b.x, b.y);
            }
          case Circle(cx, cy, r, _, _):
            if (Math.isFinite(r) && r > 1e-5) {
              addCircle(tr.modelX(cx), tr.modelY(cy), r / scaleFactor);
            }
          case Arc(cx, cy, r, startDeg, sweepDeg, _, _):
            if (Math.isFinite(r) && r > 1e-5 && Math.isFinite(startDeg) && Math.isFinite(sweepDeg)) {
              addCircle(tr.modelX(cx), tr.modelY(cy), r / scaleFactor);
              final absSweep = Math.abs(sweepDeg);
              if (absSweep > 1e-4 && absSweep < 359.999) {
                final a0 = startDeg * Math.PI / 180.0;
                final a1 = (startDeg + sweepDeg) * Math.PI / 180.0;
                addVertex(cx + Math.cos(a0) * r, cy + Math.sin(a0) * r);
                addVertex(cx + Math.cos(a1) * r, cy + Math.sin(a1) * r);
              }
            }
          case Label(_, _, _, _, _) | VerticalLabel(_, _, _, _, _):
        }
      }

      for (circle in detectCircles(visibleModelSegs)) {
        addCircle(circle.cx, circle.cy, circle.r);
      }
    }
    return targets;
  }

  /** Find the nearest snap target within `maxPaperRadiusMm` (optionally restricted to `viewId`). */
  public static function nearest(targets:Array<SheetSnapTarget>, paperX:Float, paperY:Float,
      maxPaperRadiusMm:Float = 6.0, ?viewId:String):Null<SheetSnapTarget> {
    var best:Null<SheetSnapTarget> = null;
    var bestDist = maxPaperRadiusMm;
    for (t in targets) {
      if (viewId != null && t.viewId != viewId) continue;
      final dx = t.paperX - paperX;
      final dy = t.paperY - paperY;
      final d = Math.sqrt(dx * dx + dy * dy);
      if (d <= maxPaperRadiusMm && (best == null || d < bestDist)) {
        bestDist = d;
        best = t;
      }
    }
    return best;
  }

  /** Find the nearest circular snap target by clicking near either its center or its projected rim. */
  public static function nearestCircle(targets:Array<SheetSnapTarget>, paperX:Float, paperY:Float,
      maxPaperRadiusMm:Float = 10.0):Null<SheetSnapTarget> {
    var best:Null<SheetSnapTarget> = null;
    var bestDist = maxPaperRadiusMm;
    for (t in targets) {
      if (t.kind != "circle") continue;
      final dx = t.paperX - paperX;
      final dy = t.paperY - paperY;
      final centerDist = Math.sqrt(dx * dx + dy * dy);
      final d = t.radiusPaper > 0.0 ? Math.min(centerDist, Math.abs(centerDist - t.radiusPaper)) : centerDist;
      if (d <= maxPaperRadiusMm
        && (best == null || d < bestDist - 1e-6
        || (Math.abs(d - bestDist) <= 1e-6 && t.radiusModel < best.radiusModel))) {
        bestDist = d;
        best = t;
      }
    }
    return best;
  }

  /** Detect circular features (holes, bosses, fillets) from short chained tessellated edge segments. */
  public static function detectCircles(segs:Array<{x1:Float, y1:Float, x2:Float, y2:Float}>):Array<{
    cx:Float,
    cy:Float,
    r:Float
  }> {
    final adj = Map<String, Array<{x:Float, y:Float, ox:Float, oy:Float}>>();
    function key(x:Float, y:Float):String return '${Math.fround(x * 1000.0)},${Math.fround(y * 1000.0)}';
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

    final candidates = Map<String, {cx:Float, cy:Float, r:Float, votes:Int}>();
    for (neighbors in adj) {
      if (neighbors.length != 2) continue;
      final p1 = neighbors[0];
      final fit = circumcircle(p1.ox, p1.oy, p1.x, p1.y, neighbors[1].ox, neighbors[1].oy);
      if (fit == null || fit.r < 0.5 || fit.r > 2000.0) continue;
      final ck = '${Math.fround(fit.cx * 10.0)},${Math.fround(fit.cy * 10.0)},${Math.fround(fit.r * 10.0)}';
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

  static function shouldSkipStyle(style:Null<MarkStyle>):Bool {
    if (style == null) return false;
    final name = style.styleName;
    if (name == null) return false;
    return switch name {
      case "caption-rule" | "view-title" | "view-scale" | "dimension" | "dimension-arrow" | "dimension-text"
        | "pitch-dimension" | "dim-dot" | "note-dot" | "elevation-marker" | "door-swing"
        | "callout-leader" | "callout-arrow" | "callout-label" | "balloon" | "gdt" | "surface-finish" | "datum"
        | "section-cut" | "detail-ring" | "detail-leader" | "hatch" | "section-hatch" | "hidden"
        | "center" | "centre" | "centerline" | "centreline" | "centermark" | "pitch-circle":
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
}
