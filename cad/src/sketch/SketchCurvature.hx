package materia.cad.sketch;

/**
  Curvature of the solved curves, and the comb that shows it: along each curve, a tooth at every sample, pointing away from
  the centre of curvature and as long as the curvature times a scale, so a flat stretch has no teeth and a tight bend has long ones. Curvature is signed:
  positive when the curve turns counterclockwise as it is walked from its start to its end.
 */
class SketchCurvature {
  /** The combs of every curved entity (circles, arcs, ellipses, elliptic arcs and splines; lines have none), `samples` teeth each. */
  public static function combs(sketch:ConstrainedSketch, solved:SolvedSketch, scale:Float,
      samples:Int = 64):Array<CurvatureComb> {
    final result:Array<CurvatureComb> = [];
    for (entity in sketch.viewEntities()) {
      if (entity.kind != "line")
        result.push(comb(sketch, solved, entity, scale, samples));
    }
    return result;
  }

  public static function comb(_sketch:ConstrainedSketch, solved:SolvedSketch, entity:SketchEntity, scale:Float,
      samples:Int = 64):CurvatureComb {
    final points:Array<Float> = [];
    final kappas:Array<Float> = [];
    final teeth:Array<Float> = [];
    final curve = CurveFrame(entity, solved);
    for (i in 0...samples + 1) {
      final t = i / samples;
      final sample = curve.at(t);
      points.push(sample[0]);
      points.push(sample[1]);
      kappas.push(sample[4]);
      // Left normal of the direction of travel; the tooth points away from the centre of curvature, which is on the left for positive curvature.
      final length = Math.sqrt(sample[2] * sample[2] + sample[3] * sample[3]);
      final nx = length < 1e-14 ? 0.0 : -sample[3] / length;
      final ny = length < 1e-14 ? 0.0 : sample[2] / length;
      teeth.push(sample[0]);
      teeth.push(sample[1]);
      teeth.push(sample[0] - nx * sample[4] * scale);
      teeth.push(sample[1] - ny * sample[4] * scale);
    }
    return CurvatureComb(entity.id, points, kappas, teeth);
  }

  /** The signed curvature of an entity at t, 0 to 1 along it. */
  public static function at(_sketch:ConstrainedSketch, solved:SolvedSketch, entity:SketchEntity, t:Float):Float
    return CurveFrame(entity, solved).at(t)[4];
}

/** One entity's geometry in the solved sketch: a position, direction of travel and curvature for a parameter 0..1. */
private class CurveFrame {
  // Circles and arcs.
  var cx = 0.0;
  var cy = 0.0;
  var radius = 0.0;
  var start = 0.0;
  var sweep = 0.0;
  // Ellipses.
  var along = 0.0;
  var across = 0.0;
  var rotation = 0.0;
  // Splines.
  var xs:Array<Float> = [];
  var ys:Array<Float> = [];

  public function new(final entity:SketchEntity, final solved:SolvedSketch) {
    switch entity.kind {
      case "circle":
        final c = solved.viewPoint(entity.first);
        cx = c[0];
        cy = c[1];
        radius = solved.radius(entity.id);
        sweep = 2 * Math.PI;
      case "arc":
        final c = solved.viewPoint(entity.first);
        final s = solved.viewPoint(entity.second ?? throw "arc missing start point");
        final e = solved.viewPoint(entity.third ?? throw "arc missing end point");
        cx = c[0];
        cy = c[1];
        radius = solved.radius(entity.id);
        final a = Math.atan2(s[1] - cy, s[0] - cx);
        final b = Math.atan2(e[1] - cy, e[0] - cx);
        start = a;
        sweep = turn(a, b, entity.clockwise ? -1.0 : 1.0);
      case "ellipse", "ellipseArc":
        final c = solved.viewPoint(entity.first);
        final m = solved.viewPoint(entity.second ?? throw "ellipse missing major point");
        cx = c[0];
        cy = c[1];
        along = Math.sqrt((m[0] - cx) * (m[0] - cx) + (m[1] - cy) * (m[1] - cy));
        across = solved.radius(entity.id);
        rotation = Math.atan2(m[1] - cy, m[0] - cx);
        if (entity.kind == "ellipse") {
          sweep = 2 * Math.PI;
        } else {
          final s = solved.viewPoint(entity.third ?? throw "ellipse arc missing start point");
          final e = solved.viewPoint(entity.fourth ?? throw "ellipse arc missing end point");
          final a = SketchGeometry.eccentricAngle(c, along, across, rotation, s);
          final b = SketchGeometry.eccentricAngle(c, along, across, rotation, e);
          start = a;
          sweep = turn(a, b, entity.clockwise ? -1.0 : 1.0);
        }
      case "spline":
        for (id in entity.controls) {
          final p = solved.viewPoint(id);
          xs.push(p[0]);
          ys.push(p[1]);
        }
      default:
    }
  }

  /** The angle swept going from `from` to `to` in direction `sign` (+1 counterclockwise), in (0, 2 pi]; signed. */
  static function turn(from:Float, to:Float, sign:Float):Float {
    var delta = (sign * (to - from)) % (2 * Math.PI);
    if (delta <= 1e-12)
      delta += 2 * Math.PI;
    return sign * delta;
  }

  /** [x, y, tangent x, tangent y, signed curvature] at t. */
  public function at(t:Float):Array<Float> {
    switch entity.kind {
      case "circle", "arc":
        final angle = start + sweep * t;
        final direction = sweep < 0 ? -1.0 : 1.0;
        return [
          cx + radius * Math.cos(angle),
          cy + radius * Math.sin(angle),
          -Math.sin(angle) * direction,
          Math.cos(angle) * direction,
          direction / radius
        ];
      case "ellipse", "ellipseArc":
        final angle = start + sweep * t;
        final direction = sweep < 0 ? -1.0 : 1.0;
        final ca = Math.cos(angle);
        final sa = Math.sin(angle);
        final cr = Math.cos(rotation);
        final sr = Math.sin(rotation);
        final px = along * ca;
        final py = across * sa;
        final dx = -along * sa * direction;
        final dy = across * ca * direction;
        final denominator = Math.pow(along * along * sa * sa + across * across * ca * ca, 1.5);
        return [
          cx + px * cr - py * sr,
          cy + px * sr + py * cr,
          dx * cr - dy * sr,
          dx * sr + dy * cr,
          direction * along * across / denominator
        ];
      case "spline":
        final p = SketchSpline.point(xs, ys, entity.degree, t);
        final d = SketchSpline.tangent(xs, ys, entity.degree, t);
        return [p[0], p[1], d[0], d[1], SketchSpline.curvature(xs, ys, entity.degree, t)];
      default:
        final a = solved.viewPoint(entity.first);
        final b = solved.viewPoint(entity.second ?? throw "line missing end point");
        return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, b[0] - a[0], b[1] - a[1], 0];
    }
  }
}
