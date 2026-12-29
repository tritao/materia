package materia.project.drawing;

import materia.project.drawing.DrawingHiddenLines.DrawingOcclusionNode;
import materia.project.drawing.DrawingProjection.DrawingAnalyticalCircle;
import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingBounds;
import materia.project.drawing.DrawingVectors.Point2;
import materia.project.drawing.DrawingVectors.Point3;

/** Projects exact end-on B-Rep circles into arcs. */
internal class DrawingCircleProjection {
  /** Compute exact axis-aligned model-space bounds of a `DrawingArc` or full circle. */
  public static function arcBounds(arc:DrawingArc):DrawingBounds {
    final cx = arc.cx;
    final cy = arc.cy;
    final r = arc.radius;
    if (Math.abs(arc.sweepDeg) >= 359.999) {
      return DrawingBounds(minX: cx - r, minY: cy - r, maxX: cx + r, maxY: cy + r);
    }
    final a0 = arc.startDeg * Math.PI / 180.0;
    final a1 = (arc.startDeg + arc.sweepDeg) * Math.PI / 180.0;
    final x0 = cx + Math.cos(a0) * r;
    final y0 = cy + Math.sin(a0) * r;
    final x1 = cx + Math.cos(a1) * r;
    final y1 = cy + Math.sin(a1) * r;
    var minX = Math.min(x0, x1);
    var maxX = Math.max(x0, x1);
    var minY = Math.min(y0, y1);
    var maxY = Math.max(y0, y1);
    final lo = arc.sweepDeg >= 0.0 ? arc.startDeg : arc.startDeg + arc.sweepDeg;
    final hi = arc.sweepDeg >= 0.0 ? arc.startDeg + arc.sweepDeg : arc.startDeg;
    for (cardinal in [0.0, 90.0, 180.0, 270.0]) {
      var deg = cardinal;
      while (deg < lo) deg += 360.0;
      while (deg - 360.0 >= lo) deg -= 360.0;
      if (deg >= lo && deg <= hi) {
        final rad = cardinal * Math.PI / 180.0;
        final px = cx + Math.cos(rad) * r;
        final py = cy + Math.sin(rad) * r;
        minX = Math.min(minX, px);
        maxX = Math.max(maxX, px);
        minY = Math.min(minY, py);
        maxY = Math.max(maxY, py);
      }
    }
    return DrawingBounds(minX:, minY:, maxX:, maxY:);
  }

  static function positiveMod(value:Float, period:Float):Float {
    var r = value % period;
    if (r < 0.0) r += period;
    return r;
  }

  /**
   * Projects an exact end-on 3D B-Rep circular edge into native visible/hidden `DrawingArc`
   * primitives, splitting partially occluded circles/arcs cleanly along the BVH occlusion boundary.
   */
  public static function appendAnalyticalCircle(arcs:Array<DrawingArc>,
      circle:DrawingAnalyticalCircle,
      project:(Point3) -> Point2,
      occlusion:Null<DrawingOcclusionNode>,
      showHidden:Bool,
      epsilon:Float,
      unitScale:Float):Void {
    final c2 = project({x: circle.cx, y: circle.cy, z: circle.cz});
    final rMm = circle.radius * unitScale;
    if (!Math.isFinite(c2.x) || !Math.isFinite(c2.y) || !Math.isFinite(rMm) || rMm < 1e-4) return;

    var startRad = 0.0;
    var sweepRad = 2.0 * Math.PI;
    if (!circle.full) {
      final sx = circle.sx;
      final sy = circle.sy;
      final sz = circle.sz;
      final mx = circle.mx;
      final my = circle.my;
      final mz = circle.mz;
      final ex = circle.ex;
      final ey = circle.ey;
      final ez = circle.ez;
      if (sx == null || sy == null || sz == null || mx == null || my == null || mz == null
        || ex == null || ey == null || ez == null) {
        return;
      }
      final s2 = project({x: sx, y: sy, z: sz});
      final m2 = project({x: mx, y: my, z: mz});
      final e2 = project({x: ex, y: ey, z: ez});
      final aStart = Math.atan2(s2.y - c2.y, s2.x - c2.x);
      final aMid = Math.atan2(m2.y - c2.y, m2.x - c2.x);
      final aEnd = Math.atan2(e2.y - c2.y, e2.x - c2.x);
      final twoPi = 2.0 * Math.PI;
      final ccwEnd = positiveMod(aEnd - aStart, twoPi);
      if (ccwEnd < 1e-5 || twoPi - ccwEnd < 1e-5) return;
      final ccwMid = positiveMod(aMid - aStart, twoPi);
      startRad = aStart;
      sweepRad = ccwMid < ccwEnd ? ccwEnd : -(twoPi - ccwEnd);
    }

    final absSweepDeg = Math.abs(sweepRad) * 180.0 / Math.PI;
    if (absSweepDeg < 0.5) return;

    function occludedAtParam(t:Float):Bool {
      final theta = startRad + sweepRad * t;
      return DrawingHiddenLines.isPointOccluded({
        x: c2.x + rMm * Math.cos(theta),
        y: c2.y + rMm * Math.sin(theta),
        depth: c2.depth
      }, occlusion, epsilon);
    }

    final sampleCount = circle.full ? 72 : Math.max(16, Math.ceil(absSweepDeg / 5.0)).toInt();
    final occluded = [for (i in 0...sampleCount) occludedAtParam((i + 0.5) / sampleCount)];
    var occludedTotal = 0;
    for (flag in occluded) {
      if (flag) occludedTotal++;
    }

    if (occludedTotal == 0) {
      arcs.push({
        cx: c2.x,
        cy: c2.y,
        radius: rMm,
        startDeg: circle.full ? 0.0 : startRad * 180.0 / Math.PI,
        sweepDeg: circle.full ? 360.0 : sweepRad * 180.0 / Math.PI,
        style: "visible"
      });
      return;
    }
    if (occludedTotal == sampleCount) {
      if (showHidden) {
        arcs.push({
          cx: c2.x,
          cy: c2.y,
          radius: rMm,
          startDeg: circle.full ? 0.0 : startRad * 180.0 / Math.PI,
          sweepDeg: circle.full ? 360.0 : sweepRad * 180.0 / Math.PI,
          style: "hidden"
        });
      }
      return;
    }

    function refineTransition(tA:Float, occA:Bool, tB:Float):Float {
      var lo = tA;
      var hi = tB;
      for (_ in 0...8) {
        final mid = (lo + hi) * 0.5;
        if (occludedAtParam(mid) == occA) lo = mid;
        else hi = mid;
      }
      return (lo + hi) * 0.5;
    }

    // Build contiguous runs of uniform visibility along [0, 1].
    final runs:Array<{startIdx:Int, endIdx:Int, hidden:Bool}> = [];
    var runStart = 0;
    for (i in 1...sampleCount) {
      if (occluded[i] != occluded[runStart]) {
        runs.push({startIdx: runStart, endIdx: i - 1, hidden: occluded[runStart]});
        runStart = i;
      }
    }
    runs.push({startIdx: runStart, endIdx: sampleCount - 1, hidden: occluded[runStart]});

    final wraps = circle.full && runs.length > 1 && runs[0].hidden == runs[runs.length - 1].hidden;
    final runCount = wraps ? runs.length - 1 : runs.length;

    for (rIdx in 0...runCount) {
      final run = runs[rIdx];
      if (run.hidden && !showHidden) continue;

      final t0 = if (rIdx == 0) {
        if (wraps) {
          final lastRun = runs[runs.length - 1];
          final prevIdx = lastRun.startIdx - 1;
          refineTransition((prevIdx + 0.5) / sampleCount, occluded[prevIdx],
            (lastRun.startIdx + 0.5) / sampleCount) - 1.0;
        } else if (circle.full) {
          refineTransition((-0.5) / sampleCount, occluded[sampleCount - 1], 0.5 / sampleCount);
        } else {
          0.0;
        }
      } else {
        refineTransition((run.startIdx - 0.5) / sampleCount, occluded[run.startIdx - 1],
          (run.startIdx + 0.5) / sampleCount);
      };

      final t1 = if (rIdx == runCount - 1 && !wraps) {
        if (circle.full) {
          refineTransition((sampleCount - 0.5) / sampleCount, occluded[sampleCount - 1],
            (sampleCount + 0.5) / sampleCount);
        } else {
          1.0;
        }
      } else {
        refineTransition((run.endIdx + 0.5) / sampleCount, occluded[run.endIdx],
          (run.endIdx + 1.5) / sampleCount);
      };

      final spanSweepDeg = (t1 - t0) * sweepRad * 180.0 / Math.PI;
      if (Math.abs(spanSweepDeg) < 0.5) continue;
      final spanStartDeg = (startRad + sweepRad * t0) * 180.0 / Math.PI;
      arcs.push({
        cx: c2.x,
        cy: c2.y,
        radius: rMm,
        startDeg: spanStartDeg,
        sweepDeg: spanSweepDeg,
        style: run.hidden ? "hidden" : "visible"
      });
    }
  }

  /** Drops exact duplicate arcs and hidden arcs directly behind identical visible full circles. */
  public static function deduplicateArcs(arcs:Array<DrawingArc>):Array<DrawingArc> {
    if (arcs.length <= 1) return arcs;
    final visibleFullCircles = Map<String, Bool>();
    for (arc in arcs) {
      if (arc.style == "visible" && arc.faceName == null && Math.abs(arc.sweepDeg) >= 359.999) {
        final ck = '${Math.fround(arc.cx * 100.0)},${Math.fround(arc.cy * 100.0)},${Math.fround(arc.radius * 100.0)}';
        visibleFullCircles.set(ck, true);
      }
    }
    final seen = Map<String, Bool>();
    final out:Array<DrawingArc> = [];
    for (arc in arcs) {
      final ck = '${Math.fround(arc.cx * 100.0)},${Math.fround(arc.cy * 100.0)},${Math.fround(arc.radius * 100.0)}';
      if (arc.style == "hidden" && arc.faceName == null && visibleFullCircles.exists(ck)) continue;
      final isFull = Math.abs(arc.sweepDeg) >= 359.999;
      final ak = isFull
        ? '${arc.style}|${arc.faceName ?? ""}|$ck|full'
        : '${arc.style}|${arc.faceName ?? ""}|$ck|${Math.fround(arc.startDeg * 10.0)}|${Math.fround(arc.sweepDeg * 10.0)}';
      if (seen.exists(ak)) continue;
      seen.set(ak, true);
      out.push(arc);
    }
    return out;
  }
}
