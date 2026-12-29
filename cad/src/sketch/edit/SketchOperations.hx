package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchCurveSpec;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchJoin;
import materia.cad.sketch.SolvedSketch;

/**
  Editing what is already drawn: trim, extend and split. Each works from the solved geometry and is one
  undoable edit. A new end point is made where the cutting curve is and held on it (`pointOn`); the entity keeps its id, so its own
  constraints stay, and the point it no longer ends at is removed when nothing else uses it. A constraint that named a removed point
  goes with it.
 */
class SketchOperations {
  /** How near, in pixels, a click must be to a curve (or a line's end, to extend it). */
  public static inline final REACH_PIXELS:Float = 8.0;
  /** Parameters closer than this to an end of a curve count as the end (a curve that merely touches). */
  static inline final END:Float = 1e-6;

  // ---- Trim -----------------------------------------------------------------------------------------------

  /**
    Removes the part of the curve at (x, y) between the curves that cross it. A line or arc crossed on one side is shortened to the
    crossing; crossed on both sides it becomes two; crossed by nothing it is deleted. A circle crossed at two or more places becomes the
    arc that is left; crossed less it is deleted.
   */
  public static function trim(editor:SketchEditor, x:Float, y:Float, pixel:Float):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to trim");
    final solution:SolvedSketch = solved;
    final draft = editor.peek();
    final found = curveAt(draft, solution, x, y, pixel);
    if (found == null)
      return SketchActionResult.failure("click on a curve to trim");
    final target:Found = found;
    final maybeEntity = entityOf(draft, target.id);
    if (maybeEntity == null)
      return SketchActionResult.failure("click on a curve to trim");
    final entity:SketchEntity = maybeEntity;
    if (entity.kind == "spline")
      return SketchActionResult.failure("trimming a spline is not supported yet");
    final whole = entity.kind == "circle" || entity.kind == "ellipse";
    final cuts = cutsOf(draft, solution, target.id, whole);
    var lower:Null<Cut> = null;
    var upper:Null<Cut> = null;
    for (cut in cuts) {
      if (cut.t < target.t && (lower == null || cut.t > lower.t))
        lower = cut;
      if (cut.t > target.t && (upper == null || cut.t < upper.t))
        upper = cut;
    }
    if (whole) {
      if (cuts.length < 2)
        return editor.apply("Trim", function(d:ConstrainedSketch):Void deleteEntity(d, target.id));
      // Around the circle: the piece clicked lies between the cut before it and the cut after it, wrapping.
      final before = lower ?? cuts[cuts.length - 1];
      final after = upper ?? cuts[0];
      return editor.apply("Trim", function(d:ConstrainedSketch):Void {
        final w = SketchDraftWriter(d);
        final start = onCurve(w, after), end = onCurve(w, before);
        if (entity.kind == "ellipse") {
          final major = entity.second;
          if (major == null) throw "ellipse is missing major axis point";
          d.replaceEntity(SketchEntity.ellipseArc(target.id, entity.first, major, solution.radius(entity.id), start,
            end, {
              clockwise: false,
              construction: entity.construction
            }));
        } else {
          d.replaceEntity(SketchEntity.arc(target.id, entity.first, start, end, false, entity.construction));
        }
      });
    }
    final ends = endsOf(entity);
    final first = ends[0];
    final last = ends[1];
    final low = lower;
    final high = upper;
    if (low == null && high == null)
      return editor.apply("Trim", function(d:ConstrainedSketch):Void deleteEntity(d, target.id));
    if (low == null && high != null) {
      final cut = high;
      return editor.apply("Trim", function(d:ConstrainedSketch):Void {
        final p = onCurve(SketchDraftWriter(d), cut);
        d.replaceEntity(withEnds(entity, p, last));
        dropIfUnused(d, first);
      });
    }
    if (high == null && low != null) {
      final cut = low;
      return editor.apply("Trim", function(d:ConstrainedSketch):Void {
        final p = onCurve(SketchDraftWriter(d), cut);
        d.replaceEntity(withEnds(entity, first, p));
        dropIfUnused(d, last);
      });
    }
    if (low == null || high == null)
      return editor.apply("Trim", function(d:ConstrainedSketch):Void deleteEntity(d, target.id));
    final cutLow = low;
    final cutHigh = high;
    return editor.apply("Trim", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final pLow = onCurve(w, cutLow), pHigh = onCurve(w, cutHigh);
      d.replaceEntity(withEnds(entity, first, pLow));
      final second = withEnds(entity, pHigh, last);
      final id = w.fresh(entity.kind);
      d.addEntity(renamed(second, id));
      if (entity.kind == "arc" || entity.kind == "ellipseArc")
        w.equal(entity.id, id);
    });
  }

  // ---- Split ----------------------------------------------------------------------------------------------

  /** Divides the line or arc at the click into two, sharing a new point there (the halves stay collinear, or equal arcs of one centre). */
  public static function split(editor:SketchEditor, x:Float, y:Float, pixel:Float):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to split");
    final draft = editor.peek();
    final found = curveAt(draft, solved, x, y, pixel);
    final target = found;
    if (target == null)
      return SketchActionResult.failure("click on a line or arc to split");
    final maybeEntity = entityOf(draft, target.id);
    if (maybeEntity == null || maybeEntity.kind == "circle" || maybeEntity.kind == "ellipse"
      || maybeEntity.kind == "ellipseArc" || maybeEntity.kind == "spline") {
      return SketchActionResult.failure(maybeEntity == null
        ? "click on a line or arc to split" : "only a line or an arc can be split");
    }
    final entity:SketchEntity = maybeEntity;
    final first:String = entity.kind == "line" ? entity.first : entity.second ?? throw "arc missing start point";
    final last:String = (entity.kind == "line" ? entity.second : entity.third) ?? throw "entity missing end point";
    final hitX = target.x;
    final hitY = target.y;
    for (id in [first, last]) {
      final end = solved.viewPoint(id);
      if (Math.abs(end[0] - hitX) + Math.abs(end[1] - hitY) < 1e-9)
        return SketchActionResult.failure("split inside the curve, away from its endpoints");
    }
    return editor.apply("Split", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final middle = w.point(hitX, hitY);
      d.replaceEntity(withEnds(entity, first, middle));
      final id = w.fresh(entity.kind);
      d.addEntity(renamed(withEnds(entity, middle, last), id));
      if (entity.kind == "line")
        w.add(SketchConstraint.collinear(w.fresh("collinear"), entity.id, id));
      else
        w.equal(entity.id, id);
    });
  }

  // ---- Extend ---------------------------------------------------------------------------------------------

  /**
    Lengthens the end of the line or arc nearest the click to the first curve it would meet: a line carries straight on, an arc
    round its circle. Fails when there is nothing in the way.
   */
  public static function extend(editor:SketchEditor, x:Float, y:Float, pixel:Float):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to extend");
    final draft = editor.peek();
    var best:Null<EndPick> = null;
    final reach = REACH_PIXELS * pixel;
    for (entity in draft.viewEntities()) {
      if (entity.kind == "circle" || entity.kind == "ellipse" || entity.kind == "ellipseArc" || entity.kind == "spline")
        continue;
      final first:String = entity.kind == "line" ? entity.first : entity.second ?? throw "arc missing start point";
      final last:String = (entity.kind == "line" ? entity.second : entity.third) ?? throw "entity missing end point";
      for (side in [0, 1]) {
        final at = solved.viewPoint(side == 0 ? first : last);
        final distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
        if (distance <= reach && (best == null || distance < best.distance))
          best = EndPick(entity, side == 1, distance);
      }
    }
    final pick = best;
    if (pick == null)
      return SketchActionResult.failure("click near the end of a line or arc to extend it");
    final entity = pick.entity;
    final first:String = entity.kind == "line" ? entity.first : entity.second ?? throw "arc missing start point";
    final last:String = (entity.kind == "line" ? entity.second : entity.third) ?? throw "entity missing end point";
    final endId = pick.atEnd ? last : first;
    final otherId = pick.atEnd ? first : last;
    final end = solved.viewPoint(endId);
    final other = solved.viewPoint(otherId);
    // The curve the entity would follow, and what it meets beyond its end.
    final specs = [for (spec in SketchGeometry.specsOf(draft, solved)) if (spec.id != entity.id) spec];
    final reachAhead = extentOf(draft, solved) * 100 + 1e4;
    var carrier:SketchCurveSpec;
    if (entity.kind == "line") {
      final dx = end[0] - other[0];
      final dy = end[1] - other[1];
      final length = Math.sqrt(dx * dx + dy * dy);
      carrier = SketchCurveSpec.line("carrier", end[0], end[1], end[0] + dx / length * reachAhead,
        end[1] + dy / length * reachAhead);
    } else {
      final center = solved.viewPoint(entity.first);
      carrier = SketchCurveSpec.circle("carrier", center[0], center[1], solved.radius(entity.id));
    }
    specs.push(carrier);
    final geometry = SketchGeometry.fromSpecs(specs);
    var chosen:Null<Cut> = null;
    {
      defer geometry.close();
      final travel = if (entity.kind == "arc")(if (entity.clockwise == pick.atEnd) -1.0 else 1.0) else 1.0;
      final from = entity.kind == "arc" ? Math.atan2(end[1] - solved.viewPoint(entity.first)[1],
        end[0] - solved.viewPoint(entity.first)[0]) : 0.0;
      var ahead = Math.POSITIVE_INFINITY;
      for (hit in geometry.intersections()) {
        if (hit.overlap || (hit.first != "carrier" && hit.second != "carrier"))
          continue;
        final carriedT = hit.first == "carrier" ? hit.firstT : hit.secondT;
        final hitOther = hit.first == "carrier" ? hit.second : hit.first;
        var distance:Float;
        if (entity.kind == "line") {
          distance = carriedT * reachAhead;
        } else {
          final center = solved.viewPoint(entity.first);
          var turn = travel * (Math.atan2(hit.y - center[1], hit.x - center[0]) - from);
          while (turn < 0) turn += 2 * Math.PI;
          while (turn >= 2 * Math.PI) turn -= 2 * Math.PI;
          distance = turn;
        }
        // Where the entity already ends is not "beyond".
        if (distance > (entity.kind == "line" ? 1e-9 * reachAhead : 1e-9) && distance < ahead) {
          ahead = distance;
          chosen = Cut(0, hit.x, hit.y, hitOther);
        }
      }
    }
    final cut = chosen;
    if (cut == null)
      return SketchActionResult.failure("nothing in the way to extend to");
    final targetCut:Cut = cut;
    final atEnd = pick.atEnd;
    return editor.apply("Extend", function(d:ConstrainedSketch):Void {
      final p = onCurve(SketchDraftWriter(d), targetCut);
      d.replaceEntity(atEnd ? withEnds(entity, first, p) : withEnds(entity, p, last));
      dropIfUnused(d, endId);
    });
  }

  // ---- Fillet and chamfer ---------------------------------------------------------------------------------

  /**
    Rounds the corner nearest the click, where two lines meet at a point: both lines are cut back by the same distance, an arc tangent
    to both joins the cuts, and a radius dimension holds it. `radius` <= 0 takes a quarter of the shorter line. With `keepCorner`
    the old corner stays as a construction-style point held on both lines, so the lines can still be moved as a pair.
   */
  public static function fillet(editor:SketchEditor, x:Float, y:Float, pixel:Float, radius:Float = 0,
      keepCorner:Bool = false):SketchActionResult
    return corner(editor, x, y, pixel, radius, keepCorner, false);

  /** Cuts the corner nearest the click with a straight line, `distance` along each line from it (<= 0: a quarter of the shorter line). The old corner stays, held on both lines, and the two cuts are dimensioned from it. */
  public static function chamfer(editor:SketchEditor, x:Float, y:Float, pixel:Float,
      distance:Float = 0):SketchActionResult
    return corner(editor, x, y, pixel, distance, true, true);

  private static function corner(editor:SketchEditor, x:Float, y:Float, pixel:Float, size:Float, keepCorner:Bool,
      straight:Bool):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution");
    final draft = editor.peek();
    final name = straight ? "chamfer" : "fillet";
    final reach = REACH_PIXELS * pixel;
    var cornerId:Null<String> = null;
    var best = Math.POSITIVE_INFINITY;
    for (point in draft.viewPoints()) {
      final at = solved.viewPoint(point.id);
      final distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
      if (distance <= reach && distance < best) {
        best = distance;
        cornerId = point.id;
      }
    }
    if (cornerId == null)
      return SketchActionResult.failure("click on a corner to " + name);
    final pid:String = cornerId;
    final lines:Array<SketchEntity> = [];
    for (entity in draft.viewEntities()) {
      if (entity.pointIds().contains(pid))
        lines.push(entity);
    }
    if (lines.length != 2 || lines[0].kind != "line" || lines[1].kind != "line")
      return SketchActionResult.failure("a " + name + " needs a corner where exactly two lines meet");
    final first = lines[0];
    final second = lines[1];
    final p = solved.viewPoint(pid);
    final farOf = function(line:SketchEntity):String return line.first == pid
      ? (line.second ?? throw "line missing end point") : line.first;
    final a = solved.viewPoint(farOf(first));
    final b = solved.viewPoint(farOf(second));
    final length1 = Math.sqrt((a[0] - p[0]) * (a[0] - p[0]) + (a[1] - p[1]) * (a[1] - p[1]));
    final length2 = Math.sqrt((b[0] - p[0]) * (b[0] - p[0]) + (b[1] - p[1]) * (b[1] - p[1]));
    if (length1 < 1e-9 || length2 < 1e-9)
      return SketchActionResult.failure("the lines are too short to " + name);
    final u1 = [(a[0] - p[0]) / length1, (a[1] - p[1]) / length1];
    final u2 = [(b[0] - p[0]) / length2, (b[1] - p[1]) / length2];
    final cosine = u1[0] * u2[0] + u1[1] * u2[1];
    final turn = u1[0] * u2[1] - u1[1] * u2[0];
    if (Math.abs(turn) < 1e-9)
      return SketchActionResult.failure("the lines are parallel: there is no corner to " + name);
    final angle = Math.acos(Math.max(-1.0, Math.min(1.0, cosine)));
    final shorter = Math.min(length1, length2);
    final radius = size > 0 || straight ? size : shorter / 4 * Math.tan(angle / 2);
    // How far from the corner each line is cut back.
    final cut:Float = if (straight)(if (size > 0) size else shorter / 4) else radius / Math.tan(angle / 2);
    if (cut >= shorter - 1e-9)
      return SketchActionResult.failure("the " + name + " is larger than the lines it cuts");
    final t1 = [p[0] + u1[0] * cut, p[1] + u1[1] * cut];
    final t2 = [p[0] + u2[0] * cut, p[1] + u2[1] * cut];
    return editor.apply(straight ? "Chamfer" : "Fillet", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final p1 = w.point(t1[0], t1[1]), p2 = w.point(t2[0], t2[1]);
      d.replaceEntity(first.first == pid ? SketchEntity.line(first.id, p1,
        first.second ?? throw "line missing end point", first.construction)
        : SketchEntity.line(first.id, first.first, p1, first.construction));
      d.replaceEntity(second.first == pid ? SketchEntity.line(second.id, p2,
        second.second ?? throw "line missing end point", second.construction)
        : SketchEntity.line(second.id, second.first, p2, second.construction));
      if (straight) {
        w.line(p1, p2);
      } else {
        final bx = u1[0] + u2[0], by = u1[1] + u2[1], bl = Math.sqrt(bx * bx + by * by);
        final reachCentre = radius / Math.sin(angle / 2);
        final centre = w.point(p[0] + bx / bl * reachCentre, p[1] + by / bl * reachCentre);
        // Both rays point away from the corner. The short arc turns opposite their cross product.
        final arcId = w.arc(centre, p1, p2, turn > 0);
        w.tangent(arcId, first.id);
        w.tangent(arcId, second.id);
        w.radius(arcId, radius);
      }
      if (keepCorner) {
        w.pointOn(pid, first.id);
        w.pointOn(pid, second.id);
        if (straight) {
          w.distance(pid, p1, cut);
          w.distance(pid, p2, cut);
        }
      } else {
        dropIfUnused(d, pid);
      }
    });
  }

  // ---- Offset ---------------------------------------------------------------------------------------------

  /**
    Offsets the chain of curves joined end to end with the one at (x, y) by `distance` towards the point (sideX, sideY), as new curves
    (not tied to the originals: they are copies, as in AutoCAD's offset). Outer corners are rounded and the curves trimmed where they cross,
    by the native wire offset. The new curves are selected. `distance` <= 0 takes the side point's distance from the chain.
   */
  public static function offset(editor:SketchEditor, x:Float, y:Float, pixel:Float, distance:Float, sideX:Float,
      sideY:Float):SketchActionResult {
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to offset");
    final solution:SolvedSketch = solved;
    final draft = editor.peek();
    final found = curveAt(draft, solution, x, y, pixel);
    if (found == null)
      return SketchActionResult.failure("click on a curve to offset");
    final picker = editor.picker();
    final chain:Array<String> = picker?.chain(found.id) ?? [found.id];
    var specs:Array<SketchCurveSpec> = [];
    try {
      // Measure against the selected chain even if another curve is closer to the second click.
      final members = [for (id in chain) id => true];
      final geometry = SketchGeometry.fromSpecs(SketchGeometry.specsOf(draft,
        solution).filter(s -> members.exists(s.id)));
      defer geometry.close();
      var amount = distance;
      if (!(amount > 0)) {
        final side = geometry.nearest(sideX, sideY, Math.POSITIVE_INFINITY);
        if (side == null)
          return SketchActionResult.failure("click on the side to offset to");
        amount = side.distance;
      }
      if (!(amount > 0)) {
        return SketchActionResult.failure("click away from the curve, on the side to offset to");
      }
      specs = geometry.offset(chain, amount, sideX, sideY);
    } catch (error:Exception) {
      return SketchActionResult.failure('$error');
    }
    if (specs.length == 0)
      return SketchActionResult.failure("nothing is left of the offset");
    final made:Array<String> = [];
    final result = editor.apply("Offset", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      // Curves of the chain meet end to end: a point already made at the same place is shared.
      final tolerance = 1e-7 * Math.max(1.0, extentOf(draft, solution));
      final points:Array<{id:String, x:Float, y:Float}> = [];
      final pointAt = function(px:Float, py:Float):String {
        for (known in points) {
          if (Math.abs(known.x - px) < tolerance && Math.abs(known.y - py) < tolerance)
            return known.id;
        }
        final id = w.point(px, py);
        points.push({id: id, x: px, y: py});
        return id;
      };
      for (spec in specs) {
        var id:String;
        if (spec.kind == 1) {
          id = w.line(pointAt(spec.a, spec.b), pointAt(spec.c, spec.d));
        } else if (spec.kind == 2) {
          id = w.circle(w.point(spec.a, spec.b), spec.c);
        } else {
          final centre = w.point(spec.a, spec.b);
          id = w.arc(centre, pointAt(spec.a + spec.c * Math.cos(spec.d), spec.b + spec.c * Math.sin(spec.d)),
            pointAt(spec.a + spec.c * Math.cos(spec.e), spec.b + spec.c * Math.sin(spec.e)), spec.clockwise);
        }
        made.push(id);
      }
    }, true);
    if (result.ok) {
      editor.selection.clear();
      for (id in made)
        editor.selection.addEntity(id);
    }
    return result;
  }

  // ---- Blend ----------------------------------------------------------------------------------------------

  /**
    Joins the ends of two curves (the end of a line, arc or spline nearest each click) with a new spline that leaves each one smoothly: with G1 the
    same tangent, with G2 the same curvature as well, held by `g1`/`g2` constraints at both ends. The spline shares the two end points; a cubic for G1,
    a quintic for G2 (whose extra control points can match the curvatures). Its shape starts as the natural one for those ends.
   */
  public static function blend(editor:SketchEditor, ax:Float, ay:Float, bx:Float, by:Float, pixel:Float,
      continuity:String = "g1"):SketchActionResult {
    if (continuity != "g1" && continuity != "g2")
      return SketchActionResult.failure("continuity is g1 or g2");
    final solved = editor.solution();
    if (solved == null)
      return SketchActionResult.failure("the sketch has no solution to blend");
    final solution:SolvedSketch = solved;
    final draft = editor.peek();
    final first = endNear(draft, solution, ax, ay, pixel, null);
    final second = endNear(draft, solution, bx, by, pixel, first?.point);
    if (first == null || second == null)
      return SketchActionResult.failure("click near the end of a line, arc or spline, then near the end of another");
    final a:BlendEnd = first;
    final b:BlendEnd = second;
    final coordinates = function(id:String):Array<Float> return solution.viewPoint(id);
    final stateA = SketchJoin.endState(a.entity, a.point, coordinates);
    final stateB = SketchJoin.endState(b.entity, b.point, coordinates);
    final pa = solution.viewPoint(a.point);
    final pb = solution.viewPoint(b.point);
    final gap = Math.sqrt((pb[0] - pa[0]) * (pb[0] - pa[0]) + (pb[1] - pa[1]) * (pb[1] - pa[1]));
    if (gap < 1e-9)
      return SketchActionResult.failure("the two ends are the same place");
    // Each end's outgoing direction: away from its curve. The curvature vector's component along the left normal of that direction is the signed curvature of the blend there.
    final out = function(state:Array<Float>):Array<Float> {
      final length = Math.sqrt(state[0] * state[0] + state[1] * state[1]);
      return [-state[0] / length, -state[1] / length];
    };
    final ta = out(stateA);
    final tb = out(stateB);
    final kappa = function(state:Array<Float>, t:Array<Float>):Float return state[2] * -t[1] + state[3] * t[0];
    var controls:Array<Array<Float>> = [];
    if (continuity == "g1") {
      final reach = gap / 3;
      controls = [
        pa,
        [pa[0] + ta[0] * reach, pa[1] + ta[1] * reach],
        [pb[0] + tb[0] * reach, pb[1] + tb[1] * reach],
        pb
      ];
    } else {
      final reach = gap / 4;
      final shoulder = function(p:Array<Float>, t:Array<Float>, k:Float):Array<Array<Float>> {
        final p1 = [p[0] + t[0] * reach, p[1] + t[1] * reach];
        // P2 = P1 + reach t + beta n with beta = (5/4) kappa reach^2, so that the quintic has curvature kappa at its end.
        final beta = 1.25 * k * reach * reach;
        return [p1, [p1[0] + t[0] * reach - t[1] * beta, p1[1] + t[1] * reach + t[0] * beta]];
      };
      final near = shoulder(pa, ta, kappa(stateA, ta));
      final far = shoulder(pb, tb, kappa(stateB, tb));
      controls = [pa, near[0], near[1], far[1], far[0], pb];
    }
    var created = "";
    final result = editor.apply("Blend", function(d:ConstrainedSketch):Void {
      final w = SketchDraftWriter(d);
      final ids:Array<String> = [a.point];
      for (index in 1...controls.length - 1)
        ids.push(w.point(controls[index][0], controls[index][1]));
      ids.push(b.point);
      final spline = w.spline(ids, controls.length - 1);
      created = spline;
      w.add(continuity == "g1" ? SketchConstraint.g1(w.fresh("g1"), a.entity.id, spline,
        a.point) : SketchConstraint.g2(w.fresh("g2"), a.entity.id, spline, a.point));
      w.add(continuity == "g1" ? SketchConstraint.g1(w.fresh("g1"), b.entity.id, spline,
        b.point) : SketchConstraint.g2(w.fresh("g2"), b.entity.id, spline, b.point));
    });
    if (result.ok) {
      editor.selection.clear();
      editor.selection.addEntity(created);
    }
    return result;
  }

  /** The end point of a line, arc or spline nearest (x, y) within a few pixels, with one of its curves; `not` is a point to skip. */
  private static function endNear(draft:ConstrainedSketch, solved:SolvedSketch, x:Float, y:Float, pixel:Float,
      not:Null<String>):Null<BlendEnd> {
    final reach = 2 * REACH_PIXELS * pixel;
    var best = Math.POSITIVE_INFINITY;
    var found:Null<BlendEnd> = null;
    for (entity in draft.viewEntities()) {
      for (id in SketchJoin.endsOf(entity)) {
        if (id == not)
          continue;
        final at = solved.viewPoint(id);
        final distance = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
        if (distance <= reach && distance < best) {
          best = distance;
          found = BlendEnd(entity, id);
        }
      }
    }
    return found;
  }

  // ---- Helpers --------------------------------------------------------------------------------------------

  /** The entity under (x, y), the spot on it and where along it (0..1). */
  private static function curveAt(draft:ConstrainedSketch, solved:SolvedSketch, x:Float, y:Float,
      pixel:Float):Null<Found> {
    final geometry = SketchGeometry.build(draft, solved);
    defer geometry.close();
    final near = geometry.nearest(x, y, REACH_PIXELS * pixel);
    return near == null ? null : Found(near.entity, near.x, near.y, near.t);
  }

  /** Where other curves cross the entity, by place along it (a curve that only touches an end of a line or arc is not a cut). */
  private static function cutsOf(draft:ConstrainedSketch, solved:SolvedSketch, id:String, circle:Bool):Array<Cut> {
    final geometry = SketchGeometry.build(draft, solved);
    final cuts:Array<Cut> = [];
    {
      defer geometry.close();
      for (hit in geometry.intersections()) {
        if (hit.overlap || (hit.first != id && hit.second != id))
          continue;
        final t = hit.first == id ? hit.firstT : hit.secondT;
        final other = hit.first == id ? hit.second : hit.first;
        if (!circle && (t < END || t > 1 - END))
          continue;
        var duplicate = false;
        for (known in cuts)
          duplicate = duplicate || Math.abs(known.t - t) < END;
        if (!duplicate)
          cuts.push(Cut(t, hit.x, hit.y, other));
      }
    }
    cuts.sort((a, b) -> std.Comparison.compare(a.t, b.t));
    return cuts;
  }

  /** A new point at the cut, held on the curve that makes it. */
  private static function onCurve(w:SketchDraftWriter, cut:Cut):String {
    final id = w.point(cut.x, cut.y);
    w.pointOn(id, cut.other);
    return id;
  }

  private static function entityOf(draft:ConstrainedSketch, id:String):Null<SketchEntity> {
    for (entity in draft.viewEntities()) {
      if (entity.id == id)
        return entity;
    }
    return null;
  }

  /** The same kind of entity with different end points (a line's two, an arc's start and end about the same centre). */
  private static function withEnds(entity:SketchEntity, first:String, last:String):SketchEntity
    return if (entity.kind == "line") SketchEntity.line(entity.id, first, last,
      entity.construction) else if (entity.kind == "ellipseArc") SketchEntity.ellipseArc(entity.id, entity.first,
      entity.second ?? throw "ellipse arc missing major point",
      entity.radius, first, last, {
        clockwise: entity.clockwise,
        construction: entity.construction
      }) else SketchEntity.arc(entity.id, entity.first,
      first, last, entity.clockwise, entity.construction);

  private static function renamed(entity:SketchEntity, id:String):SketchEntity {
    final ends = endsOf(entity);
    return withEnds(entity, ends[0], ends[1]).withId(id);
  }

  /** The start and end point ids of a line, arc or elliptic arc. */
  private static function endsOf(entity:SketchEntity):Array<String>
    return if (entity.kind == "line") [entity.first,
      entity.second ?? throw "line missing end point"] else if (entity.kind
      == "ellipseArc") [
        entity.third ?? throw "ellipse arc missing start point",
        entity.fourth ?? throw "ellipse arc missing end point"
      ] else [
        entity.second ?? throw "arc missing start point",
        entity.third ?? throw "arc missing end point"
      ];

  /** Removes an entity, and what only it used: the constraints that name it and the points no other entity or constraint needs. */
  public static function deleteEntity(draft:ConstrainedSketch, id:String):Void {
    final entity = entityOf(draft, id);
    if (entity == null)
      return;
    for (constraint in draft.constraints()) {
      if (constraint.first == id || constraint.second == id || constraint.third == id)
        draft.removeConstraint(constraint.id);
    }
    draft.removeEntity(id);
    for (pointId in entity.pointIds())
      dropIfUnused(draft, pointId);
  }

  /** Removes a point that no entity uses, with the constraints that name it; leaves it when an entity still does. */
  public static function dropIfUnused(draft:ConstrainedSketch, pointId:String):Void {
    for (entity in draft.viewEntities()) {
      if (entity.pointIds().contains(pointId))
        return;
    }
    var exists = false;
    for (point in draft.viewPoints())
      exists = exists || point.id == pointId;
    if (!exists)
      return;
    for (constraint in draft.constraints()) {
      if (constraint.first == pointId || constraint.second == pointId || constraint.third == pointId)
        draft.removeConstraint(constraint.id);
    }
    draft.removePoint(pointId);
  }

  private static function extentOf(draft:ConstrainedSketch, solved:SolvedSketch):Float {
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (point in draft.viewPoints()) {
      final at = solved.viewPoint(point.id);
      low = [Math.min(low[0], at[0]), Math.min(low[1], at[1])];
      high = [Math.max(high[0], at[0]), Math.max(high[1], at[1])];
    }
    return draft.viewPoints().length == 0 ? 1.0
      : Math.max(Math.sqrt((high[0] - low[0]) * (high[0] - low[0]) + (high[1] - low[1]) * (high[1] - low[1])), 1.0);
  }
}

private class Found {

  public function new(public final id:String, public final x:Float, public final y:Float, public final t:Float) {}
}

private class Cut {

  public function new(public final t:Float, public final x:Float, public final y:Float, public final other:String) {}
}

private class EndPick {

  public function new(public final entity:SketchEntity, public final atEnd:Bool, public final distance:Float) {}
}

private class BlendEnd {

  public function new(public final entity:SketchEntity, public final point:String) {}
}
