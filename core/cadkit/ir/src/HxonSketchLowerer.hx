package cadkit.ir;

import cadkit.ir.FeatureGraphCurveOps.Vec3;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.LoweredPoint2D;
import cadkit.ir.FeatureGraphLowerer.LoweredProfile2D;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode;
import cadkit.ir.HxonLowererValues.HxonLoweredPath3D;
import std.document.Block;
import std.expression.Evaluator;
import std.schema.HxonPath;

/** Internal 2D sketch, profile, and unconstrained polygon/open-path lowering helpers for `FeatureGraphLowerer`. */
class HxonSketchLowerer {
  public static function lowerSketchBlock(eval:Evaluator, prefix:String,
      plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final profile = HxonLowererValues.resolveText(eval, '$prefix.profile', "");
    switch profile {
      case "rectangle":
        final w = HxonLowererValues.resolveOptNum(eval, '$prefix.width');
        final h = HxonLowererValues.resolveNum(eval, '$prefix.height', 1.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) return null;
        final hw = w * 0.5;
        final hh = h * 0.5;
        return {
          plane: plane,
          shapeKind: "rectangle",
          isRectangle: true,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [
            {x: -hw, y: -hh},
            {x: hw, y: -hh},
            {x: hw, y: hh},
            {x: -hw, y: hh}
          ],
          holes: []
        };
      case "circle":
        final r = HxonLowererValues.resolveOptNum(eval, '$prefix.width');
        if (r == null || !Math.isFinite(r) || r <= 0.0) return null;
        return {
          plane: plane,
          shapeKind: "circle",
          isRectangle: false,
          isCircle: true,
          width: r,
          height: r,
          radius: r,
          outer: [],
          holes: []
        };
      case "rounded-rectangle", "rounded_rect", "rounded_rectangle":
        final w = HxonLowererValues.resolveOptNum(eval, '$prefix.width');
        final h = HxonLowererValues.resolveNum(eval, '$prefix.height', 1.0);
        final r = HxonLowererValues.resolveNum(eval, '$prefix.radius', 0.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(r) || w <= 0.0 || h <= 0.0
          || r <= 0.0 || r * 2.0 >= Math.min(w, h)) {
          return null;
        }
        return {
          plane: plane,
          shapeKind: "rounded_rect",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: r,
          outer: [],
          holes: []
        };
      case "slot":
        final w = HxonLowererValues.resolveOptNum(eval, '$prefix.width');
        final h = HxonLowererValues.resolveNum(eval, '$prefix.height', 1.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || w < h) return null;
        if (Math.abs(w - h) <= 1e-9) {
          final r = h * 0.5;
          return {
            plane: plane,
            shapeKind: "circle",
            isRectangle: false,
            isCircle: true,
            width: r,
            height: r,
            radius: r,
            outer: [],
            holes: []
          };
        }
        return {
          plane: plane,
          shapeKind: "slot",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [],
          holes: []
        };
      default:
        return null;
    }
  }

  public static function lowerProfileBlock(eval:Evaluator, node:Block, prefixOf:Map<Block, String>,
      plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final outer:Array<LoweredPoint2D> = [];
    for (ch in node.children) {
      if (ch.kind != "vertex") return null;
      final vp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
      final u = HxonLowererValues.resolveOptNum(eval, '$vp.u');
      final v = HxonLowererValues.resolveOptNum(eval, '$vp.v');
      if (u == null || v == null || !Math.isFinite(u) || !Math.isFinite(v)) return null;
      outer.push({x: u, y: v});
    }
    if (!isValidSimpleLoop(outer)) return null;
    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: []
    };
  }

  public static function lowerUnconstrainedPolygonSketch(eval:Evaluator, node:Block, prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    if (HxonLowererValues.resolveBool(eval, '$prefix.open_path', false) || node.field("support") != null) return null;

    final ptsById = new Map<String, LoweredPoint2D>();
    final lineBlocks:Array<Block> = [];
    for (ch in node.children) {
      if (ch.kind == "point") {
        final pid = ch.id;
        if (pid == null) return null;
        final pp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        final px = HxonLowererValues.resolveOptNum(eval, '$pp.x');
        final py = HxonLowererValues.resolveOptNum(eval, '$pp.y');
        if (px == null || py == null || !Math.isFinite(px) || !Math.isFinite(py)) return null;
        ptsById.set(pid, {x: px, y: py});
      } else if (ch.kind == "line") {
        lineBlocks.push(ch);
      } else {
        // Any constraint, arc, circle, spline, conic, or projected edge requires DocumentHxon.
        return null;
      }
    }

    final adjacency = new Map<String, Array<String>>();
    var edgeCount = 0;
    for (l in lineBlocks) {
      final lp = prefixOf.get(l) ?? HxonPath.blockPath(l);
      if (HxonLowererValues.resolveBool(eval, '$lp.construction', false)) continue;
      final start = HxonLowererValues.resolveText(eval, '$lp.start', "");
      final end = HxonLowererValues.resolveText(eval, '$lp.end', "");
      if (start == "" || end == "" || !ptsById.exists(start) || !ptsById.exists(end) || start == end) return null;
      final aList = adjacency.get(start) ?? [];
      aList.push(end);
      adjacency.set(start, aList);
      final bList = adjacency.get(end) ?? [];
      bList.push(start);
      adjacency.set(end, bList);
      edgeCount++;
    }
    if (edgeCount < 3) return null;

    for (neighbors in adjacency) {
      if (neighbors.length != 2) return null;
    }

    final visited = new Map<String, Bool>();
    final loops:Array<Array<LoweredPoint2D>> = [];
    for (startId in adjacency.keys()) {
      if (visited.exists(startId)) continue;
      final loop:Array<LoweredPoint2D> = [];
      var prev = "";
      var curr = startId;
      while (true) {
        visited.set(curr, true);
        final pt = ptsById.get(curr);
        if (pt == null) return null;
        loop.push(pt);
        final nbrs = adjacency.get(curr);
        if (nbrs == null || nbrs.length != 2) return null;
        final next = (nbrs[0] == prev) ? nbrs[1] : nbrs[0];
        if (next == startId) break;
        if (visited.exists(next)) return null;
        prev = curr;
        curr = next;
      }
      if (!isValidSimpleLoop(loop)) return null;
      loops.push(loop);
    }
    if (loops.length == 0) return null;

    var outerIdx = 0;
    var maxArea = Math.abs(FeatureGraphProgram.signedArea2D(loops[0]));
    for (i in 1...loops.length) {
      final a = Math.abs(FeatureGraphProgram.signedArea2D(loops[i]));
      if (a > maxArea) {
        maxArea = a;
        outerIdx = i;
      }
    }
    final outer = FeatureGraphProgram.normalizeLoopWinding(loops[outerIdx], true);
    final holes:Array<Array<LoweredPoint2D>> = [];
    for (i in 0...loops.length) {
      if (i == outerIdx) continue;
      final candidate = loops[i];
      for (pt in candidate) {
        if (!pointInsideLoop2D(pt.x, pt.y, outer)) return null;
      }
      holes.push(FeatureGraphProgram.normalizeLoopWinding(candidate, false));
    }

    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: holes
    };
  }

  public static function resolveProfileOuterPoints(prof:LoweredProfile2D):Array<LoweredPoint2D> {
    if (prof.outer.length >= 3) return prof.outer;
    return switch prof.shapeKind {
      case "rounded_rect":
        [for (pt in FeatureGraphProgram.tessellateRoundedRect(prof.width, prof.height, prof.radius)) {
          x: pt.x,
          y: pt.y
        }];
      case "slot":
        [for (pt in FeatureGraphProgram.tessellateSlot(prof.width, prof.height)) {x: pt.x, y: pt.y}];
      case "circle":
        [for (pt in FeatureGraphProgram.tessellateCircle(prof.width)) {x: pt.x, y: pt.y}];
      default:
        [];
    };
  }

  /** Lower an unconstrained `constrained` sketch with `open_path = true` (lines + optional arcs) to 3D waypoints. */
  public static function lowerUnconstrainedOpenPathSketch(eval:Evaluator, node:Block,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<HxonLoweredPath3D> {
    if (node.field("support") != null) return null;

    final ptsById = new Map<String, LoweredPoint2D>();
    final segs:Array<{
      startId:String,
      endId:String,
      isArc:Bool,
      centerId:String,
      clockwise:Bool
    }> = [];
    for (ch in node.children) {
      if (ch.kind == "point") {
        final pid = ch.id;
        if (pid == null) return null;
        final pp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        final px = HxonLowererValues.resolveOptNum(eval, '$pp.x');
        final py = HxonLowererValues.resolveOptNum(eval, '$pp.y');
        if (px == null || py == null || !Math.isFinite(px) || !Math.isFinite(py)) return null;
        ptsById.set(pid, {x: px, y: py});
      } else if (ch.kind == "line") {
        final lp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        if (HxonLowererValues.resolveBool(eval, '$lp.construction', false)) continue;
        final start = HxonLowererValues.resolveText(eval, '$lp.start', "");
        final end = HxonLowererValues.resolveText(eval, '$lp.end', "");
        if (start == "" || end == "" || start == end) return null;
        segs.push({startId: start, endId: end, isArc: false, centerId: "", clockwise: false});
      } else if (ch.kind == "arc") {
        final ap = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        if (HxonLowererValues.resolveBool(eval, '$ap.construction', false)) continue;
        final start = HxonLowererValues.resolveText(eval, '$ap.start', "");
        final end = HxonLowererValues.resolveText(eval, '$ap.end', "");
        final center = HxonLowererValues.resolveText(eval, '$ap.center', "");
        final cw = HxonLowererValues.resolveBool(eval, '$ap.clockwise', false);
        if (start == "" || end == "" || center == "" || start == end) return null;
        segs.push({startId: start, endId: end, isArc: true, centerId: center, clockwise: cw});
      } else {
        // Any solver constraint, spline, conic, ellipse, or projected edge falls back cleanly to DocumentHxon.
        return null;
      }
    }
    if (segs.length == 0) return null;

    final adj = new Map<String, Array<{segIdx:Int, otherId:String, reversed:Bool}>>();
    for (idx in 0...segs.length) {
      final s = segs[idx];
      if (!ptsById.exists(s.startId) || !ptsById.exists(s.endId)) return null;
      if (s.isArc && !ptsById.exists(s.centerId)) return null;
      final a = adj.get(s.startId) ?? [];
      a.push({segIdx: idx, otherId: s.endId, reversed: false});
      adj.set(s.startId, a);
      final b = adj.get(s.endId) ?? [];
      b.push({segIdx: idx, otherId: s.startId, reversed: true});
      adj.set(s.endId, b);
    }

    var startVertex:Null<String> = null;
    var endpointCount = 0;
    for (vid => edges in adj) {
      if (edges.length == 1) {
        endpointCount++;
        if (startVertex == null) startVertex = vid;
      } else if (edges.length != 2) {
        return null;
      }
    }
    if (endpointCount != 2 || startVertex == null) return null;

    // Prefer the first segment's start vertex if it's an endpoint for deterministic traversal order.
    if ((adj.get(segs[0].startId)?.length ?? 0) == 1) startVertex = segs[0].startId;

    final orig:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
    final pxDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
    final pyDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};
    function toWorld(pt:LoweredPoint2D):Vec3 {
      return HxonLowererValues.add3(HxonLowererValues.add3(orig, FeatureGraphCurveOps.scale3(pxDir, pt.x)),
        FeatureGraphCurveOps.scale3(pyDir, pt.y));
    }

    final used = new Map<Int, Bool>();
    var usedCount = 0;
    final outPts2d:Array<LoweredPoint2D> = [];
    final outPts:Array<Vec3> = [];
    final firstPt = ptsById.get(startVertex);
    if (firstPt == null) return null;
    outPts2d.push(firstPt);
    outPts.push(toWorld(firstPt));

    var curr = startVertex;
    while (true) {
      final edges = adj.get(curr) ?? [];
      var picked:Null<{segIdx:Int, otherId:String, reversed:Bool}> = null;
      for (e in edges) {
        if (!used.exists(e.segIdx)) {
          picked = e;
          break;
        }
      }
      if (picked == null) break;
      used.set(picked.segIdx, true);
      usedCount++;
      final s = segs[picked.segIdx];
      final endPt = ptsById.get(picked.otherId);
      if (endPt == null) return null;
      if (s.isArc) {
        final startPt = ptsById.get(curr);
        final centerPt = ptsById.get(s.centerId);
        if (startPt == null || centerPt == null) return null;
        final r0 = Math.sqrt((startPt.x - centerPt.x) * (startPt.x - centerPt.x)
          + (startPt.y - centerPt.y) * (startPt.y - centerPt.y));
        final r1 = Math.sqrt((endPt.x - centerPt.x) * (endPt.x - centerPt.x)
          + (endPt.y - centerPt.y) * (endPt.y - centerPt.y));
        if (r0 <= 1e-9 || Math.abs(r0 - r1) > 1e-4) return null;
        final a0 = Math.atan2(startPt.y - centerPt.y, startPt.x - centerPt.x);
        final a1 = Math.atan2(endPt.y - centerPt.y, endPt.x - centerPt.x);
        final effectiveCw = picked.reversed ? !s.clockwise : s.clockwise;
        var sweep = a1 - a0;
        if (effectiveCw) {
          while (sweep >= 0.0) sweep -= 2.0 * Math.PI;
        } else {
          while (sweep <= 0.0) sweep += 2.0 * Math.PI;
        }
        var steps = Math.ceil((Math.abs(sweep) / (2.0 * Math.PI)) * FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS);
        if (steps < 4) steps = 4;
        if (steps > 128) steps = 128;
        for (k in 1...(steps + 1)) {
          final ang = a0 + sweep * (k / steps);
          final p2d:LoweredPoint2D = {x: centerPt.x + r0 * Math.cos(ang), y: centerPt.y + r0 * Math.sin(ang)};
          outPts2d.push(p2d);
          outPts.push(toWorld(p2d));
        }
      } else {
        outPts2d.push(endPt);
        outPts.push(toWorld(endPt));
      }
      curr = picked.otherId;
    }

    if (usedCount != segs.length || outPts.length < 2
      || outPts.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return null;
    }
    return {plane: plane, points2d: outPts2d, points: outPts, closed: false};
  }

  /** Validate that a 2D loop has `>= 3` non-degenerate edges and non-zero area. */
  public static function isValidSimpleLoop(pts:Array<LoweredPoint2D>):Bool {
    if (pts.length < 3) return false;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx * dx + dy * dy <= 1e-18) return false;
    }
    return Math.abs(FeatureGraphProgram.signedArea2D(pts)) > 1e-12;
  }

  static function pointInsideLoop2D(px:Float, py:Float, loop:Array<LoweredPoint2D>):Bool {
    var inside = false;
    final n = loop.length;
    var j = n - 1;
    for (i in 0...n) {
      final xi = loop[i].x;
      final yi = loop[i].y;
      final xj = loop[j].x;
      final yj = loop[j].y;
      if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi)) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }
}
