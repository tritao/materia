package materia.cad.sketch;

/**
  Continuity where two curves meet: G1, the tangents agree, and G2, the curvature vectors agree as well. Both are written
  in one natural form with `SketchGrad` over the points that decide the end of each curve, so the residuals and their Jacobian rows come from the same code.
  A curve's end is described by its tangent t (pointing from the joint into the curve) and its curvature vector k (from the curve towards the centre of its
  osculating circle, length 1/radius), neither of which depends on which way the curve is parameterised.
 */
class SketchJoin {
  /** The points that decide how a curve leaves `joint`: a line's two ends, an arc's three, the control points near a spline's end. */
  public static function involved(entity:SketchEntity, joint:String):Array<String> {
    return switch entity.kind {
      case "line": [entity.first, entity.second ?? throw "line missing end point"];
      case "arc", "conic": [
        entity.first,
        entity.second ?? throw "entity missing second point",
        entity.third ?? throw "entity missing third point"
      ];
      case "spline":
        final atEnd = entity.controls[entity.controls.length - 1] == joint;
        final count = entity.degree + 1;
        atEnd ? entity.controls.slice(entity.controls.length - count) : entity.controls.slice(0, count);
      default: [];
    };
  }

  /** Whether the curve can be joined: lines, arcs and splines, at one of their ends. */
  public static function endsOf(entity:SketchEntity):Array<String> {
    return switch entity.kind {
      case "line": [entity.first, entity.second ?? throw "line missing end point"];
      case "arc": [
        entity.second ?? throw "arc missing start point",
        entity.third ?? throw "arc missing end point"
      ];
      case "spline": [entity.first, entity.second ?? throw "spline missing end point"];
      case "conic": [entity.first, entity.third ?? throw "conic missing end point"];
      default: [];
    };
  }

  /**
    The residuals of a join of `a` at `jointA` with `b` at `jointB` (the points where they meet): one row for G1 (the sine of the angle between the tangents),
    two for G2 (that, and the curvature vectors' difference along the normal). `coordinates` gives a point's position; the variables of the gradients are the
    x and y of each id in `ids` (which this fills, in order).
   */
  public static function rows(kind:String, a:SketchEntity, b:SketchEntity, jointA:String, jointB:String,
      coordinates:(String) -> Array<Float>, ids:Array<String>):Array<SketchGrad> {
    for (id in involved(a, jointA).concat(involved(b, jointB))) {
      if (!ids.contains(id))
        ids.push(id);
    }
    final n = ids.length * 2;
    final variables = Map<String, Array<SketchGrad>>();
    for (index in 0...ids.length) {
      final at = coordinates(ids[index]);
      variables.set(ids[index],
        [SketchGrad.variable(at[0], 2 * index, n), SketchGrad.variable(at[1], 2 * index + 1, n)]);
    }
    final endA = end(a, jointA, variables, n);
    final endB = end(b, jointB, variables, n);
    final lengthA = endA.t[0].square().add(endA.t[1].square()).sqrt();
    final lengthB = endB.t[0].square().add(endB.t[1].square()).sqrt();
    final sine = endA.t[0].mul(endB.t[1]).sub(endA.t[1].mul(endB.t[0])).div(lengthA.mul(lengthB));
    if (kind == "g1")
      return [sine];
    // The curvature vectors' difference along the normal of the first curve: n = (-ty, tx) / |t|.
    final dx = endA.k[0].sub(endB.k[0]);
    final dy = endA.k[1].sub(endB.k[1]);
    final along = dx.mul(endA.t[1].neg()).add(dy.mul(endA.t[0])).div(lengthA);
    return [sine, along];
  }

  /** The tangent (from the joint into the curve) and curvature vector of a curve at one of its ends, as [tx, ty, kx, ky], from a solved position. */
  public static function endState(entity:SketchEntity, joint:String,
      coordinates:(String) -> Array<Float>):Array<Float> {
    final ids = involved(entity, joint);
    final n = ids.length * 2;
    final variables = Map<String, Array<SketchGrad>>();
    for (index in 0...ids.length) {
      final at = coordinates(ids[index]);
      variables.set(ids[index],
        [SketchGrad.variable(at[0], 2 * index, n), SketchGrad.variable(at[1], 2 * index + 1, n)]);
    }
    final found = end(entity, joint, variables, n);
    return [found.t[0].v, found.t[1].v, found.k[0].v, found.k[1].v];
  }

  private static function requirePointId(id:Null<String>, kind:String):String {
    if (id == null) throw "missing point id on " + kind + " entity";
    return id;
  }

  private static function requireVar(variables:Map<String, Array<SketchGrad>>, id:String):Array<SketchGrad> {
    final value = variables.get(id);
    if (value == null) throw "missing gradient variable for point " + id;
    return value;
  }

  private static function end(entity:SketchEntity, joint:String, variables:Map<String, Array<SketchGrad>>,
      n:Int):JoinEnd {
    final zero = SketchGrad.constant(0, n);
    switch entity.kind {
      case "line":
        final other = entity.first == joint ? requirePointId(entity.second, entity.kind) : entity.first;
        final j = requireVar(variables, joint);
        final o = requireVar(variables, other);
        return JoinEnd([o[0].sub(j[0]), o[1].sub(j[1])], [zero, zero]);
      case "conic":
        // Leaving either end it heads for the apex.
        final apex = requireVar(variables, requirePointId(entity.second, entity.kind));
        final j = requireVar(variables, joint);
        return JoinEnd([apex[0].sub(j[0]), apex[1].sub(j[1])], [zero, zero]);
      case "arc":
        final c = requireVar(variables, entity.first);
        final j = requireVar(variables, joint);
        final rx = j[0].sub(c[0]);
        final ry = j[1].sub(c[1]);
        // Leaving the start of a counterclockwise arc is turning counterclockwise about the centre: the radius vector turned a quarter. At its end, or on a clockwise arc, the other way.
        final forwards = (entity.second == joint) != entity.clockwise;
        final sign = forwards ? 1.0 : -1.0;
        final radius2 = rx.square().add(ry.square());
        return JoinEnd([ry.neg().scale(sign), rx.scale(sign)], [
          c[0].sub(j[0]).div(radius2),
          c[1].sub(j[1]).div(radius2)
        ]);
      default:
        final atEnd = entity.controls[entity.controls.length - 1] == joint;
        final coefficients = SketchSpline.endCoefficients(entity.controls.length, entity.degree, atEnd);
        var d = [zero, zero];
        var dd = [zero, zero];
        for (index in 0...entity.degree + 1) {
          final q = requireVar(variables, entity.controls[coefficients.first + index]);
          d = [d[0].add(q[0].scale(coefficients.c1[index])), d[1].add(q[1].scale(coefficients.c1[index]))];
          dd = [dd[0].add(q[0].scale(coefficients.c2[index])), dd[1].add(q[1].scale(coefficients.c2[index]))];
        }
        final t = atEnd ? [d[0].neg(), d[1].neg()] : d;
        // k = (C'' - (C'' . C') C' / |C'|^2) / |C'|^2, the same for either direction of travel.
        final speed2 = d[0].square().add(d[1].square());
        final project = dd[0].mul(d[0]).add(dd[1].mul(d[1])).div(speed2);
        return JoinEnd(t, [dd[0].sub(project.mul(d[0])).div(speed2), dd[1].sub(project.mul(d[1])).div(speed2)]);
    }
  }
}

private class JoinEnd {

  public function new(public final t:Array<SketchGrad>, public final k:Array<SketchGrad>) {}
}
