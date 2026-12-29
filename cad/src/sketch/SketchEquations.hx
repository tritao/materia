package materia.cad.sketch;

import materia.kinematics.solve.SparseRow;

/**
  Each sketch constraint kind's residual and analytic Jacobian block, side by
  side in meaning: `residuals` and `rows` walk the same constraints in the
  same order. Constraint subsets and shape-only evaluation are arguments, and
  rows go through a `SketchRowWriter`, so nothing depends on hidden state
  beyond the tangent sides and branches fixed once per solve.
 */
class SketchEquations {
  final tangentBranches:Map<String, Bool> = Map();
  final tangentSides:Map<String, Float> = Map();
  /** Where each point-on-spline constraint last found its nearest point, so the next evaluation starts there. */
  final splineHints:Map<String, Float> = Map();
  final conicHints:Map<String, Float> = Map();

  public function new(final layout:SketchLayout) {}

  /** Constraints that fix shape rather than size: they hold for every scaled or moved copy of a solution. */
  public static function isShapeConstraint(kind:String):Bool {
    return switch kind {
      case "fixed", "distance", "radius", "angle", "horizontalDistance", "verticalDistance", "lineDistance", "diameter",
        "arcLength": false;
      default: true;
    };
  }

  /** Residual rows each constraint kind emits. */
  public static function rowCount(kind:String):Int {
    return switch kind {
      case "fixed", "coincident", "concentric", "angle", "symmetric", "midpoint", "collinear", "pointSymmetric",
        "translated", "rotated", "g2": 2;
      default: 1;
    };
  }

  static function hasLinearResidual(kind:String):Bool {
    return kind != "parallel" && kind != "perpendicular" && kind != "angle" && kind != "g1" && kind != "g2";
  }

  /** Residuals of the given constraints (ascending indices), only shape constraints when `shapeOnly`; lengths divided by the scale. */
  public function residuals(x:Array<Float>, constraints:Array<Int>, shapeOnly:Bool = false):SketchResidualSet {
    var total = 0;
    for (index in constraints) {
      final kind = layout.constraintList[index].kind;
      if (!shapeOnly || isShapeConstraint(kind))
        total += rowCount(kind);
    }
    final values:Array<Float> = [];
    final owners:Array<String> = [];
    values.reserve(total);
    owners.reserve(total);
    return residualsInto(x, constraints, shapeOnly, values, owners);
  }

  /** Same as `residuals`, reusing caller-owned `values` and `owners` buffers. */
  public function residualsInto(x:Array<Float>, constraints:Array<Int>, shapeOnly:Bool, values:Array<Float>,
      owners:Array<String>):SketchResidualSet {
    values.truncate(0);
    owners.truncate(0);
    var constraintIndex = 0;
    for (index in constraints) {
      final c = layout.constraintList[index];
      if (constraintIndex++ % 16 == 0)
        layout.checkCancelled();
      if (shapeOnly && !isShapeConstraint(c.kind))
        continue;
      final before = values.length;
      switch (c.kind) {
        case "fixed":
          final p = pointVar(c.first);
          final authored = needPoint(c.first, c.id);
          values.push(x[p] - authored.x);
          values.push(x[p + 1] - authored.y);
        case "coincident":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          values.push(x[a] - x[b]);
          values.push(x[a + 1] - x[b + 1]);
        case "horizontal":
          final e = lineEntity(c.first, c.id);
          final a = pointVar(e.first);
          final b = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[b + 1] - x[a + 1]);
        case "vertical":
          final e = lineEntity(c.first, c.id);
          final a = pointVar(e.first);
          final b = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[b] - x[a]);
        case "distance":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          values.push(distXY(x[a], x[a + 1], x[b], x[b + 1]) - c.value);
        case "radius":
          values.push(radius(c.first, x, c.id) - c.value);
        case "equal":
          values.push(measureXY(c.first, x, c.id) - measureXY(needSecond(c), x, c.id));
        case "parallel":
          final e1 = lineEntity(c.first, c.id);
          final e2 = lineEntity(needSecond(c), c.id);
          final a0 = pointVar(e1.first);
          final a1 = pointVar(needEntityPoint(e1.second, c.id));
          final b0 = pointVar(e2.first);
          final b1 = pointVar(needEntityPoint(e2.second, c.id));
          final ax = x[a1] - x[a0];
          final ay = x[a1 + 1] - x[a0 + 1];
          final bx = x[b1] - x[b0];
          final by = x[b1 + 1] - x[b0 + 1];
          values.push(crossXY(ax, ay, bx, by) / lengthsXY(ax, ay, bx, by, c.id));
        case "perpendicular":
          final e1 = lineEntity(c.first, c.id);
          final e2 = lineEntity(needSecond(c), c.id);
          final a0 = pointVar(e1.first);
          final a1 = pointVar(needEntityPoint(e1.second, c.id));
          final b0 = pointVar(e2.first);
          final b1 = pointVar(needEntityPoint(e2.second, c.id));
          final ax = x[a1] - x[a0];
          final ay = x[a1 + 1] - x[a0 + 1];
          final bx = x[b1] - x[b0];
          final by = x[b1 + 1] - x[b0 + 1];
          values.push(dotXY(ax, ay, bx, by) / lengthsXY(ax, ay, bx, by, c.id));
        case "angle":
          final e1 = lineEntity(c.first, c.id);
          final e2 = lineEntity(needSecond(c), c.id);
          final a0 = pointVar(e1.first);
          final a1 = pointVar(needEntityPoint(e1.second, c.id));
          final b0 = pointVar(e2.first);
          final b1 = pointVar(needEntityPoint(e2.second, c.id));
          final ax = x[a1] - x[a0];
          final ay = x[a1 + 1] - x[a0 + 1];
          final bx = x[b1] - x[b0];
          final by = x[b1 + 1] - x[b0 + 1];
          final scale = lengthsXY(ax, ay, bx, by, c.id);
          values.push(dotXY(ax, ay, bx, by) / scale - Math.cos(c.value));
          values.push(crossXY(ax, ay, bx, by) / scale - Math.sin(c.value));
        case "concentric":
          final a = centerVar(c.first, c.id);
          final b = centerVar(needSecond(c), c.id);
          values.push(x[a] - x[b]);
          values.push(x[a + 1] - x[b + 1]);
        case "pointOn": pointOn(c.first, needSecond(c), x, c.id, values);
        case "tangent": tangent(c.first, needSecond(c), x, c.id, values);
        case "symmetric": symmetry(c.first, needSecond(c), needThird(c), x, c.id, values);
        case "horizontalDistance":
          final b = pointVar(needSecond(c));
          final a = pointVar(c.first);
          values.push(x[b] - x[a] - c.value);
        case "verticalDistance":
          final b = pointVar(needSecond(c));
          final a = pointVar(c.first);
          values.push(x[b + 1] - x[a + 1] - c.value);
        case "lineDistance": values.push(lineSide(c.first, needSecond(c), x, c.id) - c.value);
        case "diameter": values.push(2 * radius(c.first, x, c.id) - c.value);
        case "arcLength": values.push(radius(c.first, x, c.id) * arcSweep(c.first, x, c.id).sweep - c.value);
        case "midpoint":
          final e = lineEntity(needSecond(c), c.id);
          final e0 = pointVar(e.first);
          final e1 = pointVar(needEntityPoint(e.second, c.id));
          final p = pointVar(c.first);
          values.push(x[p] - (x[e0] + x[e1]) / 2);
          values.push(x[p + 1] - (x[e0 + 1] + x[e1 + 1]) / 2);
        case "collinear":
          final e = lineEntity(needSecond(c), c.id);
          final o0 = pointVar(e.first);
          final o1 = pointVar(needEntityPoint(e.second, c.id));
          values.push(lineSideXY(x[o0], x[o0 + 1], c.first, x, c.id));
          values.push(lineSideXY(x[o1], x[o1 + 1], c.first, x, c.id));
        case "pointSymmetric":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final m = pointVar(needThird(c));
          values.push(x[a] + x[b] - 2 * x[m]);
          values.push(x[a + 1] + x[b + 1] - 2 * x[m + 1]);
        case "g1", "g2":
          final joined = joinRows(c, x);
          for (joinIndex in 0...joined.rows.length)
            values.push(joined.rows[joinIndex].v * (joinIndex == 1 ? layout.normalizationScale : 1.0));
        case "ellipseStart", "ellipseEnd":
          final e = entity(c.first, c.id);
          final p = pointVar(needEntityPoint(c.kind == "ellipseStart" ? e.third : e.fourth, c.id));
          final o = pointVar(e.first);
          final m = pointVar(needEntityPoint(e.second, c.id));
          values.push(SketchEllipse.onEllipse(x[p], x[p + 1], x[o], x[o + 1], x[m], x[m + 1],
            radius(c.first, x, c.id)).v);
        case "translated":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final e = lineEntity(needThird(c), c.id);
          final v0 = pointVar(e.first);
          final v1 = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[a] - x[b] - (x[v1] - x[v0]));
          values.push(x[a + 1] - x[b + 1] - (x[v1 + 1] - x[v0 + 1]));
        case "rotated":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final m = pointVar(needThird(c));
          final cs = Math.cos(c.value);
          final sn = Math.sin(c.value);
          final dx = x[b] - x[m];
          final dy = x[b + 1] - x[m + 1];
          values.push(x[a] - x[m] - (cs * dx - sn * dy));
          values.push(x[a + 1] - x[m + 1] - (sn * dx + cs * dy));
        case "arcStart", "arcEnd":
          final arc = entity(c.first, c.id);
          final p = pointVar(needEntityPoint(c.kind == "arcStart" ? arc.second : arc.third, c.id));
          final o = pointVar(arc.first);
          values.push(distXY(x[p], x[p + 1], x[o], x[o + 1]) - radius(c.first, x, c.id));
        default: throw layout.invalid("unsupported constraint kind: " + c.kind, [c.id]);
      }
      if (hasLinearResidual(c.kind)) {
        for (valueIndex in before...values.length)
          values[valueIndex] /= layout.normalizationScale;
      }
      for (_ in before...values.length) owners.push(c.id);
    }
    return SketchResidualSet(values:, owners:);
  }

  function point(id:String, x:Array<Float>):Array<Float> {
    final found = layout.pointIndex.get(id);
    if (found == null) throw layout.invalid("missing point: " + id, [id]);
    final i:Int = found;
    return [x[i], x[i + 1]];
  }
  function needPoint(id:String, owner:String):SketchPoint {
    final p = layout.points.get(id);
    if (p == null) throw layout.invalid("missing point: " + id, [owner]);
    return p;
  }
  function needSecond(c:SketchConstraint):String {
    if (c.second == null) throw layout.invalid("constraint requires a second reference", [c.id]);
    return c.second;
  }
  function needThird(c:SketchConstraint):String {
    if (c.third == null) throw layout.invalid("constraint requires a third reference", [c.id]);
    return c.third;
  }
  function needEntityPoint(id:Null<String>, owner:String):String {
    if (id == null) throw layout.invalid("entity references a missing point", [owner]);
    return id;
  }
  function entity(id:String, owner:String):SketchEntity {
    final e = layout.entities.get(id);
    if (e == null) throw layout.invalid("missing entity: " + id, [owner]);
    return e;
  }
  function lineEntity(id:String, owner:String):SketchEntity {
    final e = entity(id, owner);
    if (e.kind != "line") throw layout.invalid("constraint requires a line", [owner]);
    return e;
  }
  function line(id:String, x:Array<Float>, owner:String):Array<Array<Float>> {
    final e = lineEntity(id, owner);
    return [point(e.first, x), point(needEntityPoint(e.second, owner), x)];
  }
  function centerVar(id:String, owner:String):Int {
    final e = entity(id, owner);
    if (e.kind == "line") throw layout.invalid("constraint requires a circle or arc", [owner]);
    return pointVar(e.first);
  }
  function radius(id:String, x:Array<Float>, owner:String):Float {
    final found = layout.radiusIndex.get(id);
    if (found == null) throw layout.invalid("constraint requires a circle or arc", [owner]);
    final i:Int = found;
    return x[i];
  }
  function measureXY(id:String, x:Array<Float>, owner:String):Float {
    final e = entity(id, owner);
    if (e.kind == "line") {
      final a = pointVar(e.first);
      final b = pointVar(needEntityPoint(e.second, owner));
      return distXY(x[a], x[a + 1], x[b], x[b + 1]);
    }
    return radius(id, x, owner);
  }
  function lengthsXY(ax:Float, ay:Float, bx:Float, by:Float, owner:String):Float {
    final v = Math.sqrt(dotXY(ax, ay, ax, ay) * dotXY(bx, by, bx, by));
    if (v < 1e-12) throw layout.invalid("collapsed line in constraint", [owner]);
    return v;
  }
  /** The signed perpendicular distance of point `pid` from line `lineId`: (p − a)×d / |d|, positive on the right of the line's direction. */
  function lineSide(pid:String, lineId:String, x:Array<Float>, owner:String):Float {
    final p = pointVar(pid);
    return lineSideXY(x[p], x[p + 1], lineId, x, owner);
  }

  function lineSideXY(px:Float, py:Float, lineId:String, x:Array<Float>, owner:String):Float {
    final e = lineEntity(lineId, owner);
    final e0 = pointVar(e.first);
    final e1 = pointVar(needEntityPoint(e.second, owner));
    final dx = x[e1] - x[e0];
    final dy = x[e1 + 1] - x[e0 + 1];
    final length = Math.sqrt(dotXY(dx, dy, dx, dy));
    if (length < 1e-12) throw layout.invalid("collapsed line in constraint", [owner]);
    return crossXY(px - x[e0], py - x[e0 + 1], dx, dy) / length;
  }

  /**
    An arc's sweep from its start point to its end point, in (0, 2π], in the arc's own direction, and the
    raw angle between the two radius vectors the derivative uses. `direction` is +1 counterclockwise, −1 clockwise.
   */
  function arcSweep(id:String, x:Array<Float>, owner:String):{sweep:Float, direction:Float} {
    final e = entity(id, owner);
    if (e.kind != "arc" || e.second == null || e.third == null) {
      throw layout.invalid("an arc length measures an arc",
        [owner]);
    }
    final c = pointVar(e.first), s = pointVar(e.second), t = pointVar(e.third);
    final ux = x[s] - x[c], uy = x[s + 1] - x[c + 1], vx = x[t] - x[c], vy = x[t + 1] - x[c + 1];
    final turn = Math.atan2(crossXY(ux, uy, vx, vy), dotXY(ux, uy, vx, vy));
    final direction = e.clockwise ? -1.0 : 1.0;
    var sweep = direction * turn;
    while (sweep <= 1e-12) sweep += 2 * Math.PI;
    return {sweep: sweep, direction: direction};
  }

  function pointOn(pid:String, eid:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    final p = pointVar(pid);
    final px = x[p];
    final py = x[p + 1];
    final e = entity(eid, owner);
    if (e.kind == "line") {
      final e0 = pointVar(e.first);
      final e1 = pointVar(needEntityPoint(e.second, owner));
      final dx = x[e1] - x[e0];
      final dy = x[e1 + 1] - x[e0 + 1];
      out.push(crossXY(px - x[e0], py - x[e0 + 1], dx, dy) / Math.sqrt(dotXY(dx, dy, dx, dy)));
    } else if (e.kind == "spline") out.push(splineFootXY(px, py, e, x, owner).r);
    else if (e.kind == "conic") out.push(conicFootXY(px, py, e, x, owner).r);
    else if (e.kind == "ellipse" || e.kind == "ellipseArc") {
      final c = pointVar(e.first);
      final m = pointVar(needEntityPoint(e.second, owner));
      out.push(SketchEllipse.onEllipse(px, py, x[c], x[c + 1], x[m], x[m + 1], radius(eid, x, owner)).v);
    } else {
      final o = centerVar(eid, owner);
      out.push(distXY(px, py, x[o], x[o + 1]) - radius(eid, x, owner));
    }
  }
  function tangent(aid:String, bid:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    final first = entity(aid, owner);
    final second = entity(bid, owner);
    if (first.kind == "line" && second.kind == "line")
      throw layout.invalid("line-line tangency is unsupported", [owner]);
    if (first.kind == "conic" || second.kind == "conic") {
      if (first.kind == "line" || second.kind == "line") {
        final lineId = first.kind == "line" ? aid : bid;
        final conicId = first.kind == "line" ? bid : aid;
        final l = line(lineId, x, owner);
        final o = entity(conicId, owner);
        final s = point(o.first, x);
        final pp = point(needEntityPoint(o.second, owner), x);
        final e = point(needEntityPoint(o.third, owner), x);
        final rho = radius(conicId, x, owner);
        final found = SketchConic.contact({
          sx: s[0],
          sy: s[1],
          px: pp[0],
          py: pp[1],
          ex: e[0],
          ey: e[1]
        }, rho, l[0][0], l[0][1], l[1][0], l[1][1]);
        out.push(splineTouch(l, SplineContact(found.u, 0, [], found.x, found.y)).v);
        return;
      }
      throw layout.invalid("tangency of a conic is supported with a line only", [owner]);
    }
    if (first.kind == "spline" || second.kind == "spline") {
      if (first.kind == "line" || second.kind == "line") {
        final lineId = first.kind == "line" ? aid : bid;
        final splineId = first.kind == "line" ? bid : aid;
        final l = line(lineId, x, owner);
        final controls = splineControls(entity(splineId, owner), x, owner);
        final found = SketchSpline.contact(controls.xs, controls.ys, controls.degree, l[0][0], l[0][1], l[1][0],
          l[1][1]);
        out.push(splineTouch(l, found).v);
        return;
      }
      throw layout.invalid("tangency of a spline is supported with a line only", [owner]);
    }
    if (first.kind == "line" || second.kind == "line") {
      final lineId = first.kind == "line" ? aid : bid;
      final circleId = first.kind == "line" ? bid : aid;
      final le = lineEntity(lineId, owner);
      final e0 = pointVar(le.first);
      final e1 = pointVar(needEntityPoint(le.second, owner));
      final dx = x[e1] - x[e0];
      final dy = x[e1 + 1] - x[e0 + 1];
      final cc = centerVar(circleId, owner);
      final signedDistance = crossXY(x[cc] - x[e0], x[cc + 1] - x[e0 + 1], dx, dy)
        / Math.sqrt(dotXY(dx, dy, dx, dy));
      final storedSide = tangentSides.get(owner);
      final side:Float = storedSide ?? (if (signedDistance < 0) -1 else 1);
      final round = entity(circleId, owner);
      if (round.kind == "ellipse" || round.kind == "ellipseArc") {
        final m = pointVar(needEntityPoint(round.second, owner));
        out.push(SketchEllipse.tangentLine({
          ax: x[e0],
          ay: x[e0 + 1],
          bx: x[e1],
          by: x[e1 + 1]
        }, {
          cx: x[cc],
          cy: x[cc + 1],
          mx: x[m],
          my: x[m + 1],
          minor: radius(circleId, x, owner)
        }, side).v);
      } else {
        out.push(signedDistance - side * radius(circleId, x, owner));
      }
    } else {
      if (first.kind == "ellipse" || first.kind == "ellipseArc" || second.kind == "ellipse"
        || second.kind == "ellipseArc") {
        throw layout.invalid("tangency of an ellipse is supported with a line only", [owner]);
      }
      final ca = centerVar(aid, owner);
      final cb = centerVar(bid, owner);
      final separation = distXY(x[ca], x[ca + 1], x[cb], x[cb + 1]);
      final firstRadius = radius(aid, x, owner);
      final secondRadius = radius(bid, x, owner);
      final storedBranch = tangentBranches.get(owner);
      final external:Bool = storedBranch ?? true;
      out.push(external
        ? separation - (firstRadius + secondRadius) : separation - Math.abs(firstRadius - secondRadius));
    }
  }

  /** Fixes each tangency's line side or contact branch from pose `x`; residuals and rows then keep them. */
  public function fixTangentBranches(x:Array<Float>):Void {
    for (constraint in layout.constraintList) {
      if (constraint.kind != "tangent")
        continue;
      final second = needSecond(constraint);
      final firstEntity = entity(constraint.first, constraint.id);
      final secondEntity = entity(second, constraint.id);
      if (firstEntity.kind == "spline" || secondEntity.kind == "spline")
        continue;
      if (firstEntity.kind == "line" || secondEntity.kind == "line") {
        final lineId = firstEntity.kind == "line" ? constraint.first : second;
        final circleId = firstEntity.kind == "line" ? second : constraint.first;
        final le = lineEntity(lineId, constraint.id);
        final e0 = pointVar(le.first);
        final e1 = pointVar(needEntityPoint(le.second, constraint.id));
        final dx = x[e1] - x[e0];
        final dy = x[e1 + 1] - x[e0 + 1];
        final cc = centerVar(circleId, constraint.id);
        final signedDistance = crossXY(x[cc] - x[e0], x[cc + 1] - x[e0 + 1], dx, dy)
          / Math.sqrt(dotXY(dx, dy, dx, dy));
        tangentSides.set(constraint.id, signedDistance < 0 ? -1 : 1);
      } else {
        final ca = centerVar(constraint.first, constraint.id);
        final cb = centerVar(second, constraint.id);
        final separation = distXY(x[ca], x[ca + 1], x[cb], x[cb + 1]);
        final firstRadius = radius(constraint.first, x, constraint.id);
        final secondRadius = radius(second, x, constraint.id);
        final externalResidual = Math.abs(separation - (firstRadius + secondRadius));
        final internalResidual = Math.abs(separation - Math.abs(firstRadius - secondRadius));
        tangentBranches.set(constraint.id, externalResidual <= internalResidual);
      }
    }
  }

  function symmetry(pa:String, pb:String, axis:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    final a = pointVar(pa);
    final b = pointVar(pb);
    final le = lineEntity(axis, owner);
    final e0 = pointVar(le.first);
    final e1 = pointVar(needEntityPoint(le.second, owner));
    final dx = x[e1] - x[e0];
    final dy = x[e1 + 1] - x[e0 + 1];
    final dd = dotXY(dx, dy, dx, dy);
    if (dd < 1e-12) throw layout.invalid("collapsed symmetry axis", [owner]);
    final midX = (x[a] + x[b]) / 2;
    final midY = (x[a + 1] + x[b + 1]) / 2;
    final length = Math.sqrt(dd);
    out.push(crossXY(midX - x[e0], midY - x[e0 + 1], dx, dy) / length);
    out.push(dotXY(x[b] - x[a], x[b + 1] - x[a + 1], dx, dy) / length);
  }
  /**
    Analytic Jacobian with respect to the scaled variables (x / layout.normalizationScale),
    as sparse rows in the order `residuals` emits them, written through `w`. Each block below is
    ∂f/∂x of the unscaled residual f: linear rows are f / s with variables
    x / s, so their entries are ∂f/∂x unchanged; angular rows are
    dimensionless and take ∂f/∂x · s.
   */
  public function rows(x:Array<Float>, constraints:Array<Int>, rowCount:Int, w:SketchRowWriter,
      shapeOnly:Bool = false):Array<SparseRow> {
    w.reset(rowCount);
    var row = 0;
    var constraintIndex = 0;
    for (index in constraints) {
      final c = layout.constraintList[index];
      if (constraintIndex++ % 16 == 0)
        layout.checkCancelled();
      if (shapeOnly && !isShapeConstraint(c.kind))
        continue;
      w.begin(row, hasLinearResidual(c.kind) ? 1.0 : layout.normalizationScale);
      switch (c.kind) {
        case "fixed":
          final p = pointVar(c.first);
          w.entry(0, p, 1);
          w.entry(1, p + 1, 1);
          row += 2;
        case "coincident", "concentric":
          final a = c.kind == "coincident" ? pointVar(c.first) : pointVar(entity(c.first, c.id).first);
          final b = c.kind == "coincident" ? pointVar(needSecond(c)) : pointVar(entity(needSecond(c), c.id).first);
          w.entry(0, a, 1);
          w.entry(0, b, -1);
          w.entry(1, a + 1, 1);
          w.entry(1, b + 1, -1);
          row += 2;
        case "horizontal", "vertical":
          final e = entity(c.first, c.id);
          final offset = c.kind == "horizontal" ? 1 : 0;
          w.entry(0, pointVar(needEntityPoint(e.second, c.id)) + offset, 1);
          w.entry(0, pointVar(e.first) + offset, -1);
          row += 1;
        case "distance":
          distanceRow(w, x, pointVar(c.first), pointVar(needSecond(c)), 1);
          row += 1;
        case "radius":
          w.entry(0, radiusVar(c.first), 1);
          row += 1;
        case "equal":
          measureRow(w, x, c.first, 1, c.id);
          measureRow(w, x, needSecond(c), -1, c.id);
          row += 1;
        case "parallel", "perpendicular":
          angleRow(w, x, c.first, needSecond(c), c.kind == "parallel", 0, c.id);
          row += 1;
        case "angle":
          angleRow(w, x, c.first, needSecond(c), false, 0, c.id);
          angleRow(w, x, c.first, needSecond(c), true, 1, c.id);
          row += 2;
        case "pointOn":
          final e = entity(needSecond(c), c.id);
          if (e.kind == "line") {
            pointLineRow(w, x, {
              point: pointVar(c.first),
              pointWeight: 1,
              axisWeight: 1,
              lineId: needSecond(c),
              row: 0,
              owner: c.id
            });
          } else if (e.kind == "spline")
            splineOnRow(w, x, c.first, e, c.id);
          else if (e.kind == "conic")
            conicOnRow(w, x, c.first, e, c.id);
          else if (e.kind == "ellipse" || e.kind == "ellipseArc") {
            ellipseOnRow(w, x, pointVar(c.first), needSecond(c), c.id);
          }
          else {
            distanceRow(w, x, pointVar(c.first), pointVar(e.first), 1);
            w.entry(0, radiusVar(needSecond(c)), -1);
          }
          row += 1;
        case "tangent":
          tangentRow(w, x, c.first, needSecond(c), c.id);
          row += 1;
        case "symmetric":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          // Row 0: the midpoint lies on the axis; each point carries half the weight.
          pointLineRow(w, x, {point: a, pointWeight: 0.5, axisWeight: 0, lineId: needThird(c), row: 0, owner: c.id});
          pointLineRow(w, x, {point: b, pointWeight: 0.5, axisWeight: 0, lineId: needThird(c), row: 0, owner: c.id});
          pointLineAxisTerms(w, x, (x[a] + x[b]) / 2, (x[a + 1] + x[b + 1]) / 2, needThird(c), 0, c.id);
          // Row 1: (b − a)·d / |d| = 0.
          alongRow(w, x, a, b, needThird(c), 1, c.id);
          row += 2;
        case "horizontalDistance", "verticalDistance":
          final offset = c.kind == "horizontalDistance" ? 0 : 1;
          w.entry(0, pointVar(needSecond(c)) + offset, 1);
          w.entry(0, pointVar(c.first) + offset, -1);
          row += 1;
        case "lineDistance":
          pointLineRow(w, x, {
            point: pointVar(c.first),
            pointWeight: 1,
            axisWeight: 1,
            lineId: needSecond(c),
            row: 0,
            owner: c.id
          });
          row += 1;
        case "diameter":
          w.entry(0, radiusVar(c.first), 2);
          row += 1;
        case "arcLength":
          arcLengthRow(w, x, c.first, c.id);
          row += 1;
        case "midpoint":
          final e = entity(needSecond(c), c.id);
          final p = pointVar(c.first);
          final a = pointVar(e.first);
          final b = pointVar(needEntityPoint(e.second, c.id));
          for (axis in 0...2) {
            w.entry(axis, p + axis, 1);
            w.entry(axis, a + axis, -0.5);
            w.entry(axis, b + axis, -0.5);
          }
          row += 2;
        case "collinear":
          final other = entity(needSecond(c), c.id);
          pointLineRow(w, x, {
            point: pointVar(other.first),
            pointWeight: 1,
            axisWeight: 1,
            lineId: c.first,
            row: 0,
            owner: c.id
          });
          pointLineRow(w, x, {
            point: pointVar(needEntityPoint(other.second, c.id)),
            pointWeight: 1,
            axisWeight: 1,
            lineId: c.first,
            row: 1,
            owner: c.id
          });
          row += 2;
        case "pointSymmetric":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final m = pointVar(needThird(c));
          for (axis in 0...2) {
            w.entry(axis, a + axis, 1);
            w.entry(axis, b + axis, 1);
            w.entry(axis, m + axis, -2);
          }
          row += 2;
        case "translated":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final e = entity(needThird(c), c.id);
          final s0 = pointVar(e.first);
          final s1 = pointVar(needEntityPoint(e.second, c.id));
          for (axis in 0...2) {
            w.entry(axis, a + axis, 1);
            w.entry(axis, b + axis, -1);
            w.entry(axis, s1 + axis, -1);
            w.entry(axis, s0 + axis, 1);
          }
          row += 2;
        case "rotated":
          final a = pointVar(c.first);
          final b = pointVar(needSecond(c));
          final m = pointVar(needThird(c));
          final cs = Math.cos(c.value);
          final sn = Math.sin(c.value);
          w.entry(0, a, 1);
          w.entry(0, b, -cs);
          w.entry(0, b + 1, sn);
          w.entry(0, m, cs - 1);
          w.entry(0, m + 1, -sn);
          w.entry(1, a + 1, 1);
          w.entry(1, b, -sn);
          w.entry(1, b + 1, -cs);
          w.entry(1, m, sn);
          w.entry(1, m + 1, cs - 1);
          row += 2;
        case "g1", "g2":
          final joined = joinRows(c, x);
          for (joinIndex in 0...joined.rows.length) {
            // The curvature row has units of 1/length: it is made dimensionless with the scale, once for the residual and once more for the scaled variables.
            final factor = joinIndex == 1 ? layout.normalizationScale : 1.0;
            for (k in 0...joined.ids.length) {
              final v = pointVar(joined.ids[k]);
              w.entry(joinIndex, v, joined.rows[joinIndex].g[2 * k] * factor);
              w.entry(joinIndex, v + 1, joined.rows[joinIndex].g[2 * k + 1] * factor);
            }
          }
          row += c.kind == "g2" ? 2 : 1;
        case "ellipseStart", "ellipseEnd":
          final e = entity(c.first, c.id);
          ellipseOnRow(w, x, pointVar(needEntityPoint(c.kind == "ellipseStart" ? e.third : e.fourth, c.id)), c.first,
            c.id);
          row += 1;
        case "arcStart", "arcEnd":
          // f = |end − centre| − r: the end point on the arc's circle.
          final arc = entity(c.first, c.id);
          distanceRow(w, x, pointVar(needEntityPoint(c.kind == "arcStart" ? arc.second : arc.third, c.id)),
            pointVar(arc.first), 1);
          w.entry(0, radiusVar(c.first), -1);
          row += 1;
        default:
          throw layout.invalid("unsupported constraint kind: " + c.kind, [c.id]);
      }
    }
    // Entries are with respect to x / s; a ratio is solved as itself, so its columns lose the factor s the others carry.
    for (entry in w.rows) {
      for (e in 0...entry.index.length) {
        if (layout.isRatio(entry.index[e]))
          entry.value[e] /= layout.normalizationScale;
      }
    }
    return w.rows;
  }

  function pointVar(id:String):Int {
    final found = layout.pointIndex.get(id);
    if (found == null) throw layout.invalid("missing point: " + id, [id]);
    return found;
  }

  function radiusVar(id:String):Int {
    final found = layout.radiusIndex.get(id);
    if (found == null) throw layout.invalid("constraint requires a circle or arc", [id]);
    return found;
  }

  /** f = |a − b| (times `sign`): ∂f/∂a = (a − b)/|a − b|, ∂f/∂b = −∂f/∂a. */
  function distanceRow(w:SketchRowWriter, x:Array<Float>, a:Int, b:Int, sign:Float):Void {
    final dx = x[a] - x[b];
    final dy = x[a + 1] - x[b + 1];
    final length = Math.sqrt(dx * dx + dy * dy);
    if (length == 0) return;
    w.entry(0, a, sign * dx / length);
    w.entry(0, a + 1, sign * dy / length);
    w.entry(0, b, -sign * dx / length);
    w.entry(0, b + 1, -sign * dy / length);
  }

  /** A line's length or a circle's radius, times `sign`. */
  function measureRow(w:SketchRowWriter, x:Array<Float>, id:String, sign:Float, owner:String):Void {
    final e = entity(id, owner);
    if (e.kind == "line") distanceRow(w, x, pointVar(needEntityPoint(e.second, owner)), pointVar(e.first), sign);
    else w.entry(0, radiusVar(id), sign);
  }

  /**
    For line directions a and b with n = |a||b|: f = (a×b)/n when `cross`,
    else (a·b)/n. ∂f/∂a = ∂(a×b or a·b)/∂a / n − f a/|a|², and likewise for b;
    each direction is its second point minus its first.
   */
  function angleRow(w:SketchRowWriter, x:Array<Float>, first:String, second:String, cross:Bool, r:Int,
      owner:String):Void {
    final e1 = entity(first, owner);
    final e2 = entity(second, owner);
    final a0 = pointVar(e1.first);
    final a1 = pointVar(needEntityPoint(e1.second, owner));
    final b0 = pointVar(e2.first);
    final b1 = pointVar(needEntityPoint(e2.second, owner));
    final ax = x[a1] - x[a0];
    final ay = x[a1 + 1] - x[a0 + 1];
    final bx = x[b1] - x[b0];
    final by = x[b1 + 1] - x[b0 + 1];
    final aa = ax * ax + ay * ay;
    final bb = bx * bx + by * by;
    final n = Math.sqrt(aa * bb);
    if (n < 1e-12) return;
    final f = (cross ? ax * by - ay * bx : ax * bx + ay * by) / n;
    final dax = (cross ? by : bx) / n - f * ax / aa;
    final day = (cross ? -bx : by) / n - f * ay / aa;
    final dbx = (cross ? -ay : ax) / n - f * bx / bb;
    final dby = (cross ? ax : ay) / n - f * by / bb;
    w.entry(r, a1, dax);
    w.entry(r, a1 + 1, day);
    w.entry(r, a0, -dax);
    w.entry(r, a0 + 1, -day);
    w.entry(r, b1, dbx);
    w.entry(r, b1 + 1, dby);
    w.entry(r, b0, -dbx);
    w.entry(r, b0 + 1, -dby);
  }

  /**
    Signed distance of point p from a line through e0 along d = e1 − e0:
    f = (p − e0)×d / |d|. `pointWeight` scales ∂f/∂p = (dy, −dx)/|d|
    (a midpoint gives each end half). With `axisWeight` 1 the line's own
    terms are added here; symmetric rows add them once via `pointLineAxisTerms`.
   */
  function pointLineRow(w:SketchRowWriter, x:Array<Float>, spec:PointLineRowSpec):Void {
    final e = entity(spec.lineId, spec.owner);
    final e0 = pointVar(e.first);
    final e1 = pointVar(needEntityPoint(e.second, spec.owner));
    final dx = x[e1] - x[e0];
    final dy = x[e1 + 1] - x[e0 + 1];
    final dd = dx * dx + dy * dy;
    final length = Math.sqrt(dd);
    if (length < 1e-12) return;
    w.entry(spec.row, spec.point, spec.pointWeight * dy / length);
    w.entry(spec.row, spec.point + 1, -spec.pointWeight * dx / length);
    if (spec.axisWeight != 0)
      pointLineAxisTerms(w, x, x[spec.point], x[spec.point + 1], spec.lineId, spec.row, spec.owner);
  }

  /** The line's part of ∂f/∂(e0, e1) for f = (p − e0)×d/|d| at a fixed point (px, py). */
  function pointLineAxisTerms(w:SketchRowWriter, x:Array<Float>, px:Float, py:Float, lineId:String, r:Int,
      owner:String):Void {
    final e = entity(lineId, owner);
    final e0 = pointVar(e.first);
    final e1 = pointVar(needEntityPoint(e.second, owner));
    final dx = x[e1] - x[e0];
    final dy = x[e1 + 1] - x[e0 + 1];
    final dd = dx * dx + dy * dy;
    final length = Math.sqrt(dd);
    if (length < 1e-12) return;
    final wx = px - x[e0];
    final wy = py - x[e0 + 1];
    final f = (wx * dy - wy * dx) / length;
    // ∂f/∂d, then d = e1 − e0; w = p − e0 adds −(dy, −dx)/|d| to e0.
    final ddx = -wy / length - f * dx / dd;
    final ddy = wx / length - f * dy / dd;
    w.entry(r, e1, ddx);
    w.entry(r, e1 + 1, ddy);
    w.entry(r, e0, -ddx - dy / length);
    w.entry(r, e0 + 1, -ddy + dx / length);
  }

  /** f = (b − a)·d / |d| for the axis d = e1 − e0. */
  function alongRow(w:SketchRowWriter, x:Array<Float>, a:Int, b:Int, lineId:String, r:Int, owner:String):Void {
    final e = entity(lineId, owner);
    final e0 = pointVar(e.first);
    final e1 = pointVar(needEntityPoint(e.second, owner));
    final dx = x[e1] - x[e0];
    final dy = x[e1 + 1] - x[e0 + 1];
    final dd = dx * dx + dy * dy;
    final length = Math.sqrt(dd);
    if (length < 1e-12) return;
    final vx = x[b] - x[a];
    final vy = x[b + 1] - x[a + 1];
    final f = (vx * dx + vy * dy) / length;
    w.entry(r, b, dx / length);
    w.entry(r, b + 1, dy / length);
    w.entry(r, a, -dx / length);
    w.entry(r, a + 1, -dy / length);
    final ddx = vx / length - f * dx / dd;
    final ddy = vy / length - f * dy / dd;
    w.entry(r, e1, ddx);
    w.entry(r, e1 + 1, ddy);
    w.entry(r, e0, -ddx);
    w.entry(r, e0 + 1, -ddy);
  }

  /** The join's residual rows (see `SketchJoin`), with the ids of the points their gradients are over. */
  function joinRows(c:SketchConstraint, x:Array<Float>):JoinRows {
    final a = entity(c.first, c.id);
    final b = entity(needSecond(c), c.id);
    final joint = needThird(c);
    final endsA = SketchJoin.endsOf(a);
    final endsB = SketchJoin.endsOf(b);
    if (c.kind == "g2" && (a.kind == "conic" || b.kind == "conic"))
      throw layout.invalid("curvature continuity of a conic is not supported yet: use G1", [c.id]);
    if (endsA.length == 0 || endsB.length == 0 || a.id == b.id)
      throw layout.invalid("continuity joins two lines, arcs or splines", [c.id]);
    if (!endsA.contains(joint))
      throw layout.invalid("the joint must be an end of the first curve", [c.id]);
    // The other curve's end is the same point, or one made coincident with it.
    var jointB:Null<String> = endsB.contains(joint) ? joint : null;
    if (jointB == null) {
      for (other in layout.constraintList) {
        if (other.kind == "coincident" && other.second != null) {
          for (end in endsB) {
            if ((other.first == joint && other.second == end) || (other.second == joint && other.first == end))
              jointB = end;
          }
        }
      }
    }
    final foundJointB = jointB;
    if (foundJointB == null)
      throw layout.invalid("the curves do not meet at the joint", [c.id]);
    final ids:Array<String> = [];
    final rows = SketchJoin.rows(c.kind, a, b, joint, foundJointB, function(id:String):Array<Float> return point(id, x),
      ids);
    return JoinRows(rows, ids);
  }

  /** A spline's control points as coordinate lists, with where their variables start in the pose. */
  function splineControls(e:SketchEntity, x:Array<Float>, _owner:String):SplineControls {
    final count = e.controls.length;
    final xs:Array<Float> = [];
    final ys:Array<Float> = [];
    final vars:Array<Int> = [];
    xs.reserve(count);
    ys.reserve(count);
    vars.reserve(count);
    for (id in e.controls) {
      final v = pointVar(id);
      xs.push(x[v]);
      ys.push(x[v + 1]);
      vars.push(v);
    }
    return SplineControls(xs, ys, vars, e.degree);
  }

  function splineFootXY(px:Float, py:Float, e:SketchEntity, x:Array<Float>, owner:String):SplineFoot {
    final controls = splineControls(e, x, owner);
    final hint = splineHints.exists(owner) ? splineHints.get(owner) : -1.0;
    final found = SketchSpline.foot(controls.xs, controls.ys, controls.degree, px, py, hint);
    splineHints.set(owner, found.u);
    return found;
  }

  /** The signed distance of the contact point from the line, as a gradient value over (Sx, Sy, Ax, Ay, Bx, By). */
  function splineTouch(l:Array<Array<Float>>, found:SplineContact):SketchGrad {
    final n = 6;
    final s = [SketchGrad.variable(found.x, 0, n), SketchGrad.variable(found.y, 1, n)];
    final a = [SketchGrad.variable(l[0][0], 2, n), SketchGrad.variable(l[0][1], 3, n)];
    final b = [SketchGrad.variable(l[1][0], 4, n), SketchGrad.variable(l[1][1], 5, n)];
    final tx = b[0].sub(a[0]);
    final ty = b[1].sub(a[1]);
    final length = tx.square().add(ty.square()).sqrt();
    return s[0].sub(a[0]).mul(ty).sub(s[1].sub(a[1]).mul(tx)).div(length);
  }

  /** The row of "point on spline": the signed distance has gradient n for the point and -N_i n for each control point near the foot. */
  function splineOnRow(w:SketchRowWriter, x:Array<Float>, pid:String, e:SketchEntity, owner:String):Void {
    final pv = pointVar(pid);
    final found = splineFootXY(x[pv], x[pv + 1], e, x, owner);
    final controls = splineControls(e, x, owner);
    w.entry(0, pv, found.nx);
    w.entry(0, pv + 1, found.ny);
    for (j in 0...found.weights.length) {
      final v = controls.vars[found.first + j];
      w.entry(0, v, -found.weights[j] * found.nx);
      w.entry(0, v + 1, -found.weights[j] * found.ny);
    }
  }

  function conicFootXY(px:Float, py:Float, e:SketchEntity, x:Array<Float>, owner:String):ConicFoot {
    final sv = pointVar(e.first);
    final pv = pointVar(needEntityPoint(e.second, owner));
    final ev = pointVar(needEntityPoint(e.third, owner));
    final rho = radius(e.id, x, owner);
    final hint = conicHints.exists(owner) ? conicHints.get(owner) : -1.0;
    final found = SketchConic.foot({
      sx: x[sv],
      sy: x[sv + 1],
      px: x[pv],
      py: x[pv + 1],
      ex: x[ev],
      ey: x[ev + 1]
    }, rho, px, py, hint);
    conicHints.set(owner, found.u);
    return found;
  }

  /** The row of "point on conic": the gradient of the signed distance over the point, the three control points and rho. */
  function conicOnRow(w:SketchRowWriter, x:Array<Float>, pid:String, e:SketchEntity, owner:String):Void {
    final pVar = pointVar(pid);
    final found = conicFootXY(x[pVar], x[pVar + 1], e, x, owner);
    final sv = pointVar(e.first);
    final qv = pointVar(needEntityPoint(e.second, owner));
    final ev = pointVar(needEntityPoint(e.third, owner));
    w.entry(0, pVar, found.g[0]);
    w.entry(0, pVar + 1, found.g[1]);
    w.entry(0, sv, found.g[2]);
    w.entry(0, sv + 1, found.g[3]);
    w.entry(0, qv, found.g[4]);
    w.entry(0, qv + 1, found.g[5]);
    w.entry(0, ev, found.g[6]);
    w.entry(0, ev + 1, found.g[7]);
    w.entry(0, radiusVar(e.id), found.g[8]);
  }

  /** The row of "line tangent to conic": the contact point's signed distance from the line, through S, the apex, E and rho. */
  function conicTangentRow(w:SketchRowWriter, x:Array<Float>, lineId:String, conicId:String, owner:String):Void {
    final l = line(lineId, x, owner);
    final le = entity(lineId, owner);
    final o = entity(conicId, owner);
    final s = point(o.first, x);
    final pp = point(needEntityPoint(o.second, owner), x);
    final en = point(needEntityPoint(o.third, owner), x);
    final rho = radius(conicId, x, owner);
    final found = SketchConic.contact({
      sx: s[0],
      sy: s[1],
      px: pp[0],
      py: pp[1],
      ex: en[0],
      ey: en[1]
    }, rho, l[0][0], l[0][1], l[1][0], l[1][1]);
    final g = splineTouch(l, SplineContact(found.u, 0, [], found.x, found.y)).g;
    final a = pointVar(le.first);
    final b = pointVar(needEntityPoint(le.second, owner));
    w.entry(0, a, g[2]);
    w.entry(0, a + 1, g[3]);
    w.entry(0, b, g[4]);
    w.entry(0, b + 1, g[5]);
    final weights = [found.wS, found.wP, found.wE];
    final variables = [
      pointVar(o.first),
      pointVar(needEntityPoint(o.second, owner)),
      pointVar(needEntityPoint(o.third, owner))
    ];
    for (index in 0...3) {
      w.entry(0, variables[index], weights[index] * g[0]);
      w.entry(0, variables[index] + 1, weights[index] * g[1]);
    }
    // The point also moves with the weight, by (P - C) times wW, and the weight with rho.
    w.entry(0, radiusVar(conicId),
      found.wW * SketchConic.weightSlope(rho) * (g[0] * (pp[0] - found.x) + g[1] * (pp[1] - found.y)));
  }

  /** The row of "line tangent to spline": the contact point's signed distance from the line, by the chain rule through the control points. */
  function splineTangentRow(w:SketchRowWriter, x:Array<Float>, lineId:String, splineId:String, owner:String):Void {
    final l = line(lineId, x, owner);
    final e = entity(lineId, owner);
    final s = entity(splineId, owner);
    final controls = splineControls(s, x, owner);
    final found = SketchSpline.contact(controls.xs, controls.ys, controls.degree, l[0][0], l[0][1], l[1][0], l[1][1]);
    final g = splineTouch(l, found).g;
    final a = pointVar(e.first);
    final b = pointVar(needEntityPoint(e.second, owner));
    w.entry(0, a, g[2]);
    w.entry(0, a + 1, g[3]);
    w.entry(0, b, g[4]);
    w.entry(0, b + 1, g[5]);
    for (j in 0...found.weights.length) {
      final v = controls.vars[found.first + j];
      w.entry(0, v, found.weights[j] * g[0]);
      w.entry(0, v + 1, found.weights[j] * g[1]);
    }
  }

  /** The row of `SketchEllipse.onEllipse` for the point at variable `p` and the ellipse `eid`. */
  function ellipseOnRow(w:SketchRowWriter, x:Array<Float>, p:Int, eid:String, owner:String):Void {
    final e = entity(eid, owner);
    final c = pointVar(e.first);
    final m = pointVar(needEntityPoint(e.second, owner));
    final b = radiusVar(eid);
    final g = SketchEllipse.onEllipse(x[p], x[p + 1], x[c], x[c + 1], x[m], x[m + 1], x[b]).g;
    final variables = [p, p + 1, c, c + 1, m, m + 1, b];
    for (k in 0...variables.length)
      w.entry(0, variables[k], g[k]);
  }

  /** The row of `SketchEllipse.tangentLine`, on the stored side of the line (or the one the pose is on). */
  function ellipseTangentRow(w:SketchRowWriter, x:Array<Float>, lineId:String, eid:String, owner:String):Void {
    final l = entity(lineId, owner);
    final e = entity(eid, owner);
    final a = pointVar(l.first);
    final b = pointVar(needEntityPoint(l.second, owner));
    final c = pointVar(e.first);
    final m = pointVar(needEntityPoint(e.second, owner));
    final r = radiusVar(eid);
    final storedSide = tangentSides.get(owner);
    var side:Float = storedSide ?? 1;
    if (storedSide == null) {
      final signed = (x[c] - x[a]) * (x[b + 1] - x[a + 1]) - (x[c + 1] - x[a + 1]) * (x[b] - x[a]);
      side = signed < 0 ? -1 : 1;
    }
    final g = SketchEllipse.tangentLine({
      ax: x[a],
      ay: x[a + 1],
      bx: x[b],
      by: x[b + 1]
    }, {
      cx: x[c],
      cy: x[c + 1],
      mx: x[m],
      my: x[m + 1],
      minor: x[r]
    }, side).g;
    final variables = [a, a + 1, b, b + 1, c, c + 1, m, m + 1, r];
    for (k in 0...variables.length)
      w.entry(0, variables[k], g[k]);
  }

  /** Tangency rows, following the stored side (line-circle) or contact branch (circle-circle). */
  function tangentRow(w:SketchRowWriter, x:Array<Float>, aid:String, bid:String, owner:String):Void {
    final first = entity(aid, owner);
    final second = entity(bid, owner);
    if (first.kind == "conic" || second.kind == "conic") {
      conicTangentRow(w, x, first.kind == "line" ? aid : bid, first.kind == "line" ? bid : aid, owner);
      return;
    }
    if (first.kind == "spline" || second.kind == "spline") {
      splineTangentRow(w, x, first.kind == "line" ? aid : bid, first.kind == "line" ? bid : aid, owner);
      return;
    }
    if ((first.kind == "line" || second.kind == "line") && (first.kind == "ellipse" || first.kind == "ellipseArc"
      || second.kind == "ellipse" || second.kind == "ellipseArc")) {
      ellipseTangentRow(w, x, first.kind == "line" ? aid : bid, first.kind == "line" ? bid : aid, owner);
    } else if (first.kind == "line" || second.kind == "line") {
      final lineId = first.kind == "line" ? aid : bid;
      final circleId = first.kind == "line" ? bid : aid;
      final circle = entity(circleId, owner);
      pointLineRow(w, x, {
        point: pointVar(circle.first),
        pointWeight: 1,
        axisWeight: 1,
        lineId: lineId,
        row: 0,
        owner: owner
      });
      final storedSide = tangentSides.get(owner);
      var side:Float = storedSide ?? 1;
      if (storedSide == null) {
        final e = entity(lineId, owner);
        final c = pointVar(circle.first);
        final e0 = pointVar(e.first);
        final e1 = pointVar(needEntityPoint(e.second, owner));
        final signed = (x[c] - x[e0]) * (x[e1 + 1] - x[e0 + 1]) - (x[c + 1] - x[e0 + 1]) * (x[e1] - x[e0]);
        side = signed < 0 ? -1 : 1;
      }
      w.entry(0, radiusVar(circleId), -side);
    } else {
      distanceRow(w, x, pointVar(first.first), pointVar(second.first), 1);
      final storedBranch = tangentBranches.get(owner);
      final external:Bool = storedBranch ?? true;
      final ra = radiusVar(aid);
      final rb = radiusVar(bid);
      if (external) {
        w.entry(0, ra, -1);
        w.entry(0, rb, -1);
      } else {
        final sign = x[ra] - x[rb] >= 0 ? 1.0 : -1.0;
        w.entry(0, ra, -sign);
        w.entry(0, rb, sign);
      }
    }
  }

  /** f = r · sweep: ∂/∂r = sweep, and the sweep's angle between the radius vectors u = start − centre and v = end − centre. */
  function arcLengthRow(w:SketchRowWriter, x:Array<Float>, id:String, owner:String):Void {
    final e = entity(id, owner);
    final measured = arcSweep(id, x, owner);
    final c = pointVar(e.first);
    final s = pointVar(needEntityPoint(e.second, owner));
    final t = pointVar(needEntityPoint(e.third, owner));
    final r = radiusVar(id);
    final ux = x[s] - x[c];
    final uy = x[s + 1] - x[c + 1];
    final vx = x[t] - x[c];
    final vy = x[t + 1] - x[c + 1];
    final crossValue = ux * vy - uy * vx;
    final dotValue = ux * vx + uy * vy;
    final norm = crossValue * crossValue + dotValue * dotValue;
    if (norm < 1e-24) return;
    final radiusValue = x[r];
    final sign = measured.direction * radiusValue;
    final dux = (dotValue * vy - crossValue * vx) / norm;
    final duy = (-dotValue * vx - crossValue * vy) / norm;
    final dvx = (-dotValue * uy - crossValue * ux) / norm;
    final dvy = (dotValue * ux - crossValue * uy) / norm;
    w.entry(0, r, measured.sweep);
    w.entry(0, s, sign * dux);
    w.entry(0, s + 1, sign * duy);
    w.entry(0, t, sign * dvx);
    w.entry(0, t + 1, sign * dvy);
    w.entry(0, c, -sign * (dux + dvx));
    w.entry(0, c + 1, -sign * (duy + dvy));
  }

  static inline function distXY(ax:Float, ay:Float, bx:Float, by:Float):Float {
    final dx = ax - bx;
    final dy = ay - by;
    return Math.sqrt(dx * dx + dy * dy);
  }
  static inline function dotXY(ax:Float, ay:Float, bx:Float, by:Float):Float return ax * bx + ay * by;
  static inline function crossXY(ax:Float, ay:Float, bx:Float, by:Float):Float return ax * by - ay * bx;
}

private typedef PointLineRowSpec = {
  point:Int,
  pointWeight:Float,
  axisWeight:Float,
  lineId:String,
  row:Int,
  owner:String
}

private class JoinRows {

  public function new(public final rows:Array<SketchGrad>, public final ids:Array<String>) {}
}
