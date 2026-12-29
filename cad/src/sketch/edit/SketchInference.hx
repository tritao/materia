package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchNumbers;
import materia.cad.sketch.SolvedSketch;

/** Optional grid step, excluded entity/point IDs, and enable toggle for `SketchInference.snap`. */
typedef SketchSnapOptions = {
  ?gridStep:Float,
  ?exclude:Array<String>,
  ?enabled:Bool
}

/**
  Snapping while drawing, in sketch coordinates and pixels. Candidates, best first: an
  existing point, a line's midpoint, a curve, alignment with another point's x or y, the grid. Ctrl (or switching
  snapping off) turns it all off. It only reads the sketch; it never edits it.
 */
class SketchInference {
  /** How close, in pixels, a candidate must be to take hold. */
  public static inline final REACH_PIXELS:Float = 8.0;
  /** How close, in pixels, an x or y must be to another point's to align with it. */
  public static inline final ALIGN_PIXELS:Float = 5.0;

  public static function snap(sketch:ConstrainedSketch, solved:Null<SolvedSketch>, picker:Null<SketchPicker>, x:Float,
      y:Float, pixel:Float, ?options:SketchSnapOptions):SketchSnap {
    final enabled = options?.enabled ?? true;
    final gridStep = options?.gridStep ?? 0.0;
    final exclude = options?.exclude;
    if (!enabled)
      return SketchSnap("free", x, y);
    final skip = exclude ?? [];
    final reach = REACH_PIXELS * pixel;
    if (solved != null) {
      // An existing point.
      var bestPoint:Null<String> = null;
      var bestDistance = reach;
      for (point in sketch.viewPoints()) {
        if (skip.contains(point.id))
          continue;
        final at = solved.viewPoint(point.id);
        final distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
        if (distance <= bestDistance) {
          bestPoint = point.id;
          bestDistance = distance;
        }
      }
      if (bestPoint != null) {
        final at = solved.viewPoint(bestPoint);
        return SketchSnap("point", at[0], at[1], bestPoint);
      }
      // A line's midpoint.
      var bestMid:Null<String> = null;
      var midX = 0.0;
      var midY = 0.0;
      bestDistance = reach;
      for (entity in sketch.viewEntities()) {
        final second = entity.second;
        if (entity.kind != "line" || second == null || skip.contains(entity.id))
          continue;
        final a = solved.viewPoint(entity.first);
        final b = solved.viewPoint(second);
        final mx = (a[0] + b[0]) / 2;
        final my = (a[1] + b[1]) / 2;
        final distance = Math.sqrt((mx - x) * (mx - x) + (my - y) * (my - y));
        if (distance <= bestDistance) {
          bestMid = entity.id;
          bestDistance = distance;
          midX = mx;
          midY = my;
        }
      }
      if (bestMid != null)
        return SketchSnap("midpoint", midX, midY, null, bestMid);
    }
    // A curve.
    if (picker != null) {
      final pick = picker.pick(x, y, pixel, REACH_PIXELS);
      if (pick != null && pick.kind == "entity" && !skip.contains(pick.id))
        return SketchSnap("curve", pick.x, pick.y, null, pick.id);
    }
    // Alignment with another point's x or y, then the grid.
    var snappedX = x;
    var snappedY = y;
    var alignedWithX:Null<Array<Float>> = null;
    var alignedWithY:Null<Array<Float>> = null;
    if (solved != null) {
      var reachX = ALIGN_PIXELS * pixel;
      var reachY = ALIGN_PIXELS * pixel;
      for (point in sketch.viewPoints()) {
        if (skip.contains(point.id))
          continue;
        final at = solved.viewPoint(point.id);
        if (Math.abs(at[0] - x) < reachX) {
          reachX = Math.abs(at[0] - x);
          snappedX = at[0];
          alignedWithX = at;
        }
        if (Math.abs(at[1] - y) < reachY) {
          reachY = Math.abs(at[1] - y);
          snappedY = at[1];
          alignedWithY = at;
        }
      }
    }
    if (alignedWithX != null || alignedWithY != null) {
      // Each guide runs from the point aligned with to where the cursor lands.
      var guides:Array<Float> = [];
      if (alignedWithX != null)
        guides = guides.concat([alignedWithX[0], alignedWithX[1], snappedX, snappedY]);
      if (alignedWithY != null)
        guides = guides.concat([alignedWithY[0], alignedWithY[1], snappedX, snappedY]);
      return SketchSnap("align", snappedX, snappedY, null, null, guides);
    }
    if (gridStep > 0) {
      final gx = SketchNumbers.round(x / gridStep) * gridStep;
      final gy = SketchNumbers.round(y / gridStep) * gridStep;
      if (Math.abs(gx - x) <= reach && Math.abs(gy - y) <= reach)
        return SketchSnap("grid", gx, gy);
    }
    return SketchSnap("free", x, y);
  }
}
