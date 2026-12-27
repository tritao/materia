package cadkit.sketch;

import cadkit.solve.SparseRow;

/**
  Each sketch constraint kind's residual and analytic Jacobian block, side by
  side in meaning: `residuals` and `rows` walk the same constraints in the
  same order. Constraint subsets and shape-only evaluation are arguments, and
  rows go through a `SketchRowWriter`, so nothing depends on hidden state
  beyond the tangent sides and branches fixed once per solve.
 */
class SketchEquations {
  final layout:SketchLayout;
  final tangentBranches:Map<String, Bool> = new Map();
  final tangentSides:Map<String, Float> = new Map();
  /** Where each point-on-spline constraint last found its nearest point, so the next evaluation starts there. */
  final splineHints:Map<String, Float> = new Map();
  final conicHints:Map<String, Float> = new Map();

  public function new(layout:SketchLayout) {
    this.layout = layout;
  }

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
      var kind = layout.constraintList[index].kind;
      if (!shapeOnly || isShapeConstraint(kind))
        total += rowCount(kind);
    }
    var values:Array<Float> = [];
    var owners:Array<String> = [];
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
      var c = layout.constraintList[index];
      if (constraintIndex++ % 16 == 0)
        layout.checkCancelled();
      if (shapeOnly && !isShapeConstraint(c.kind))
        continue;
      var before = values.length;
      switch (c.kind) {
        case "fixed":
          var p = pointVar(c.first);
          var authored = needPoint(c.first, c.id);
          values.push(x[p] - authored.x);
          values.push(x[p + 1] - authored.y);
        case "coincident":
          var a = pointVar(c.first), b = pointVar(needSecond(c));
          values.push(x[a] - x[b]);
          values.push(x[a + 1] - x[b + 1]);
        case "horizontal":
          var e = lineEntity(c.first, c.id);
          var a = pointVar(e.first), b = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[b + 1] - x[a + 1]);
        case "vertical":
          var e = lineEntity(c.first, c.id);
          var a = pointVar(e.first), b = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[b] - x[a]);
        case "distance":
          var a = pointVar(c.first), b = pointVar(needSecond(c));
          values.push(distXY(x[a], x[a + 1], x[b], x[b + 1]) - c.value);
        case "radius":
          values.push(radius(c.first, x, c.id) - c.value);
        case "equal":
          values.push(measureXY(c.first, x, c.id) - measureXY(needSecond(c), x, c.id));
        case "parallel":
          var e1 = lineEntity(c.first, c.id), e2 = lineEntity(needSecond(c), c.id);
          var a0 = pointVar(e1.first), a1 = pointVar(needEntityPoint(e1.second, c.id));
          var b0 = pointVar(e2.first), b1 = pointVar(needEntityPoint(e2.second, c.id));
          var ax = x[a1] - x[a0], ay = x[a1 + 1] - x[a0 + 1];
          var bx = x[b1] - x[b0], by = x[b1 + 1] - x[b0 + 1];
          values.push(crossXY(ax, ay, bx, by) / lengthsXY(ax, ay, bx, by, c.id));
        case "perpendicular":
          var e1 = lineEntity(c.first, c.id), e2 = lineEntity(needSecond(c), c.id);
          var a0 = pointVar(e1.first), a1 = pointVar(needEntityPoint(e1.second, c.id));
          var b0 = pointVar(e2.first), b1 = pointVar(needEntityPoint(e2.second, c.id));
          var ax = x[a1] - x[a0], ay = x[a1 + 1] - x[a0 + 1];
          var bx = x[b1] - x[b0], by = x[b1 + 1] - x[b0 + 1];
          values.push(dotXY(ax, ay, bx, by) / lengthsXY(ax, ay, bx, by, c.id));
        case "angle":
          var e1 = lineEntity(c.first, c.id), e2 = lineEntity(needSecond(c), c.id);
          var a0 = pointVar(e1.first), a1 = pointVar(needEntityPoint(e1.second, c.id));
          var b0 = pointVar(e2.first), b1 = pointVar(needEntityPoint(e2.second, c.id));
          var ax = x[a1] - x[a0], ay = x[a1 + 1] - x[a0 + 1];
          var bx = x[b1] - x[b0], by = x[b1 + 1] - x[b0 + 1];
          var scale = lengthsXY(ax, ay, bx, by, c.id);
          values.push(dotXY(ax, ay, bx, by) / scale - Math.cos(c.value));
          values.push(crossXY(ax, ay, bx, by) / scale - Math.sin(c.value));
        case "concentric":
          var a = centerVar(c.first, c.id), b = centerVar(needSecond(c), c.id);
          values.push(x[a] - x[b]);
          values.push(x[a + 1] - x[b + 1]);
        case "pointOn": pointOn(c.first, needSecond(c), x, c.id, values);
        case "tangent": tangent(c.first, needSecond(c), x, c.id, values);
        case "symmetric": symmetry(c.first, needSecond(c), needThird(c), x, c.id, values);
        case "horizontalDistance":
          var b = pointVar(needSecond(c)), a = pointVar(c.first);
          values.push(x[b] - x[a] - c.value);
        case "verticalDistance":
          var b = pointVar(needSecond(c)), a = pointVar(c.first);
          values.push(x[b + 1] - x[a + 1] - c.value);
        case "lineDistance": values.push(lineSide(c.first, needSecond(c), x, c.id) - c.value);
        case "diameter": values.push(2 * radius(c.first, x, c.id) - c.value);
        case "arcLength": values.push(radius(c.first, x, c.id) * arcSweep(c.first, x, c.id).sweep - c.value);
        case "midpoint":
          var e = lineEntity(needSecond(c), c.id);
          var e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, c.id)), p = pointVar(c.first);
          values.push(x[p] - (x[e0] + x[e1]) / 2);
          values.push(x[p + 1] - (x[e0 + 1] + x[e1 + 1]) / 2);
        case "collinear":
          var e = lineEntity(needSecond(c), c.id);
          var o0 = pointVar(e.first), o1 = pointVar(needEntityPoint(e.second, c.id));
          values.push(lineSideXY(x[o0], x[o0 + 1], c.first, x, c.id));
          values.push(lineSideXY(x[o1], x[o1 + 1], c.first, x, c.id));
        case "pointSymmetric":
          var a = pointVar(c.first), b = pointVar(needSecond(c)), m = pointVar(needThird(c));
          values.push(x[a] + x[b] - 2 * x[m]);
          values.push(x[a + 1] + x[b + 1] - 2 * x[m + 1]);
        case "g1", "g2":
          var joined = joinRows(c, x);
          for (joinIndex in 0...joined.rows.length)
            values.push(joined.rows[joinIndex].v * (joinIndex == 1 ? layout.normalizationScale : 1.0));
        case "ellipseStart", "ellipseEnd":
          var e = entity(c.first, c.id);
          var p = pointVar(needEntityPoint(c.kind == "ellipseStart" ? e.third : e.fourth, c.id));
          var o = pointVar(e.first), m = pointVar(needEntityPoint(e.second, c.id));
          values.push(SketchEllipse.onEllipse(x[p], x[p + 1], x[o], x[o + 1], x[m], x[m + 1],
            radius(c.first, x, c.id)).v);
        case "translated":
          var a = pointVar(c.first), b = pointVar(needSecond(c));
          var e = lineEntity(needThird(c), c.id);
          var v0 = pointVar(e.first), v1 = pointVar(needEntityPoint(e.second, c.id));
          values.push(x[a] - x[b] - (x[v1] - x[v0]));
          values.push(x[a + 1] - x[b + 1] - (x[v1 + 1] - x[v0 + 1]));
        case "rotated":
          var a = pointVar(c.first), b = pointVar(needSecond(c)), m = pointVar(needThird(c));
          var cs = Math.cos(c.value), sn = Math.sin(c.value), dx = x[b] - x[m], dy = x[b + 1] - x[m + 1];
          values.push(x[a] - x[m] - (cs * dx - sn * dy));
          values.push(x[a + 1] - x[m + 1] - (sn * dx + cs * dy));
        case "arcStart", "arcEnd":
          var arc = entity(c.first, c.id);
          var p = pointVar(needEntityPoint(c.kind == "arcStart" ? arc.second : arc.third, c.id));
          var o = pointVar(arc.first);
          values.push(distXY(x[p], x[p + 1], x[o], x[o + 1]) - radius(c.first, x, c.id));
        default: throw layout.invalid("unsupported constraint kind: " + c.kind, [c.id]);
      }
      if (hasLinearResidual(c.kind)) {
        for (valueIndex in before...values.length)
          values[valueIndex] /= layout.normalizationScale;
      }
      for (_ in before...values.length) owners.push(c.id);
    }
    return new SketchResidualSet(values:, owners:);
  }

  function point(id:String, x:Array<Float>):Array<Float> {
    var found = layout.pointIndex.get(id);
    if (found == null) throw layout.invalid("missing point: " + id, [id]);
    final i:Int = found;
    return [x[i], x[i + 1]];
  }
  function needPoint(id:String, owner:String):SketchPoint {
    var p = layout.points.get(id);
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
    var e = layout.entities.get(id);
    if (e == null) throw layout.invalid("missing entity: " + id, [owner]);
    return e;
  }
  function lineEntity(id:String, owner:String):SketchEntity {
    var e = entity(id, owner);
    if (e.kind != "line") throw layout.invalid("constraint requires a line", [owner]);
    return e;
  }
  function line(id:String, x:Array<Float>, owner:String):Array<Array<Float>> {
    var e = lineEntity(id, owner);
    return [point(e.first, x), point(needEntityPoint(e.second, owner), x)];
  }
  function centerVar(id:String, owner:String):Int {
    var e = entity(id, owner);
    if (e.kind == "line") throw layout.invalid("constraint requires a circle or arc", [owner]);
    return pointVar(e.first);
  }
  function radius(id:String, x:Array<Float>, owner:String):Float {
    var found = layout.radiusIndex.get(id);
    if (found == null) throw layout.invalid("constraint requires a circle or arc", [owner]);
    final i:Int = found;
    return x[i];
  }
  function measureXY(id:String, x:Array<Float>, owner:String):Float {
    var e = entity(id, owner);
    if (e.kind == "line") {
      var a = pointVar(e.first), b = pointVar(needEntityPoint(e.second, owner));
      return distXY(x[a], x[a + 1], x[b], x[b + 1]);
    }
    return radius(id, x, owner);
  }
  function lengthsXY(ax:Float, ay:Float, bx:Float, by:Float, owner:String):Float {
    var v = Math.sqrt(dotXY(ax, ay, ax, ay) * dotXY(bx, by, bx, by));
    if (v < 1e-12) throw layout.invalid("collapsed line in constraint", [owner]);
    return v;
  }
  /** The signed perpendicular distance of point `pid` from line `lineId`: (p − a)×d / |d|, positive on the right of the line's direction. */
  function lineSide(pid:String, lineId:String, x:Array<Float>, owner:String):Float {
    var p = pointVar(pid);
    return lineSideXY(x[p], x[p + 1], lineId, x, owner);
  }

  function lineSideXY(px:Float, py:Float, lineId:String, x:Array<Float>, owner:String):Float {
    var e = lineEntity(lineId, owner);
    var e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, owner));
    var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1], length = Math.sqrt(dotXY(dx, dy, dx, dy));
    if (length < 1e-12) throw layout.invalid("collapsed line in constraint", [owner]);
    return crossXY(px - x[e0], py - x[e0 + 1], dx, dy) / length;
  }

  /**
    An arc's sweep from its start point to its end point, in (0, 2π], in the arc's own direction, and the
    raw angle between the two radius vectors the derivative uses. `direction` is +1 counterclockwise, −1 clockwise.
   */
  function arcSweep(id:String, x:Array<Float>, owner:String):{sweep:Float, direction:Float} {
    var e = entity(id, owner);
    if (e.kind != "arc" || e.second == null || e.third == null) {
      throw layout.invalid("an arc length measures an arc",
        [owner]);
    }
    var c = pointVar(e.first), s = pointVar(e.second), t = pointVar(e.third);
    var ux = x[s] - x[c], uy = x[s + 1] - x[c + 1], vx = x[t] - x[c], vy = x[t + 1] - x[c + 1];
    var turn = Math.atan2(crossXY(ux, uy, vx, vy), dotXY(ux, uy, vx, vy));
    var direction = e.clockwise ? -1.0 : 1.0;
    var sweep = direction * turn;
    while (sweep <= 1e-12) sweep += 2 * Math.PI;
    return {sweep: sweep, direction: direction};
  }

  function pointOn(pid:String, eid:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    var p = pointVar(pid);
    var px = x[p], py = x[p + 1];
    var e = entity(eid, owner);
    if (e.kind == "line") {
      var e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, owner));
      var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1];
      out.push(crossXY(px - x[e0], py - x[e0 + 1], dx, dy) / Math.sqrt(dotXY(dx, dy, dx, dy)));
    } else if (e.kind == "spline") out.push(splineFootXY(px, py, e, x, owner).r);
    else if (e.kind == "conic") out.push(conicFootXY(px, py, e, x, owner).r);
    else if (e.kind == "ellipse" || e.kind == "ellipseArc") {
      var c = pointVar(e.first), m = pointVar(needEntityPoint(e.second, owner));
      out.push(SketchEllipse.onEllipse(px, py, x[c], x[c + 1], x[m], x[m + 1], radius(eid, x, owner)).v);
    } else {
      var o = centerVar(eid, owner);
      out.push(distXY(px, py, x[o], x[o + 1]) - radius(eid, x, owner));
    }
  }
  function tangent(aid:String, bid:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    var first = entity(aid, owner);
    var second = entity(bid, owner);
    if (first.kind == "line" && second.kind == "line")
      throw layout.invalid("line-line tangency is unsupported", [owner]);
    if (first.kind == "conic" || second.kind == "conic") {
      if (first.kind == "line" || second.kind == "line") {
        var lineId = first.kind == "line" ? aid : bid, conicId = first.kind == "line" ? bid : aid;
        var l = line(lineId, x, owner), o = entity(conicId, owner);
        var s = point(o.first, x),
          pp = point(needEntityPoint(o.second, owner), x),
          e = point(needEntityPoint(o.third, owner), x),
          rho = radius(conicId, x, owner);
        var found = SketchConic.contact(s[0], s[1], pp[0], pp[1], e[0], e[1], rho, l[0][0], l[0][1], l[1][0], l[1][1]);
        out.push(splineTouch(l, new SplineContact(found.u, 0, [], found.x, found.y)).v);
        return;
      }
      throw layout.invalid("tangency of a conic is supported with a line only", [owner]);
    }
    if (first.kind == "spline" || second.kind == "spline") {
      if (first.kind == "line" || second.kind == "line") {
        var lineId = first.kind == "line" ? aid : bid, splineId = first.kind == "line" ? bid : aid;
        var l = line(lineId, x, owner), controls = splineControls(entity(splineId, owner), x, owner);
        var found = SketchSpline.contact(controls.xs, controls.ys, controls.degree, l[0][0], l[0][1], l[1][0], l[1][1]);
        out.push(splineTouch(l, found).v);
        return;
      }
      throw layout.invalid("tangency of a spline is supported with a line only", [owner]);
    }
    if (first.kind == "line" || second.kind == "line") {
      var lineId = first.kind == "line" ? aid : bid;
      var circleId = first.kind == "line" ? bid : aid;
      var le = lineEntity(lineId, owner);
      var e0 = pointVar(le.first), e1 = pointVar(needEntityPoint(le.second, owner));
      var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1];
      var cc = centerVar(circleId, owner);
      var signedDistance = crossXY(x[cc] - x[e0], x[cc + 1] - x[e0 + 1], dx, dy)
        / Math.sqrt(dotXY(dx, dy, dx, dy));
      var storedSide = tangentSides.get(owner);
      var side:Float = storedSide ?? (signedDistance < 0 ? -1 : 1);
      var round = entity(circleId, owner);
      if (round.kind == "ellipse" || round.kind == "ellipseArc") {
        var m = pointVar(needEntityPoint(round.second, owner));
        out.push(SketchEllipse.tangentLine(x[e0], x[e0 + 1], x[e1], x[e1 + 1], x[cc], x[cc + 1],
          x[m], x[m + 1], radius(circleId, x, owner), side).v);
      } else {
        out.push(signedDistance - side * radius(circleId, x, owner));
      }
    } else {
      if (first.kind == "ellipse" || first.kind == "ellipseArc" || second.kind == "ellipse"
        || second.kind == "ellipseArc") {
        throw layout.invalid("tangency of an ellipse is supported with a line only", [owner]);
      }
      var ca = centerVar(aid, owner), cb = centerVar(bid, owner);
      var separation = distXY(x[ca], x[ca + 1], x[cb], x[cb + 1]);
      var firstRadius = radius(aid, x, owner);
      var secondRadius = radius(bid, x, owner);
      var storedBranch = tangentBranches.get(owner);
      var external:Bool = storedBranch ?? true;
      out.push(external
        ? separation - (firstRadius + secondRadius) : separation - Math.abs(firstRadius - secondRadius));
    }
  }

  /** Fixes each tangency's line side or contact branch from pose `x`; residuals and rows then keep them. */
  public function fixTangentBranches(x:Array<Float>):Void {
    for (constraint in layout.constraintList) {
      if (constraint.kind != "tangent")
        continue;
      var second = needSecond(constraint);
      var firstEntity = entity(constraint.first, constraint.id);
      var secondEntity = entity(second, constraint.id);
      if (firstEntity.kind == "spline" || secondEntity.kind == "spline")
        continue;
      if (firstEntity.kind == "line" || secondEntity.kind == "line") {
        var lineId = firstEntity.kind == "line" ? constraint.first : second;
        var circleId = firstEntity.kind == "line" ? second : constraint.first;
        var le = lineEntity(lineId, constraint.id);
        var e0 = pointVar(le.first), e1 = pointVar(needEntityPoint(le.second, constraint.id));
        var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1];
        var cc = centerVar(circleId, constraint.id);
        var signedDistance = crossXY(x[cc] - x[e0], x[cc + 1] - x[e0 + 1], dx, dy)
          / Math.sqrt(dotXY(dx, dy, dx, dy));
        tangentSides.set(constraint.id, signedDistance < 0 ? -1 : 1);
      } else {
        var ca = centerVar(constraint.first, constraint.id), cb = centerVar(second, constraint.id);
        var separation = distXY(x[ca], x[ca + 1], x[cb], x[cb + 1]);
        var firstRadius = radius(constraint.first, x, constraint.id);
        var secondRadius = radius(second, x, constraint.id);
        var externalResidual = Math.abs(separation - (firstRadius + secondRadius));
        var internalResidual = Math.abs(separation - Math.abs(firstRadius - secondRadius));
        tangentBranches.set(constraint.id, externalResidual <= internalResidual);
      }
    }
  }

  function symmetry(pa:String, pb:String, axis:String, x:Array<Float>, owner:String, out:Array<Float>):Void {
    var a = pointVar(pa), b = pointVar(pb);
    var le = lineEntity(axis, owner);
    var e0 = pointVar(le.first), e1 = pointVar(needEntityPoint(le.second, owner));
    var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1];
    var dd = dotXY(dx, dy, dx, dy);
    if (dd < 1e-12) throw layout.invalid("collapsed symmetry axis", [owner]);
    var midX = (x[a] + x[b]) / 2, midY = (x[a + 1] + x[b + 1]) / 2;
    var length = Math.sqrt(dd);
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
    var row = 0, constraintIndex = 0;
    for (index in constraints) {
      var c = layout.constraintList[index];
      if (constraintIndex++ % 16 == 0)
        layout.checkCancelled();
      if (shapeOnly && !isShapeConstraint(c.kind))
        continue;
      w.begin(row, hasLinearResidual(c.kind) ? 1.0 : layout.normalizationScale);
      switch (c.kind) {
        case "fixed":
          var p = pointVar(c.first);
          w.entry(0, p, 1);
          w.entry(1, p + 1, 1);
          row += 2;
        case "coincident", "concentric":
          var a = c.kind == "coincident" ? pointVar(c.first) : pointVar(entity(c.first, c.id).first);
          var b = c.kind == "coincident" ? pointVar(needSecond(c)) : pointVar(entity(needSecond(c), c.id).first);
          w.entry(0, a, 1);
          w.entry(0, b, -1);
          w.entry(1, a + 1, 1);
          w.entry(1, b + 1, -1);
          row += 2;
        case "horizontal", "vertical":
          var e = entity(c.first, c.id), offset = c.kind == "horizontal" ? 1 : 0;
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
          var e = entity(needSecond(c), c.id);
          if (e.kind == "line")
            pointLineRow(w, x, pointVar(c.first), 1, 1, needSecond(c), 0, c.id);
          else if (e.kind == "spline")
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
          var a = pointVar(c.first), b = pointVar(needSecond(c));
          // Row 0: the midpoint lies on the axis; each point carries half the weight.
          pointLineRow(w, x, a, 0.5, 0, needThird(c), 0, c.id);
          pointLineRow(w, x, b, 0.5, 0, needThird(c), 0, c.id);
          pointLineAxisTerms(w, x, (x[a] + x[b]) / 2, (x[a + 1] + x[b + 1]) / 2, needThird(c), 0, c.id);
          // Row 1: (b − a)·d / |d| = 0.
          alongRow(w, x, a, b, needThird(c), 1, c.id);
          row += 2;
        case "horizontalDistance", "verticalDistance":
          var offset = c.kind == "horizontalDistance" ? 0 : 1;
          w.entry(0, pointVar(needSecond(c)) + offset, 1);
          w.entry(0, pointVar(c.first) + offset, -1);
          row += 1;
        case "lineDistance":
          pointLineRow(w, x, pointVar(c.first), 1, 1, needSecond(c), 0, c.id);
          row += 1;
        case "diameter":
          w.entry(0, radiusVar(c.first), 2);
          row += 1;
        case "arcLength":
          arcLengthRow(w, x, c.first, c.id);
          row += 1;
        case "midpoint":
          var e = entity(needSecond(c), c.id),
            p = pointVar(c.first),
            a = pointVar(e.first),
            b = pointVar(needEntityPoint(e.second, c.id));
          for (axis in 0...2) {
            w.entry(axis, p + axis, 1);
            w.entry(axis, a + axis, -0.5);
            w.entry(axis, b + axis, -0.5);
          }
          row += 2;
        case "collinear":
          var other = entity(needSecond(c), c.id);
          pointLineRow(w, x, pointVar(other.first), 1, 1, c.first, 0, c.id);
          pointLineRow(w, x, pointVar(needEntityPoint(other.second, c.id)), 1, 1, c.first, 1, c.id);
          row += 2;
        case "pointSymmetric":
          var a = pointVar(c.first), b = pointVar(needSecond(c)), m = pointVar(needThird(c));
          for (axis in 0...2) {
            w.entry(axis, a + axis, 1);
            w.entry(axis, b + axis, 1);
            w.entry(axis, m + axis, -2);
          }
          row += 2;
        case "translated":
          var a = pointVar(c.first),
            b = pointVar(needSecond(c)),
            e = entity(needThird(c), c.id),
            s0 = pointVar(e.first),
            s1 = pointVar(needEntityPoint(e.second, c.id));
          for (axis in 0...2) {
            w.entry(axis, a + axis, 1);
            w.entry(axis, b + axis, -1);
            w.entry(axis, s1 + axis, -1);
            w.entry(axis, s0 + axis, 1);
          }
          row += 2;
        case "rotated":
          var a = pointVar(c.first), b = pointVar(needSecond(c)), m = pointVar(needThird(c));
          var cs = Math.cos(c.value), sn = Math.sin(c.value);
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
          var joined = joinRows(c, x);
          for (joinIndex in 0...joined.rows.length) {
            // The curvature row has units of 1/length: it is made dimensionless with the scale, once for the residual and once more for the scaled variables.
            var factor = joinIndex == 1 ? layout.normalizationScale : 1.0;
            for (k in 0...joined.ids.length) {
              var v = pointVar(joined.ids[k]);
              w.entry(joinIndex, v, joined.rows[joinIndex].g[2 * k] * factor);
              w.entry(joinIndex, v + 1, joined.rows[joinIndex].g[2 * k + 1] * factor);
            }
          }
          row += c.kind == "g2" ? 2 : 1;
        case "ellipseStart", "ellipseEnd":
          var e = entity(c.first, c.id);
          ellipseOnRow(w, x, pointVar(needEntityPoint(c.kind == "ellipseStart" ? e.third : e.fourth, c.id)), c.first,
            c.id);
          row += 1;
        case "arcStart", "arcEnd":
          // f = |end − centre| − r: the end point on the arc's circle.
          var arc = entity(c.first, c.id);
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
    var found = layout.pointIndex.get(id);
    if (found == null) throw layout.invalid("missing point: " + id, [id]);
    return found;
  }

  function radiusVar(id:String):Int {
    var found = layout.radiusIndex.get(id);
    if (found == null) throw layout.invalid("constraint requires a circle or arc", [id]);
    return found;
  }

  /** f = |a − b| (times `sign`): ∂f/∂a = (a − b)/|a − b|, ∂f/∂b = −∂f/∂a. */
  function distanceRow(w:SketchRowWriter, x:Array<Float>, a:Int, b:Int, sign:Float):Void {
    var dx = x[a] - x[b], dy = x[a + 1] - x[b + 1], length = Math.sqrt(dx * dx + dy * dy);
    if (length == 0) return;
    w.entry(0, a, sign * dx / length);
    w.entry(0, a + 1, sign * dy / length);
    w.entry(0, b, -sign * dx / length);
    w.entry(0, b + 1, -sign * dy / length);
  }

  /** A line's length or a circle's radius, times `sign`. */
  function measureRow(w:SketchRowWriter, x:Array<Float>, id:String, sign:Float, owner:String):Void {
    var e = entity(id, owner);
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
    var e1 = entity(first, owner), e2 = entity(second, owner);
    var a0 = pointVar(e1.first),
      a1 = pointVar(needEntityPoint(e1.second, owner)),
      b0 = pointVar(e2.first),
      b1 = pointVar(needEntityPoint(e2.second, owner));
    var ax = x[a1] - x[a0], ay = x[a1 + 1] - x[a0 + 1], bx = x[b1] - x[b0], by = x[b1 + 1] - x[b0 + 1];
    var aa = ax * ax + ay * ay, bb = bx * bx + by * by, n = Math.sqrt(aa * bb);
    if (n < 1e-12) return;
    var f = (cross ? ax * by - ay * bx : ax * bx + ay * by) / n;
    var dax = (cross ? by : bx) / n - f * ax / aa, day = (cross ? -bx : by) / n - f * ay / aa;
    var dbx = (cross ? -ay : ax) / n - f * bx / bb, dby = (cross ? ax : ay) / n - f * by / bb;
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
  function pointLineRow(w:SketchRowWriter, x:Array<Float>, p:Int, pointWeight:Float, axisWeight:Float, lineId:String,
      r:Int,
      owner:String):Void {
    var e = entity(lineId, owner), e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, owner));
    var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1], dd = dx * dx + dy * dy, length = Math.sqrt(dd);
    if (length < 1e-12) return;
    w.entry(r, p, pointWeight * dy / length);
    w.entry(r, p + 1, -pointWeight * dx / length);
    if (axisWeight != 0)
      pointLineAxisTerms(w, x, x[p], x[p + 1], lineId, r, owner);
  }

  /** The line's part of ∂f/∂(e0, e1) for f = (p − e0)×d/|d| at a fixed point (px, py). */
  function pointLineAxisTerms(w:SketchRowWriter, x:Array<Float>, px:Float, py:Float, lineId:String, r:Int,
      owner:String):Void {
    var e = entity(lineId, owner), e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, owner));
    var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1], dd = dx * dx + dy * dy, length = Math.sqrt(dd);
    if (length < 1e-12) return;
    var wx = px - x[e0], wy = py - x[e0 + 1];
    var f = (wx * dy - wy * dx) / length;
    // ∂f/∂d, then d = e1 − e0; w = p − e0 adds −(dy, −dx)/|d| to e0.
    var ddx = -wy / length - f * dx / dd, ddy = wx / length - f * dy / dd;
    w.entry(r, e1, ddx);
    w.entry(r, e1 + 1, ddy);
    w.entry(r, e0, -ddx - dy / length);
    w.entry(r, e0 + 1, -ddy + dx / length);
  }

  /** f = (b − a)·d / |d| for the axis d = e1 − e0. */
  function alongRow(w:SketchRowWriter, x:Array<Float>, a:Int, b:Int, lineId:String, r:Int, owner:String):Void {
    var e = entity(lineId, owner), e0 = pointVar(e.first), e1 = pointVar(needEntityPoint(e.second, owner));
    var dx = x[e1] - x[e0], dy = x[e1 + 1] - x[e0 + 1], dd = dx * dx + dy * dy, length = Math.sqrt(dd);
    if (length < 1e-12) return;
    var vx = x[b] - x[a], vy = x[b + 1] - x[a + 1], f = (vx * dx + vy * dy) / length;
    w.entry(r, b, dx / length);
    w.entry(r, b + 1, dy / length);
    w.entry(r, a, -dx / length);
    w.entry(r, a + 1, -dy / length);
    var ddx = vx / length - f * dx / dd, ddy = vy / length - f * dy / dd;
    w.entry(r, e1, ddx);
    w.entry(r, e1 + 1, ddy);
    w.entry(r, e0, -ddx);
    w.entry(r, e0 + 1, -ddy);
  }

  /** The join's residual rows (see `SketchJoin`), with the ids of the points their gradients are over. */
  function joinRows(c:SketchConstraint, x:Array<Float>):JoinRows {
    var a = entity(c.first, c.id), b = entity(needSecond(c), c.id), joint = needThird(c);
    var endsA = SketchJoin.endsOf(a), endsB = SketchJoin.endsOf(b);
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
    var ids:Array<String> = [];
    var rows = SketchJoin.rows(c.kind, a, b, joint, foundJointB, function(id:String):Array<Float> return point(id, x),
      ids);
    return new JoinRows(rows, ids);
  }

  /** A spline's control points as coordinate lists, with where their variables start in the pose. */
  function splineControls(e:SketchEntity, x:Array<Float>, _owner:String):SplineControls {
    var count = e.controls.length;
    var xs:Array<Float> = [], ys:Array<Float> = [], vars:Array<Int> = [];
    xs.reserve(count);
    ys.reserve(count);
    vars.reserve(count);
    for (id in e.controls) {
      var v = pointVar(id);
      xs.push(x[v]);
      ys.push(x[v + 1]);
      vars.push(v);
    }
    return new SplineControls(xs, ys, vars, e.degree);
  }

  function splineFootXY(px:Float, py:Float, e:SketchEntity, x:Array<Float>, owner:String):SplineFoot {
    var controls = splineControls(e, x, owner);
    var hint = splineHints.exists(owner) ? splineHints.get(owner) : -1.0;
    var found = SketchSpline.foot(controls.xs, controls.ys, controls.degree, px, py, hint);
    splineHints.set(owner, found.u);
    return found;
  }

  /** The signed distance of the contact point from the line, as a gradient value over (Sx, Sy, Ax, Ay, Bx, By). */
  function splineTouch(l:Array<Array<Float>>, found:SplineContact):SketchGrad {
    var n = 6;
    var s = [SketchGrad.variable(found.x, 0, n), SketchGrad.variable(found.y, 1, n)];
    var a = [SketchGrad.variable(l[0][0], 2, n), SketchGrad.variable(l[0][1], 3, n)];
    var b = [SketchGrad.variable(l[1][0], 4, n), SketchGrad.variable(l[1][1], 5, n)];
    var tx = b[0].sub(a[0]), ty = b[1].sub(a[1]);
    var length = tx.square().add(ty.square()).sqrt();
    return s[0].sub(a[0]).mul(ty).sub(s[1].sub(a[1]).mul(tx)).div(length);
  }

  /** The row of "point on spline": the signed distance has gradient n for the point and -N_i n for each control point near the foot. */
  function splineOnRow(w:SketchRowWriter, x:Array<Float>, pid:String, e:SketchEntity, owner:String):Void {
    var pv = pointVar(pid);
    var found = splineFootXY(x[pv], x[pv + 1], e, x, owner), controls = splineControls(e, x, owner);
    w.entry(0, pv, found.nx);
    w.entry(0, pv + 1, found.ny);
    for (j in 0...found.weights.length) {
      var v = controls.vars[found.first + j];
      w.entry(0, v, -found.weights[j] * found.nx);
      w.entry(0, v + 1, -found.weights[j] * found.ny);
    }
  }

  function conicFootXY(px:Float, py:Float, e:SketchEntity, x:Array<Float>, owner:String):ConicFoot {
    var sv = pointVar(e.first),
      pv = pointVar(needEntityPoint(e.second, owner)),
      ev = pointVar(needEntityPoint(e.third, owner)),
      rho = radius(e.id, x, owner);
    var hint = conicHints.exists(owner) ? conicHints.get(owner) : -1.0;
    var found = SketchConic.foot(x[sv], x[sv + 1], x[pv], x[pv + 1], x[ev], x[ev + 1], rho, px, py, hint);
    conicHints.set(owner, found.u);
    return found;
  }

  /** The row of "point on conic": the gradient of the signed distance over the point, the three control points and rho. */
  function conicOnRow(w:SketchRowWriter, x:Array<Float>, pid:String, e:SketchEntity, owner:String):Void {
    var pVar = pointVar(pid);
    var found = conicFootXY(x[pVar], x[pVar + 1], e, x, owner);
    var sv = pointVar(e.first);
    var qv = pointVar(needEntityPoint(e.second, owner));
    var ev = pointVar(needEntityPoint(e.third, owner));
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
    var l = line(lineId, x, owner), le = entity(lineId, owner), o = entity(conicId, owner);
    var s = point(o.first, x),
      pp = point(needEntityPoint(o.second, owner), x),
      en = point(needEntityPoint(o.third, owner), x),
      rho = radius(conicId, x, owner);
    var found = SketchConic.contact(s[0], s[1], pp[0], pp[1], en[0], en[1], rho, l[0][0], l[0][1], l[1][0], l[1][1]);
    var g = splineTouch(l, new SplineContact(found.u, 0, [], found.x, found.y)).g;
    var a = pointVar(le.first), b = pointVar(needEntityPoint(le.second, owner));
    w.entry(0, a, g[2]);
    w.entry(0, a + 1, g[3]);
    w.entry(0, b, g[4]);
    w.entry(0, b + 1, g[5]);
    var weights = [found.wS, found.wP, found.wE],
      variables = [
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
    var l = line(lineId, x, owner),
      e = entity(lineId, owner),
      s = entity(splineId, owner),
      controls = splineControls(s, x, owner);
    var found = SketchSpline.contact(controls.xs, controls.ys, controls.degree, l[0][0], l[0][1], l[1][0], l[1][1]);
    var g = splineTouch(l, found).g;
    var a = pointVar(e.first), b = pointVar(needEntityPoint(e.second, owner));
    w.entry(0, a, g[2]);
    w.entry(0, a + 1, g[3]);
    w.entry(0, b, g[4]);
    w.entry(0, b + 1, g[5]);
    for (j in 0...found.weights.length) {
      var v = controls.vars[found.first + j];
      w.entry(0, v, found.weights[j] * g[0]);
      w.entry(0, v + 1, found.weights[j] * g[1]);
    }
  }

  /** The row of `SketchEllipse.onEllipse` for the point at variable `p` and the ellipse `eid`. */
  function ellipseOnRow(w:SketchRowWriter, x:Array<Float>, p:Int, eid:String, owner:String):Void {
    var e = entity(eid, owner),
      c = pointVar(e.first),
      m = pointVar(needEntityPoint(e.second, owner)),
      b = radiusVar(eid);
    var g = SketchEllipse.onEllipse(x[p], x[p + 1], x[c], x[c + 1], x[m], x[m + 1], x[b]).g;
    var variables = [p, p + 1, c, c + 1, m, m + 1, b];
    for (k in 0...variables.length)
      w.entry(0, variables[k], g[k]);
  }

  /** The row of `SketchEllipse.tangentLine`, on the stored side of the line (or the one the pose is on). */
  function ellipseTangentRow(w:SketchRowWriter, x:Array<Float>, lineId:String, eid:String, owner:String):Void {
    var l = entity(lineId, owner), e = entity(eid, owner);
    var a = pointVar(l.first),
      b = pointVar(needEntityPoint(l.second, owner)),
      c = pointVar(e.first),
      m = pointVar(needEntityPoint(e.second, owner)),
      r = radiusVar(eid);
    var storedSide = tangentSides.get(owner);
    var side:Float = storedSide ?? 1;
    if (storedSide == null) {
      var signed = (x[c] - x[a]) * (x[b + 1] - x[a + 1]) - (x[c + 1] - x[a + 1]) * (x[b] - x[a]);
      side = signed < 0 ? -1 : 1;
    }
    var g = SketchEllipse.tangentLine(x[a], x[a + 1], x[b], x[b + 1], x[c], x[c + 1], x[m], x[m + 1], x[r], side).g;
    var variables = [a, a + 1, b, b + 1, c, c + 1, m, m + 1, r];
    for (k in 0...variables.length)
      w.entry(0, variables[k], g[k]);
  }

  /** Tangency rows, following the stored side (line-circle) or contact branch (circle-circle). */
  function tangentRow(w:SketchRowWriter, x:Array<Float>, aid:String, bid:String, owner:String):Void {
    var first = entity(aid, owner), second = entity(bid, owner);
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
      var lineId = first.kind == "line" ? aid : bid, circleId = first.kind == "line" ? bid : aid;
      var circle = entity(circleId, owner);
      pointLineRow(w, x, pointVar(circle.first), 1, 1, lineId, 0, owner);
      var storedSide = tangentSides.get(owner);
      var side:Float = storedSide ?? 1;
      if (storedSide == null) {
        var e = entity(lineId, owner),
          c = pointVar(circle.first),
          e0 = pointVar(e.first),
          e1 = pointVar(needEntityPoint(e.second, owner));
        var signed = (x[c] - x[e0]) * (x[e1 + 1] - x[e0 + 1]) - (x[c + 1] - x[e0 + 1]) * (x[e1] - x[e0]);
        side = signed < 0 ? -1 : 1;
      }
      w.entry(0, radiusVar(circleId), -side);
    } else {
      distanceRow(w, x, pointVar(first.first), pointVar(second.first), 1);
      var storedBranch = tangentBranches.get(owner);
      var external:Bool = storedBranch ?? true;
      var ra = radiusVar(aid), rb = radiusVar(bid);
      if (external) {
        w.entry(0, ra, -1);
        w.entry(0, rb, -1);
      } else {
        var sign = x[ra] - x[rb] >= 0 ? 1.0 : -1.0;
        w.entry(0, ra, -sign);
        w.entry(0, rb, sign);
      }
    }
  }

  /** f = r · sweep: ∂/∂r = sweep, and the sweep's angle between the radius vectors u = start − centre and v = end − centre. */
  function arcLengthRow(w:SketchRowWriter, x:Array<Float>, id:String, owner:String):Void {
    var e = entity(id, owner), measured = arcSweep(id, x, owner);
    var c = pointVar(e.first),
      s = pointVar(needEntityPoint(e.second, owner)),
      t = pointVar(needEntityPoint(e.third, owner)),
      r = radiusVar(id);
    var ux = x[s] - x[c], uy = x[s + 1] - x[c + 1], vx = x[t] - x[c], vy = x[t + 1] - x[c + 1];
    var crossValue = ux * vy - uy * vx,
      dotValue = ux * vx + uy * vy,
      norm = crossValue * crossValue + dotValue * dotValue;
    if (norm < 1e-24) return;
    var radiusValue = x[r], sign = measured.direction * radiusValue;
    var dux = (dotValue * vy - crossValue * vx) / norm, duy = (-dotValue * vx - crossValue * vy) / norm;
    var dvx = (-dotValue * uy - crossValue * ux) / norm, dvy = (dotValue * ux - crossValue * uy) / norm;
    w.entry(0, r, measured.sweep);
    w.entry(0, s, sign * dux);
    w.entry(0, s + 1, sign * duy);
    w.entry(0, t, sign * dvx);
    w.entry(0, t + 1, sign * dvy);
    w.entry(0, c, -sign * (dux + dvx));
    w.entry(0, c + 1, -sign * (duy + dvy));
  }

  static inline function distXY(ax:Float, ay:Float, bx:Float, by:Float):Float {
    var dx = ax - bx, dy = ay - by;
    return Math.sqrt(dx * dx + dy * dy);
  }
  static inline function dotXY(ax:Float, ay:Float, bx:Float, by:Float):Float return ax * bx + ay * by;
  static inline function crossXY(ax:Float, ay:Float, bx:Float, by:Float):Float return ax * by - ay * bx;
}

private class JoinRows {
  public final rows:Array<SketchGrad>;
  public final ids:Array<String>;

  public function new(rows:Array<SketchGrad>, ids:Array<String>) {
    this.rows = rows;
    this.ids = ids;
  }
}
