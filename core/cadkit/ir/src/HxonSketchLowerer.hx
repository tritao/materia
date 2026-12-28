package cadkit.ir;

import cadkit.ir.FeatureGraphCurveOps.Vec3;
import cadkit.ir.FeatureGraphLowerer.LoweredPlane3D;
import cadkit.ir.FeatureGraphLowerer.LoweredPoint2D;
import cadkit.ir.FeatureGraphLowerer.LoweredProfile2D;
import cadkit.ir.FeatureGraphLowerer.LoweredProfileNames;
import cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode;
import cadkit.ir.HxonLowererValues.HxonLoweredPath3D;
import std.document.Block;
import std.expression.Evaluator;
import std.schema.HxonPath;

/** Internal 2D sketch, profile, and unconstrained polygon/open-path lowering helpers for `FeatureGraphLowerer`. */
class HxonSketchLowerer {
  public static function lowerSketchBlock(eval:Evaluator, node:Block, prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final outerPrim = resolveSketchNodePrimitive(eval, node, prefix, false);
    if (outerPrim == null) return null;

    final holes:Array<Array<LoweredPoint2D>> = [];
    final holeCurves:Array<Array<String>> = [];
    for (ch in node.children) {
      if (ch.kind != "cutout") return null;
      final cp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
      if (!HxonLowererValues.resolveBool(eval, '$cp.active', true)) continue;
      final cutPrim = resolveSketchNodePrimitive(eval, ch, cp, true);
      if (cutPrim == null) return null;
      final cutPts = [
        for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(cutPrim,
          FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
          {x: pt.x, y: pt.y}
      ];
      if (!isValidSimpleLoop(cutPts)) return null;
      holes.push(FeatureGraphProgram.normalizeLoopWinding(cutPts, false));
      holeCurves.push(LoweredProfileNames.reversed(primitiveCurves(cutPrim, cutPts.length, false)));
    }
    final profile = lowerPrimitive(outerPrim, holes, plane);
    final outline = [
      for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(outerPrim,
        FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
        {x: pt.x, y: pt.y}
    ];
    final plainRectangle = holes.length == 0 && profile.isRectangle && node.field("width") != null
      && !["length", "diameter", "x1", "y1", "x2", "y2"].any(name -> node.field(name) != null)
      && !HxonLowererValues.resolveBool(eval, '$prefix.center_to_center', false);
    final curves = primitiveCurves(outerPrim, outline.length, plainRectangle);
    // The document draws an ellipse as one, which a loop of points cannot be.
    final exact = curves.length > 0 && !holeCurves.any(hole -> hole.length == 0);
    final names = exact ? LoweredProfileNames.of(node.id, "face", outline, curves, holeCurves) : null;
    return {
      plane: profile.plane,
      shapeKind: profile.shapeKind,
      isRectangle: profile.isRectangle,
      isCircle: profile.isCircle,
      width: profile.width,
      height: profile.height,
      radius: profile.radius,
      outer: profile.outer,
      holes: profile.holes,
      outerEdgeIds: profile.outerEdgeIds,
      names: names
    };
  }

  /** The curve each of the `count` edges of a tessellated primitive lies on, as `Sketch` names it. Empty for an ellipse. */
  static function primitiveCurves(prim:PartFeatureSemantics.ResolvedSketchPrimitive2D, count:Int,
      plainRectangle:Bool):Array<String> {
    /** Sides of `count` edges in all: each an arc, given first, then the line after it. */
    function rounded(sides:Array<{arc:String, line:String}>):Array<String> {
      final perSide = Math.floor(count / sides.length);
      final curves:Array<String> = [];
      for (side in sides) {
        for (_ in 1...perSide) curves.push(side.arc);
        curves.push(side.line);
      }
      return curves;
    }
    return switch prim {
      case PrimRect(_, _, _, _, _) if (!plainRectangle): ["rect.bottom", "rect.right", "rect.top", "rect.left"];
      case PrimRect(_, _, _, _, _), PrimPolygon(_): [for (k in 0...count) 'seg.$k'];
      case PrimCircle(_, _, _): [for (_ in 0...count) "circle"];
      case PrimSlot(slot) if (slot.isCircle || slot.overallLength - slot.width <= 1e-9):
        [for (_ in 0...count) "circle"];
      case PrimSlot(_):
        rounded([{arc: "slot.right", line: "slot.top"}, {arc: "slot.left", line: "slot.bottom"}]);
      case PrimRoundedRect(_, _, _, _, _, _):
        rounded([
          {arc: "rounded.corner-br", line: "rounded.right"},
          {arc: "rounded.corner-tr", line: "rounded.top"},
          {arc: "rounded.corner-tl", line: "rounded.left"},
          {arc: "rounded.corner-bl", line: "rounded.bottom"}
        ]);
      case PrimEllipse(_): [];
    };
  }

  static function lowerPrimitive(outerPrim:PartFeatureSemantics.ResolvedSketchPrimitive2D,
      holes:Array<Array<LoweredPoint2D>>, plane:LoweredPlane3D):LoweredProfile2D {
    final edgeIds = PartFeatureSemantics.primitiveEdgeIds(outerPrim);
    final hasHoles = holes.length > 0;
    return switch outerPrim {
      case PrimRect(cx, cy, w, h, angleRad):
        final isAligned = Math.abs(cx) <= 1e-12 && Math.abs(cy) <= 1e-12 && Math.abs(angleRad) <= 1e-12;
        final pts = [for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(outerPrim)) {x: pt.x, y: pt.y}];
        {
          plane: plane,
          shapeKind: isAligned && !hasHoles ? "rectangle" : "",
          isRectangle: isAligned && !hasHoles,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: pts,
          holes: holes,
          outerEdgeIds: edgeIds
        };
      case PrimCircle(cx, cy, r):
        final isCentered = Math.abs(cx) <= 1e-12 && Math.abs(cy) <= 1e-12;
        if (isCentered && !hasHoles) {
          {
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
        } else {
          final pts = [
            for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(outerPrim,
              FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
              {x: pt.x, y: pt.y}
          ];
          {
            plane: plane,
            shapeKind: "",
            isRectangle: false,
            isCircle: false,
            width: r,
            height: r,
            radius: r,
            outer: pts,
            holes: holes
          };
        }
      case PrimRoundedRect(cx, cy, w, h, r, angleRad):
        final isAligned = Math.abs(cx) <= 1e-12 && Math.abs(cy) <= 1e-12 && Math.abs(angleRad) <= 1e-12;
        if (isAligned && !hasHoles) {
          {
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
        } else {
          final pts = [
            for (pt in PartFeatureSemantics.tessellateSketchPrimitive2D(outerPrim,
              FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
              {x: pt.x, y: pt.y}
          ];
          {
            plane: plane,
            shapeKind: "",
            isRectangle: false,
            isCircle: false,
            width: w,
            height: h,
            radius: r,
            outer: pts,
            holes: holes
          };
        }
      case PrimSlot(slot):
        final isAligned = Math.abs(slot.cx) <= 1e-12 && Math.abs(slot.cy) <= 1e-12
          && Math.abs(slot.angleRad) <= 1e-12;
        if (isAligned && !hasHoles && slot.isCircle) {
          final r = slot.width * 0.5;
          {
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
        } else if (isAligned && !hasHoles) {
          {
            plane: plane,
            shapeKind: "slot",
            isRectangle: false,
            isCircle: false,
            width: slot.overallLength,
            height: slot.width,
            radius: 0.0,
            outer: [],
            holes: []
          };
        } else {
          final pts = [
            for (pt in PartFeatureSemantics.tessellateSlot2D(slot, FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
              {x: pt.x, y: pt.y}
          ];
          {
            plane: plane,
            shapeKind: "",
            isRectangle: false,
            isCircle: false,
            width: slot.overallLength,
            height: slot.width,
            radius: slot.width * 0.5,
            outer: pts,
            holes: holes
          };
        }
      case PrimPolygon(poly):
        final pts = [for (pt in PartFeatureSemantics.polygonVertices2D(poly)) {x: pt.x, y: pt.y}];
        {
          plane: plane,
          shapeKind: "",
          isRectangle: false,
          isCircle: false,
          width: poly.circumradius * 2.0,
          height: poly.circumradius * 2.0,
          radius: poly.circumradius,
          outer: pts,
          holes: holes,
          outerEdgeIds: edgeIds
        };
      case PrimEllipse(ell):
        final pts = [
          for (pt in PartFeatureSemantics.tessellateEllipse2D(ell, FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS))
            {x: pt.x, y: pt.y}
        ];
        {
          plane: plane,
          shapeKind: "",
          isRectangle: false,
          isCircle: false,
          width: ell.rx * 2.0,
          height: ell.ry * 2.0,
          radius: Math.max(ell.rx, ell.ry),
          outer: pts,
          holes: holes
        };
    };
  }

  static function resolveSketchNodePrimitive(eval:Evaluator, node:Block, prefix:String,
      useLocalXY:Bool):Null<PartFeatureSemantics.ResolvedSketchPrimitive2D> {
    final profile = HxonLowererValues.resolveText(eval, '$prefix.profile', "");
    final cx = useLocalXY ? HxonLowererValues.resolveNum(eval, '$prefix.x', 0.0) : 0.0;
    final cy = useLocalXY ? HxonLowererValues.resolveNum(eval, '$prefix.y', 0.0) : 0.0;
    final widthOpt = node.field("width") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.width') : null;
    final heightOpt = node.field("height") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.height') : null;
    final lengthOpt = node.field("length") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.length') : null;
    final radiusOpt = node.field("radius") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius') : null;
    final diaOpt = node.field("diameter") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.diameter') : null;
    final x1Opt = node.field("x1") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.x1') : null;
    final y1Opt = node.field("y1") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.y1') : null;
    final x2Opt = node.field("x2") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.x2') : null;
    final y2Opt = node.field("y2") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.y2') : null;
    final c2c = HxonLowererValues.resolveBool(eval, '$prefix.center_to_center', false);
    final sidesOpt = node.field("sides") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.sides') : null;
    final afOpt = node.field("across_flats") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.across_flats')
      : null;
    final inscribedOpt:Null<Bool> = node.field("inscribed") != null
      ? HxonLowererValues.resolveBool(eval, '$prefix.inscribed', false)
      : null;
    final circumscribedOpt:Null<Bool> = node.field("circumscribed") != null
      ? HxonLowererValues.resolveBool(eval, '$prefix.circumscribed', true)
      : null;
    final rxOpt = node.field("rx") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.rx') : null;
    final ryOpt = node.field("ry") != null ? HxonLowererValues.resolveOptNum(eval, '$prefix.ry') : null;
    final majOpt = node.field("major_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.major_radius')
      : null;
    final minOpt = node.field("minor_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.minor_radius')
      : null;
    final angleDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.angle', 0.0);

    // Reject fields that were authored but failed expression resolution.
    if ((node.field("width") != null && widthOpt == null)
      || (node.field("height") != null && heightOpt == null)
      || (node.field("length") != null && lengthOpt == null)
      || (node.field("radius") != null && radiusOpt == null)
      || (node.field("diameter") != null && diaOpt == null)
      || (node.field("x1") != null && x1Opt == null)
      || (node.field("y1") != null && y1Opt == null)
      || (node.field("x2") != null && x2Opt == null)
      || (node.field("y2") != null && y2Opt == null)
      || (node.field("sides") != null && sidesOpt == null)
      || (node.field("across_flats") != null && afOpt == null)
      || (node.field("rx") != null && rxOpt == null)
      || (node.field("ry") != null && ryOpt == null)
      || (node.field("major_radius") != null && majOpt == null)
      || (node.field("minor_radius") != null && minOpt == null)) {
      return null;
    }

    return switch PartFeatureSemantics.resolveSketchPrimitive({
      profile: profile,
      cx: cx,
      cy: cy,
      width: widthOpt,
      height: heightOpt,
      length: lengthOpt,
      radius: radiusOpt,
      diameter: diaOpt,
      x1: x1Opt,
      y1: y1Opt,
      x2: x2Opt,
      y2: y2Opt,
      centerToCenter: c2c,
      sides: sidesOpt,
      acrossFlats: afOpt,
      inscribed: inscribedOpt,
      circumscribed: circumscribedOpt,
      rx: rxOpt,
      ry: ryOpt,
      majorRadius: majOpt,
      minorRadius: minOpt,
      angleDeg: angleDeg
    }) {
      case Ok(prim): prim;
      case Err(_): null;
    };
  }

  public static function lowerProfileBlock(eval:Evaluator, node:Block, prefixOf:Map<Block, String>,
      plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final outer:Array<LoweredPoint2D> = [];
    final curveIds:Array<String> = [];
    for (ch in node.children) {
      if (ch.kind != "vertex") return null;
      final vp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
      final u = HxonLowererValues.resolveOptNum(eval, '$vp.u');
      final v = HxonLowererValues.resolveOptNum(eval, '$vp.v');
      if (u == null || v == null || !Math.isFinite(u) || !Math.isFinite(v)) return null;
      outer.push({x: u, y: v});
      final label = ch.labels.length > 0 ? ch.labels[0] : (ch.id ?? 'v${curveIds.length}');
      curveIds.push(HxonPath.slug(label));
    }
    if (!isValidSimpleLoop(outer)) return null;
    final ccwOuter = FeatureGraphProgram.normalizeLoopWinding(outer, true);
    final wasReversed = FeatureGraphProgram.signedArea2D(outer) < 0.0;
    final edgeIds = [for (curve in wasReversed ? LoweredProfileNames.reversed(curveIds) : curveIds) "sketch:" + curve];
    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: ccwOuter,
      holes: [],
      outerEdgeIds: edgeIds,
      names: LoweredProfileNames.of(node.id, LoweredProfileNames.regionOf(curveIds), ccwOuter,
        [for (curve in wasReversed ? LoweredProfileNames.reversed(curveIds) : curveIds) "e." + curve])
    };
  }

  public static function lowerUnconstrainedPolygonSketch(eval:Evaluator, node:Block, prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    if (HxonLowererValues.resolveBool(eval, '$prefix.open_path', false) || node.field("support") != null) return null;

    final ptsById = Map<String, LoweredPoint2D>();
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

    final adjacency = Map<String, Array<{other:String, edgeId:String}>>();
    var edgeCount = 0;
    for (l in lineBlocks) {
      final lp = prefixOf.get(l) ?? HxonPath.blockPath(l);
      if (HxonLowererValues.resolveBool(eval, '$lp.construction', false)) continue;
      final start = HxonLowererValues.resolveText(eval, '$lp.start', "");
      final end = HxonLowererValues.resolveText(eval, '$lp.end', "");
      if (start == "" || end == "" || !ptsById.exists(start) || !ptsById.exists(end) || start == end) return null;
      final eid = l.id != null ? 'sketch:${l.id}' : 'sketch:l$edgeCount';
      final aList = adjacency.get(start) ?? [];
      aList.push({other: end, edgeId: eid});
      adjacency.set(start, aList);
      final bList = adjacency.get(end) ?? [];
      bList.push({other: start, edgeId: eid});
      adjacency.set(end, bList);
      edgeCount++;
    }
    if (edgeCount < 3) return null;

    for (neighbors in adjacency) {
      if (neighbors.length != 2) return null;
    }

    final visited = Map<String, Bool>();
    final loops:Array<Array<LoweredPoint2D>> = [];
    final loopEdgeIds:Array<Array<String>> = [];
    for (startId in adjacency.keys()) {
      if (visited.exists(startId)) continue;
      final loop:Array<LoweredPoint2D> = [];
      final eids:Array<String> = [];
      var prev = "";
      var curr = startId;
      while (true) {
        visited.set(curr, true);
        final pt = ptsById.get(curr);
        if (pt == null) return null;
        loop.push(pt);
        final nbrs = adjacency.get(curr);
        if (nbrs == null || nbrs.length != 2) return null;
        final chosen = (nbrs[0].other == prev) ? nbrs[1] : nbrs[0];
        eids.push(chosen.edgeId);
        if (chosen.other == startId) break;
        if (visited.exists(chosen.other)) return null;
        prev = curr;
        curr = chosen.other;
      }
      if (!isValidSimpleLoop(loop)) return null;
      loops.push(loop);
      loopEdgeIds.push(eids);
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
    final rawOuter = loops[outerIdx];
    final rawOuterEids = loopEdgeIds[outerIdx];
    final outer = FeatureGraphProgram.normalizeLoopWinding(rawOuter, true);
    final outerEdgeIds = FeatureGraphProgram.signedArea2D(rawOuter) < 0.0
      ? LoweredProfileNames.reversed(rawOuterEids) : rawOuterEids;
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
      holes: holes,
      outerEdgeIds: outerEdgeIds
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

    final ptsById = Map<String, LoweredPoint2D>();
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

    final adj = Map<String, Array<{segIdx:Int, otherId:String, reversed:Bool}>>();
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

    final used = Map<Int, Bool>();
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
