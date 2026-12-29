package materia.project.drawing;

import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingLine;

/** Turns chains of tessellated line segments back into circles and arcs. */
internal class DrawingArcFitting {
  /**
   * Conservatively consolidates contiguous chains of co-styled HLR line segments that lie on exact
   * circular loops (>= 10 segments, 360°) or clean circular arcs (>= 6 segments, >= 45°) into native
   * `DrawingArc` primitives while leaving straight polygons (rectangles, hexagons, octagons) and
   * oblique ellipses untouched.
   */
  public static function consolidateCircularArcs(lines:Array<DrawingLine>, arcs:Array<DrawingArc>):Array<DrawingLine> {
    if (lines.length < 6) return lines;
    final groups = Map<String, {style:String, faceName:Null<String>, indices:Array<Int>}>();
    for (idx in 0...lines.length) {
      final line = lines[idx];
      if (line.style != "visible" && line.style != "hidden" && line.style != "section") continue;
      final key = line.style + "|" + (line.faceName ?? "");
      var group = groups.get(key);
      if (group == null) {
        group = {style: line.style, faceName: line.faceName, indices: []};
        groups.set(key, group);
      }
      group.indices.push(idx);
    }

    final consumed = Map<Int, Bool>();

    for (group in groups) {
      if (group.indices.length < 6) continue;
      final coords:Array<{x:Float, y:Float}> = [];
      final vertIds = Map<String, Int>();
      final adj:Array<Array<Int>> = [];
      final edges:Array<{u:Int, v:Int, lineIndices:Array<Int>}> = [];
      final edgeUsed:Array<Bool> = [];
      final edgeMap = Map<String, Int>();

      function internVert(x:Float, y:Float):Int {
        final k = '${Math.fround(x * 1000.0)},${Math.fround(y * 1000.0)}';
        final existing = vertIds.get(k);
        if (existing != null) return existing;
        final id = coords.length;
        coords.push({x: x, y: y});
        adj.push([]);
        vertIds.set(k, id);
        return id;
      }

      for (lineIdx in group.indices) {
        final l = lines[lineIdx];
        final u = internVert(l.x1, l.y1);
        final v = internVert(l.x2, l.y2);
        if (u == v) continue;
        final ek = u < v ? '$u:$v' : '$v:$u';
        final existing = edgeMap.get(ek);
        if (existing != null) {
          edges[existing].lineIndices.push(lineIdx);
        } else {
          final eid = edges.length;
          edges.push({u: u, v: v, lineIndices: [lineIdx]});
          edgeUsed.push(false);
          edgeMap.set(ek, eid);
          adj[u].push(eid);
          adj[v].push(eid);
        }
      }

      function markConsumed(edgeIds:Array<Int>, startIdx:Int, endIdx:Int):Void {
        for (i in startIdx...endIdx + 1) {
          for (li in edges[edgeIds[i]].lineIndices) consumed.set(li, true);
        }
      }

      function pushArc(cx:Float, cy:Float, r:Float, startDeg:Float, sweepDeg:Float):Void {
        final fn = group.faceName;
        if (fn != null) {
          arcs.push({
            cx: cx,
            cy: cy,
            radius: r,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: group.style,
            faceName: fn
          });
        } else {
          arcs.push({
            cx: cx,
            cy: cy,
            radius: r,
            startDeg: startDeg,
            sweepDeg: sweepDeg,
            style: group.style
          });
        }
      }

      function processChain(verts:Array<Int>, chainEdges:Array<Int>, closed:Bool):Void {
        final segCount = chainEdges.length;
        if (segCount < 6) return;
        if (closed && segCount >= 10) {
          final closedFit = fitClosedCircle(verts, coords);
          if (closedFit != null) {
            markConsumed(chainEdges, 0, segCount - 1);
            pushArc(closedFit.cx, closedFit.cy, closedFit.r, 0.0, 360.0);
            return;
          }
          // Mixed closed loop (e.g. rounded rectangle): rotate seam onto the longest edge before open-arc scan.
          var bestEdge = 0;
          var bestLen = -1.0;
          for (i in 0...segCount) {
            final a = coords[verts[i]];
            final b = coords[verts[i + 1]];
            final len = Math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
            if (len > bestLen) {
              bestLen = len;
              bestEdge = i;
            }
          }
          if (bestEdge > 0) {
            final rotVerts:Array<Int> = [];
            final rotEdges:Array<Int> = [];
            for (i in 0...segCount) {
              rotVerts.push(verts[(bestEdge + i) % segCount]);
              rotEdges.push(chainEdges[(bestEdge + i) % segCount]);
            }
            rotVerts.push(rotVerts[0]);
            processOpenChain(rotVerts, rotEdges, coords, markConsumed, pushArc);
            return;
          }
        }
        processOpenChain(verts, chainEdges, coords, markConsumed, pushArc);
      }

      function traceFrom(startV:Int, firstEdge:Int):Void {
        final verts:Array<Int> = [startV];
        final chainEdges:Array<Int> = [];
        var curV = startV;
        var curE = firstEdge;
        while (true) {
          edgeUsed[curE] = true;
          chainEdges.push(curE);
          final nextV = edges[curE].u == curV ? edges[curE].v : edges[curE].u;
          verts.push(nextV);
          if (nextV == startV) {
            processChain(verts, chainEdges, true);
            return;
          }
          if (adj[nextV].length != 2) {
            processChain(verts, chainEdges, false);
            return;
          }
          final n0 = adj[nextV][0];
          final n1 = adj[nextV][1];
          final nextE = n0 == curE ? n1 : n0;
          if (edgeUsed[nextE]) {
            processChain(verts, chainEdges, false);
            return;
          }
          curV = nextV;
          curE = nextE;
        }
      }

      // First extract all chains anchored at non-degree-2 vertices (endpoints / junctions).
      for (v in 0...adj.length) {
        if (adj[v].length == 2) continue;
        for (eid in adj[v]) {
          if (!edgeUsed[eid]) traceFrom(v, eid);
        }
      }
      // Then extract pure degree-2 closed loops.
      for (eid in 0...edges.length) {
        if (!edgeUsed[eid]) traceFrom(edges[eid].u, eid);
      }
    }

    if (consumed.keys().hasNext() == false) return lines;
    final remaining:Array<DrawingLine> = [];
    for (idx in 0...lines.length) {
      if (!consumed.exists(idx)) remaining.push(lines[idx]);
    }
    return remaining;
  }

  static function fitKasaCircle(pts:Array<{x:Float, y:Float}>):Null<{cx:Float, cy:Float, r:Float}> {
    final n = pts.length;
    if (n < 3) return null;
    var mx = 0.0, my = 0.0;
    for (p in pts) {
      mx += p.x;
      my += p.y;
    }
    mx /= n;
    my /= n;
    var suu = 0.0, svv = 0.0, suv = 0.0, suw = 0.0, svw = 0.0;
    for (p in pts) {
      final u = p.x - mx, v = p.y - my;
      final w = u * u + v * v;
      suu += u * u;
      svv += v * v;
      suv += u * v;
      suw += u * w;
      svw += v * w;
    }
    suw *= 0.5;
    svw *= 0.5;
    final det = suu * svv - suv * suv;
    if (!Math.isFinite(det) || Math.abs(det) < 1e-12) return null;
    final uc = (suw * svv - svw * suv) / det;
    final vc = (suu * svw - suv * suw) / det;
    final cx = mx + uc, cy = my + vc;
    var sumR = 0.0;
    for (p in pts) {
      sumR += Math.sqrt((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy));
    }
    final r = sumR / n;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(r) || r < 0.5 || r > 1e6) return null;
    return {cx: cx, cy: cy, r: r};
  }

  static function circumcircle2d(a:{x:Float, y:Float}, b:{x:Float, y:Float},
      c:{x:Float, y:Float}):Null<{
        cx:Float,
        cy:Float,
        r:Float
      }> {
    final d = 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    if (Math.abs(d) < 1e-9) return null;
    final a2 = a.x * a.x + a.y * a.y;
    final b2 = b.x * b.x + b.y * b.y;
    final c2 = c.x * c.x + c.y * c.y;
    final ux = (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d;
    final uy = (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d;
    final r = Math.sqrt((a.x - ux) * (a.x - ux) + (a.y - uy) * (a.y - uy));
    if (!Math.isFinite(ux) || !Math.isFinite(uy) || !Math.isFinite(r) || r < 0.5 || r > 1e6) return null;
    return {cx: ux, cy: uy, r: r};
  }

  static function normRad(rad:Float):Float {
    var a = rad;
    while (a <= -Math.PI) a += 2.0 * Math.PI;
    while (a > Math.PI) a -= 2.0 * Math.PI;
    return a;
  }

  static function fitClosedCircle(verts:Array<Int>,
      coords:Array<{x:Float, y:Float}>):Null<{cx:Float, cy:Float, r:Float}> {
    final n = verts.length - 1;
    if (n < 10) return null;
    final pts = [for (i in 0...n) coords[verts[i]]];
    final fit = fitKasaCircle(pts);
    if (fit == null) return null;
    final tol = Math.max(0.05, fit.r * 0.015);
    var rMin = Math.POSITIVE_INFINITY, rMax = 0.0;
    for (p in pts) {
      final d = Math.sqrt((p.x - fit.cx) * (p.x - fit.cx) + (p.y - fit.cy) * (p.y - fit.cy));
      if (Math.abs(d - fit.r) > tol) return null;
      if (d < rMin) rMin = d;
      if (d > rMax) rMax = d;
    }
    if (rMin <= 1e-6 || rMax / rMin >= 1.03) return null;

    // Verify monotonic angular progression covering 360°, bounded chord steps, and uniform curvature.
    final maxStepRad = 42.0 * Math.PI / 180.0;
    var sign = 0.0;
    var totalRad = 0.0;
    var minLocalR = Math.POSITIVE_INFINITY, maxLocalR = 0.0;
    var localSamples = 0;
    for (i in 0...n) {
      final p0 = pts[i], p1 = pts[(i + 1) % n];
      final chord = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
      if (chord > fit.r * 0.75) return null;
      final a0 = Math.atan2(p0.y - fit.cy, p0.x - fit.cx);
      final a1 = Math.atan2(p1.y - fit.cy, p1.x - fit.cx);
      final da = normRad(a1 - a0);
      if (Math.abs(da) < 1e-5 || Math.abs(da) > maxStepRad) return null;
      if (sign == 0.0) sign = da > 0.0 ? 1.0 : -1.0;
      else if (da * sign <= 0.0) return null;
      totalRad += da;

      final pPrev = pts[(i + n - 1) % n];
      final cPrev = Math.sqrt((p0.x - pPrev.x) * (p0.x - pPrev.x) + (p0.y - pPrev.y) * (p0.y - pPrev.y));
      if (cPrev >= fit.r * 0.05 && chord >= fit.r * 0.05) {
        final cc = circumcircle2d(pPrev, p0, p1);
        if (cc != null) {
          if (cc.r < minLocalR) minLocalR = cc.r;
          if (cc.r > maxLocalR) maxLocalR = cc.r;
          localSamples++;
        }
      }
    }
    final totalDeg = Math.abs(totalRad) * 180.0 / Math.PI;
    if (Math.abs(totalDeg - 360.0) > 1.0) return null;
    if (localSamples >= 3 && (minLocalR <= 1e-6 || maxLocalR / minLocalR >= 1.10)) return null;
    return fit;
  }

  static function processOpenChain(verts:Array<Int>, chainEdges:Array<Int>, coords:Array<{x:Float, y:Float}>,
      markConsumed:(Array<Int>, Int, Int) -> Void, pushArc:(Float, Float, Float, Float, Float) -> Void):Void {
    final segCount = chainEdges.length;
    if (segCount < 6) return;
    final minTurnRad = 0.5 * Math.PI / 180.0;
    final maxTurnRad = 42.0 * Math.PI / 180.0;

    // Classify each interior vertex i in [1 .. segCount - 1] by its local circumcircle & turn angle.
    final info:Array<Null<{cx:Float, cy:Float, r:Float, turn:Float}>> = [for (_ in 0...segCount) null];
    for (i in 1...segCount) {
      final a = coords[verts[i - 1]], b = coords[verts[i]], c = coords[verts[i + 1]];
      final d0x = b.x - a.x, d0y = b.y - a.y;
      final d1x = c.x - b.x, d1y = c.y - b.y;
      final l0 = Math.sqrt(d0x * d0x + d0y * d0y);
      final l1 = Math.sqrt(d1x * d1x + d1y * d1y);
      if (l0 < 1e-4 || l1 < 1e-4) continue;
      final turn = Math.atan2(d0x * d1y - d0y * d1x, d0x * d1x + d0y * d1y);
      if (Math.abs(turn) < minTurnRad || Math.abs(turn) > maxTurnRad) continue;
      final cc = circumcircle2d(a, b, c);
      if (cc == null || l0 > cc.r * 0.75 || l1 > cc.r * 0.75) continue;
      info[i] = {cx: cc.cx, cy: cc.cy, r: cc.r, turn: turn};
    }

    // Group maximal contiguous runs of interior vertices sharing a consistent circumcircle & turning sign.
    var i = 1;
    while (i < segCount) {
      final first = info[i];
      if (first == null) {
        i++;
        continue;
      }
      final runStart = i;
      var runEnd = i;
      var refCx = first.cx, refCy = first.cy, refR = first.r;
      final refSign = first.turn > 0.0 ? 1.0 : -1.0;
      var count = 1;
      while (runEnd + 1 < segCount) {
        final next = info[runEnd + 1];
        if (next == null || next.turn * refSign <= 0.0) break;
        final tolC = Math.max(0.08, refR * 0.08);
        final distC = Math.sqrt((next.cx - refCx) * (next.cx - refCx) + (next.cy - refCy) * (next.cy - refCy));
        if (Math.abs(next.r - refR) > tolC || distC > tolC) break;
        runEnd++;
        count++;
        refCx = (refCx * (count - 1) + next.cx) / count;
        refCy = (refCy * (count - 1) + next.cy) / count;
        refR = (refR * (count - 1) + next.r) / count;
      }
      // Interior vertices [runStart..runEnd] span edges [runStart - 1 .. runEnd].
      final edgeStart = runStart - 1;
      final edgeEnd = runEnd;
      final runSegs = edgeEnd - edgeStart + 1;
      if (runSegs >= 6) {
        final pts = [for (vi in edgeStart...edgeEnd + 2) coords[verts[vi]]];
        final fit = fitKasaCircle(pts);
        if (fit != null) {
          final tol = Math.max(0.05, fit.r * 0.015);
          var ok = true;
          var rMin = Math.POSITIVE_INFINITY, rMax = 0.0;
          for (p in pts) {
            final d = Math.sqrt((p.x - fit.cx) * (p.x - fit.cx) + (p.y - fit.cy) * (p.y - fit.cy));
            if (Math.abs(d - fit.r) > tol) {
              ok = false;
              break;
            }
            if (d < rMin) rMin = d;
            if (d > rMax) rMax = d;
          }
          if (ok && rMin > 1e-6 && rMax / rMin < 1.03) {
            var totalRad = 0.0;
            var stepSign = 0.0;
            for (k in 0...runSegs) {
              final p0 = pts[k], p1 = pts[k + 1];
              final chord = Math.sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
              if (chord > fit.r * 0.75) {
                ok = false;
                break;
              }
              final a0 = Math.atan2(p0.y - fit.cy, p0.x - fit.cx);
              final a1 = Math.atan2(p1.y - fit.cy, p1.x - fit.cx);
              final da = normRad(a1 - a0);
              if (Math.abs(da) < 1e-5 || Math.abs(da) > maxTurnRad) {
                ok = false;
                break;
              }
              if (stepSign == 0.0) stepSign = da > 0.0 ? 1.0 : -1.0;
              else if (da * stepSign <= 0.0) {
                ok = false;
                break;
              }
              totalRad += da;
            }
            final sweepDeg = totalRad * 180.0 / Math.PI;
            final absSweep = Math.abs(sweepDeg);
            var minLocalR = Math.POSITIVE_INFINITY, maxLocalR = 0.0;
            for (vi in runStart...runEnd + 1) {
              final entry = info[vi];
              if (entry != null) {
                if (entry.r < minLocalR) minLocalR = entry.r;
                if (entry.r > maxLocalR) maxLocalR = entry.r;
              }
            }
            if (ok && absSweep >= 45.0 && absSweep < 359.0 && minLocalR > 1e-6 && maxLocalR / minLocalR < 1.10) {
              final startDeg = Math.atan2(pts[0].y - fit.cy, pts[0].x - fit.cx) * 180.0 / Math.PI;
              markConsumed(chainEdges, edgeStart, edgeEnd);
              pushArc(fit.cx, fit.cy, fit.r, startDeg, sweepDeg);
            }
          }
        }
      }
      i = runEnd + 1;
    }
  }
}
