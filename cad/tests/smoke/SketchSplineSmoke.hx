import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchCurvature;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SketchSpline;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchOperations;
import materia.cad.sketch.edit.SketchToolHarness;
import materia.cad.sketch.edit.SketchTransforms;

/**
  B-splines. The basis and the curve (checked against the properties a clamped B-spline must have), and a spline as a
  solver entity: its control points are ordinary points, and "point on" and "line tangent" see the curve itself.
 */
class SketchSplineSmoke {
  public static function run():Void {
    basis();
    curve();
    nearest();
    solving();
    geometry();
    continuity();
    blends();
    combs();
    tool();
    editing();
    saved();
    model();
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchSplineSmoke: " + message;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-9):Void
    check(Math.abs(actual - expected) <= tolerance, what + ": expected " + expected + ", got " + actual);

  static function solvedOf(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchSplineSmoke: expected solution";
    return result;
  }

  static var xs:Array<Float> = [0.0, 2.0, 5.0, 8.0, 10.0, 11.0];
  static var ys:Array<Float> = [0.0, 5.5, 6.0, 5.0, 0.2, -3.5];

  static function basis():Void {
    for (degree in [1, 2, 3, 4]) {
      final n = 7;
      final knots = SketchSpline.knots(n, degree);
      check(knots.length == n + degree + 1, "knot count for degree " + degree);
      check(knots[0] == 0 && knots[degree] == 0 && knots[n] == 1 && knots[n + degree] == 1, "clamped ends");
      for (step in 0...41) {
        final u = step / 40;
        final k = SketchSpline.span(u, n, degree, knots);
        final values = SketchSpline.basis(u, k, degree, knots);
        var sum = 0.0;
        for (value in values) {
          sum += value;
          check(value >= -1e-12, "the basis is not negative");
        }
        near(sum, 1, "partition of unity, degree " + degree + " at " + u, 1e-12);
        final slopes = SketchSpline.basisDerivative(u, k, degree, knots);
        var total = 0.0;
        for (slope in slopes)
          total += slope;
        near(total, 0, "the derivatives of a partition of unity sum to 0", 1e-9);
      }
    }
  }

  static function curve():Void {
    final start = SketchSpline.point(xs, ys, 3, 0);
    final end = SketchSpline.point(xs, ys, 3, 1);
    near(start[0], 0, "starts at the first control point (x)");
    near(end[1], -3.5, "ends at the last (y)");
    // The tangent is the derivative: central differences.
    for (u in [0.1, 0.37, 0.5, 0.83]) {
      final h = 1e-6;
      final a = SketchSpline.point(xs, ys, 3, u - h);
      final b = SketchSpline.point(xs, ys, 3, u + h);
      final t = SketchSpline.tangent(xs, ys, 3, u);
      near(t[0], (b[0] - a[0]) / (2 * h), "tangent x at " + u, 1e-5);
      near(t[1], (b[1] - a[1]) / (2 * h), "tangent y at " + u, 1e-5);
    }
    // A degree 1 "spline" is its control polygon.
    final middle = SketchSpline.point([0.0, 4.0, 4.0], [0.0, 0.0, 4.0], 1, 0.5);
    near(middle[0], 4, "linear spline at the middle (x)");
    near(middle[1], 0, "linear spline at the middle (y)");
    // A cubic with four control points is a Bezier curve: at 1/2 it is (P0 + 3 P1 + 3 P2 + P3) / 8.
    final bezier = SketchSpline.point([0.0, 1.0, 3.0, 4.0], [0.0, 2.0, 2.0, 0.0], 3, 0.5);
    near(bezier[0], (0 + 3 + 9 + 4) / 8, "Bezier x");
    near(bezier[1], (0 + 6 + 6 + 0) / 8, "Bezier y");
  }

  static function nearest():Void {
    // A point on the curve is its own nearest point, with zero signed distance; one off it is as far as the curve is.
    final on = SketchSpline.point(xs, ys, 3, 0.4);
    final found = SketchSpline.foot(xs, ys, 3, on[0], on[1]);
    near(found.u, 0.4, "the parameter of a point on the curve", 1e-6);
    near(found.r, 0, "zero signed distance on the curve", 1e-9);
    final off = SketchSpline.foot(xs, ys, 3, on[0] + 3, on[1] + 9);
    final back = SketchSpline.point(xs, ys, 3, off.u);
    final gap =
      Math.sqrt((on[0] + 3 - back[0]) * (on[0] + 3 - back[0]) + (on[1] + 9 - back[1]) * (on[1] + 9 - back[1]));
    near(Math.abs(off.r), gap, "the signed distance is the distance", 1e-7);
    // Opposite sides have opposite signs.
    final above = SketchSpline.foot(xs, ys, 3, on[0], on[1] + 2).r;
    final below = SketchSpline.foot(xs, ys, 3, on[0], on[1] - 2).r;
    check(above * below < 0, "the sign says which side");
    // A line along the top of the arch touches it where the tangent is horizontal.
    final contact = SketchSpline.contact(xs, ys, 3, -5, 6.5, 15, 6.5);
    final tangent = SketchSpline.tangent(xs, ys, 3, contact.u);
    near(tangent[1], 0, "the curve runs parallel to the line at the contact", 1e-6);
  }

  static function solve(sketch:ConstrainedSketch):SolvedSketch {
    try {
      return sketch.solve();
    } catch (error:SketchSolveError) {
      throw "SketchSplineSmoke: does not solve: " + error.diagnostic.message;
    }
  }

  /** Five fixed control points, the curve is where it is. */
  static function fixed():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    final controls:Array<String> = [];
    for (i in 0...xs.length) {
      sketch.addPoint(SketchPoint('q$i', xs[i], ys[i]));
      sketch.addConstraint(SketchConstraint.fixed('f$i', 'q$i'));
      controls.push('q$i');
    }
    sketch.addEntity(SketchEntity.spline("curve", controls));
    return sketch;
  }

  static function solving():Void {
    // A point told to be on the curve, at x = 5: it lands on it.
    final sketch = fixed();
    sketch.addPoint(SketchPoint("p", 5, 9)).addPoint(SketchPoint("ref", 5,
      0)).addConstraint(SketchConstraint.fixed("fr", "ref"));
    sketch.addConstraint(SketchConstraint.pointOn("on", "p",
      "curve")).addConstraint(SketchConstraint.horizontalDistance("same-x", "ref", "p", 0));
    final solved = solve(sketch);
    final found = SketchSpline.foot(xs, ys, 3, solved.x("p"), solved.y("p"));
    near(found.r, 0, "the point is on the curve", 1e-6);
    near(solved.x("p"), 5, "at x = 5", 1e-6);
    // A horizontal line told to be tangent to the arch lies at the top of it.
    final tangent = fixed();
    tangent.addPoint(SketchPoint("a", -3, 7)).addPoint(SketchPoint("b", 14,
      7)).addEntity(SketchEntity.line("flat", "a", "b"));
    tangent.addConstraint(SketchConstraint.horizontal("level", "flat")).addConstraint(SketchConstraint.tangent("graze",
      "flat", "curve"));
    final top = solve(tangent);
    var best = Math.NEGATIVE_INFINITY;
    for (i in 0...2001)
      best = Math.max(best, SketchSpline.point(xs, ys, 3, i / 2000)[1]);
    near(top.y("a"), best, "the line rests on the highest point", 1e-4);
    // The control points follow the constraints: drag one and the point on the curve follows.
    final live = ConstrainedSketch();
    live.addPoint(SketchPoint("c0", 0, 0)).addPoint(SketchPoint("c1", 3, 4)).addPoint(SketchPoint("c2", 6,
      4)).addPoint(SketchPoint("c3", 9, 0));
    live.addEntity(SketchEntity.spline("s", ["c0", "c1", "c2", "c3"]));
    live.addConstraint(SketchConstraint.fixed("f0", "c0")).addConstraint(SketchConstraint.fixed("f3",
      "c3")).addConstraint(SketchConstraint.fixed("f1", "c1"));
    live.addPoint(SketchPoint("m", 4.5, 3)).addConstraint(SketchConstraint.pointOn("m-on", "m",
      "s")).addConstraint(SketchConstraint.horizontalDistance("fixx", "c0", "m", 4.5));
    live.addConstraint(SketchConstraint.verticalDistance("high", "c0", "c2", 4));
    final first = solve(live);
    // A Bezier at 1/2 is (P0 + 3P1 + 3P2 + P3) / 8; the point at x = 4.5 is the curve's middle by symmetry.
    near(first.y("m"), (0 + 12 + 12 + 0) / 8, "the middle of the arch", 1e-5);
    // Tangency of a spline with a circle is refused, not solved wrongly.
    final refused = fixed();
    refused.addPoint(SketchPoint("o", 5, 9)).addEntity(SketchEntity.circle("c", "o",
      2)).addConstraint(SketchConstraint.tangent("bad", "curve", "c"));
    var thrown = false;
    try refused.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "spline-circle tangency is refused");
  }

  /** The solved spline as native geometry, and as a profile: the Haxe curve and the native curve are the same curve. */
  static function geometry():Void {
    final sketch = fixed();
    sketch.addEntity(SketchEntity.line("chord", "q5", "q0"));
    final solved = solve(sketch);
    final native = SketchGeometry.build(sketch, solved);
    // Where the line along the base of the arch meets... the chord closes the curve: the curve and chord meet at their shared ends (a touch at q0 and q5).
    final hits = native.intersections();
    check(hits.length >= 2, "the chord meets the spline at its ends: " + hits.length);
    // The nearest point agrees with the Haxe evaluation.
    final found = native.nearest(5, 30, 100);
    check(found != null, "a nearest point");
    final near1:materia.cad.sketch.NearestSketchEntity = found ?? throw Exception("Missing nearest entity");
    final foot = SketchSpline.foot(xs, ys, 3, 5, 30);
    near(near1.t, foot.u, "native and Haxe nearest parameter agree", 1e-6);
    final there = SketchSpline.point(xs, ys, 3, foot.u);
    near(near1.x, there[0], "native and Haxe curve agree (x)", 1e-6);
    near(near1.y, there[1], "native and Haxe curve agree (y)", 1e-6);
    final regions = native.regions();
    check(regions.length >= 1, "the curve and its chord enclose something");
    native.close();
    // A face from it: the area between the curve and the chord (numeric integration of the same curve).
    final face = SketchProfile.build(sketch, solved);
    var area = 0.0;
    var previous = SketchSpline.point(xs, ys, 3, 0);
    for (i in 1...4001) {
      final next = SketchSpline.point(xs, ys, 3, i / 4000);
      area += (previous[0] * next[1] - next[0] * previous[1]) / 2;
      previous = next;
    }
    // The shoelace area of the curve and the line back to the start.
    area += (previous[0] * ys[0] - xs[0] * previous[1]) / 2;
    near(face.shape.area(), Math.abs(area),
      "the area between the curve and its chord (the polygon of 4000 chords falls a little short)", 2e-2);
    face.close();
  }

  /** G1 and G2 where a spline leaves a line and an arc. */
  static function continuity():Void {
    // A line along the x axis to (4, 0); the spline leaves from there with free second and third control points.
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("j", 4, 0)).addEntity(SketchEntity.line("run",
      "a", "j"));
    sketch.addPoint(SketchPoint("q1", 6, 1.5)).addPoint(SketchPoint("q2", 8, 3)).addPoint(SketchPoint("q3",
      10, 0));
    sketch.addEntity(SketchEntity.spline("curve", ["j", "q1", "q2", "q3"]));
    sketch.addConstraint(SketchConstraint.fixed("fa", "a")).addConstraint(SketchConstraint.fixed("fj",
      "j")).addConstraint(SketchConstraint.fixed("f3", "q3"));
    sketch.addConstraint(SketchConstraint.horizontal("flat", "run"));
    sketch.addConstraint(SketchConstraint.horizontalDistance("x1", "j", "q1",
      2)).addConstraint(SketchConstraint.horizontalDistance("x2", "j", "q2", 4));
    sketch.addConstraint(SketchConstraint.g1("smooth", "run", "curve", "j"));
    final g1 = solve(sketch);
    near(g1.y("q1"), 0, "G1: the second control point lies along the line", 1e-7);
    // With G2 as well the curvature at the joint is the line's: nothing, so the third control point is on the line too.
    final round = ConstrainedSketch();
    for (point in sketch.points()) round.addPoint(point);
    for (entity in sketch.entities()) round.addEntity(entity);
    for (constraint in sketch.constraints()) {
      round.addConstraint(constraint.kind == "g1" ? SketchConstraint.g2("smooth",
        "run", "curve", "j") : constraint);
    }
    final g2 = solve(round);
    near(g2.y("q1"), 0, "G2: the second control point is on the line", 1e-7);
    near(g2.y("q2"), 0, "G2: so is the third (no curvature at the joint)", 1e-6);
    final cx = [for (id in ["j", "q1", "q2", "q3"]) g2.x(id)];
    final cy = [for (id in ["j", "q1", "q2", "q3"]) g2.y(id)];
    near(SketchSpline.curvature(cx, cy, 3, 0), 0, "the curvature at the joint", 1e-6);

    // An arc about the origin of radius 5 from (5, 0) counterclockwise to (0, 5), and a spline leaving it at (0, 5): G2 means curvature 1/5 there.
    final arc = ConstrainedSketch();
    arc.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("s", 5, 0)).addPoint(SketchPoint("e", 0,
      5)).addEntity(SketchEntity.arc("quarter", "o", "s", "e"));
    arc.addPoint(SketchPoint("p1", -3, 5.2)).addPoint(SketchPoint("p2", -6, 4.4)).addPoint(SketchPoint("p3",
      -9, 0));
    arc.addEntity(SketchEntity.spline("away", ["e", "p1", "p2", "p3"]));
    arc.addConstraint(SketchConstraint.fixed("fo", "o")).addConstraint(SketchConstraint.fixed("fs",
      "s")).addConstraint(SketchConstraint.fixed("fe", "e")).addConstraint(SketchConstraint.fixed("f3", "p3"));
    arc.addConstraint(SketchConstraint.radius("r", "quarter", 5));
    arc.addConstraint(SketchConstraint.horizontalDistance("x1", "e", "p1",
      -3)).addConstraint(SketchConstraint.horizontalDistance("x2", "e", "p2", -6));
    arc.addConstraint(SketchConstraint.g2("flow", "quarter", "away", "e"));
    final flowing = solve(arc);
    near(flowing.y("p1"), 5, "G2 with an arc: leaves along the tangent", 1e-6);
    final ax = [for (id in ["e", "p1", "p2", "p3"]) flowing.x(id)];
    final ay = [for (id in ["e", "p1", "p2", "p3"]) flowing.y(id)];
    near(SketchSpline.curvature(ax, ay, 3, 0), 0.2, "and with the arc's curvature there", 1e-6);
    // A join of curves that do not meet is refused.
    final apart = ConstrainedSketch();
    apart.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 4, 0)).addPoint(SketchPoint("c", 5,
      1)).addPoint(SketchPoint("d", 9, 1));
    apart.addEntity(SketchEntity.line("one", "a", "b")).addEntity(SketchEntity.line("two", "c",
      "d")).addConstraint(SketchConstraint.g1("bad", "one", "two", "b"));
    var thrown = false;
    try apart.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "curves that do not meet cannot be joined");
    // Two lines made to meet by a coincident constraint can.
    apart.addConstraint(SketchConstraint.coincident("meet", "b", "c"));
    var joined = false;
    try {
      apart.solve();
      joined = true;
    } catch (_:SketchSolveError) {
      // Failure leaves joined false so the check below reports it.
    }
    check(joined, "curves made coincident can be joined");
  }

  /** The curvature comb: the right curvature for each kind of curve, and teeth that lie away from the centre. */
  static function combs():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("s", 4, 0)).addPoint(SketchPoint("e", 0,
      4)).addEntity(SketchEntity.circle("round", "o", 4));
    sketch.addEntity(SketchEntity.arc("quarter", "o", "s", "e")).addEntity(SketchEntity.arc("back", "o", "e", "s",
      true));
    sketch.addPoint(SketchPoint("m", 10, 0)).addPoint(SketchPoint("c", 8,
      0)).addEntity(SketchEntity.ellipse("oval", "c", "m", 1));
    sketch.addPoint(SketchPoint("l0", 0, 9)).addPoint(SketchPoint("l1", 9,
      9)).addEntity(SketchEntity.line("flat", "l0", "l1"));
    for (i in 0...xs.length)
      sketch.addPoint(SketchPoint('q$i', xs[i], ys[i] - 20));
    sketch.addEntity(SketchEntity.spline("curve", ["q0", "q1", "q2", "q3", "q4", "q5"]));
    final solved = sketch.solve();
    final all = SketchCurvature.combs(sketch, solved, 10, 16);
    check(all.length == 5, "a comb for every curve but the line: " + all.length);
    final lookup = Map<String, materia.cad.sketch.CurvatureComb>();
    for (comb in all)
      lookup.set(comb.entityId, comb);
    final pick = function(id:String):materia.cad.sketch.CurvatureComb return lookup.get(id)
      ?? throw Exception('Missing comb for $id');
    for (kappa in pick("round").curvature)
      near(kappa, 0.25, "a circle has curvature 1/r", 1e-12);
    for (kappa in pick("quarter").curvature)
      near(kappa, 0.25, "a counterclockwise arc is positive", 1e-12);
    for (kappa in pick("back").curvature)
      near(kappa, -0.25, "a clockwise arc is negative", 1e-12);
    // Teeth of the circle point outwards: from a point of the circle away from the centre, by 10 / 4.
    final teeth = pick("round").teeth;
    final reach = Math.sqrt(teeth[2] * teeth[2] + teeth[3] * teeth[3]);
    final root = Math.sqrt(teeth[0] * teeth[0] + teeth[1] * teeth[1]);
    near(reach - root, 2.5, "a tooth leaves the circle by curvature times scale", 1e-9);
    // An ellipse (a = 2, b = 1): curvature a/b^2 = 2 at the end of the major axis, b/a^2 = 0.25 at the end of the minor one.
    final oval = pick("oval").curvature;
    near(oval[0], 2, "ellipse curvature at the major vertex", 1e-9);
    near(oval[4], 0.25, "ellipse curvature at the minor vertex", 1e-9);
    // The spline's curvature matches the direct evaluation.
    final curve = pick("curve");
    final cx = [for (i in 0...xs.length) xs[i]];
    final cy = [for (i in 0...xs.length) ys[i] - 20];
    near(curve.curvature[8], SketchSpline.curvature(cx, cy, 3, 0.5), "spline curvature", 1e-12);
    check(curve.peak() > 0, "a spline bends");
    final line = SketchCurvature.at(sketch, solved, sketch.entities()[sketch.entities().length - 2], 0.5);
    near(line, 0, "a line is straight", 1e-12);
  }

  /** Blend curves: a spline between two ends that leaves each smoothly. */
  static function blends():Void {
    // A line leaving to the right along y = 0 and another coming in from the right at y = 4, ends at (4, 0) and (10, 4).
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a0", 0, 0)).addPoint(SketchPoint("a1", 4,
      0)).addEntity(SketchEntity.line("one", "a0", "a1"));
    sketch.addPoint(SketchPoint("b0", 10, 4)).addPoint(SketchPoint("b1", 14,
      4)).addEntity(SketchEntity.line("two", "b0", "b1"));
    sketch.addConstraint(SketchConstraint.fixed("fa", "a0")).addConstraint(SketchConstraint.fixed("fa1",
      "a1")).addConstraint(SketchConstraint.fixed("fb", "b0")).addConstraint(SketchConstraint.fixed("fb1", "b1"));
    final editor = SketchEditor(sketch);
    final made = SketchOperations.blend(editor, 4.1, 0.1, 9.9, 3.9, 0.05, "g1");
    check(made.ok, "blend: " + made.message);
    final spline = splineOf(editor);
    check(spline != null, "a spline was made");
    final curve:SketchEntity = spline ?? throw Exception("Missing curve");
    check(curve.degree == 3 && curve.controls.length == 4 && curve.first == "a1" && curve.second == "b0",
      "a cubic between the two ends");
    final s = solvedOf(editor);
    final xs = [for (id in curve.controls) s.x(id)];
    final ys = [for (id in curve.controls) s.y(id)];
    near(ys[1], 0, "it leaves the first line along its direction", 1e-7);
    near(ys[2], 4, "and arrives along the second", 1e-7);
    check(xs[1] > 4 && xs[2] < 10, "forwards out of each end");
    check([for (constraint in editor.sketch().constraints()) if (constraint.kind == "g1") constraint].length == 2,
      "two continuity constraints");
    check(editor.undo() && editor.sketch().entities().length == 2, "a blend undoes in one step");
    // G2 with two lines: the curvature there is zero, so the blend's third control point is along the line as well.
    final smooth = SketchOperations.blend(editor, 4.1, 0.1, 9.9, 3.9, 0.05, "g2");
    check(smooth.ok, "G2 blend: " + smooth.message);
    final quintic:SketchEntity = splineOf(editor) ?? throw Exception("Missing quintic");
    check(quintic.degree == 5 && quintic.controls.length == 6, "a quintic for G2");
    final s2 = solvedOf(editor);
    final qx = [for (id in quintic.controls) s2.x(id)];
    final qy = [for (id in quintic.controls) s2.y(id)];
    near(SketchSpline.curvature(qx, qy, 5, 0), 0, "no curvature leaving a straight line", 1e-6);
    near(SketchSpline.curvature(qx, qy, 5, 1), 0, "and none arriving at one", 1e-6);
    // Nothing near an end: refused.
    final none = SketchOperations.blend(editor, 50, 50, 9.9, 3.9, 0.05, "g1");
    check(!none.ok, "no end under the first click");
    check(editor.undo() && editor.keyDown("j") && editor.tool().name() == "blend", "j picks the blend tool");
    // From the end of an arc: the blend takes up the arc's curvature (radius 5, counterclockwise: 1/5).
    final round = ConstrainedSketch();
    round.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("s", 5, 0)).addPoint(SketchPoint("e", 0,
      5)).addEntity(SketchEntity.arc("quarter", "o", "s", "e"));
    round.addPoint(SketchPoint("l0", -12, 9)).addPoint(SketchPoint("l1", -16,
      9)).addEntity(SketchEntity.line("far", "l0", "l1"));
    round.addConstraint(SketchConstraint.fixed("fo", "o")).addConstraint(SketchConstraint.fixed("fs",
      "s")).addConstraint(SketchConstraint.fixed("fe", "e"))
      .addConstraint(SketchConstraint.fixed("fl0", "l0")).addConstraint(SketchConstraint.fixed("fl1",
      "l1")).addConstraint(SketchConstraint.radius("r", "quarter", 5));
    final arcEditor = SketchEditor(round);
    final arcBlend = SketchOperations.blend(arcEditor, 0.1, 5.1, -12.1, 9.1, 0.05, "g2");
    check(arcBlend.ok, "blend from an arc: " + arcBlend.message);
    final joiner:SketchEntity = splineOf(arcEditor) ?? throw Exception("Missing joiner");
    final s3 = solvedOf(arcEditor);
    final jx = [for (id in joiner.controls) s3.x(id)];
    final jy = [for (id in joiner.controls) s3.y(id)];
    near(SketchSpline.curvature(jx, jy, joiner.degree, 0), 0.2, "the blend leaves with the arc's curvature", 1e-6);
    near(SketchSpline.curvature(jx, jy, joiner.degree, 1), 0, "and arrives straight", 1e-6);
  }

  static function splineOf(editor:SketchEditor):Null<SketchEntity> {
    var found:Null<SketchEntity> = null;
    for (entity in editor.sketch().entities()) {
      if (entity.kind == "spline")
        found = entity;
    }
    return found;
  }

  static function tool():Void {
    // Control points: four clicks and Enter make a cubic through the first and last click.
    final editor = SketchEditor(ConstrainedSketch());
    check(editor.keyDown("u") && editor.tool().name() == "spline", "u picks the spline tool");
    final harness = SketchToolHarness(editor);
    harness.click(0, 0).click(2, 5).click(6, 5).click(8, 0);
    check(editor.sketch().entities().length == 0, "nothing until it is finished");
    check(editor.preview().lines.length > 50, "a preview of the curve");
    check(editor.keyDown("Enter"), "Enter finishes");
    final made = splineOf(editor);
    check(made != null, "a spline was made");
    final spline:SketchEntity = made ?? throw Exception("Missing spline");
    check(spline.controls.length == 4 && spline.degree == 3, "four control points, cubic");
    final solved = solvedOf(editor);
    near(solved.x(spline.controls[3]), 8, "the last control point is where it was clicked");
    check(editor.undo() && editor.sketch().entities().length == 0, "it undoes");
    // Two clicks are a line-like degree 1 spline; a double-click finishes.
    harness.click(0, 0).doubleClick(5, 5);
    final short = splineOf(editor);
    check(short != null, "a double click finishes");
    final line:SketchEntity = short ?? throw Exception("Missing line");
    check(line.controls.length == 2 && line.degree == 1, "two points make a degree 1 spline");
    editor.undo();
    // Fit points: the curve passes through every click, which stay held on it.
    final fit = SketchEditor(ConstrainedSketch());
    fit.setTool(materia.cad.sketch.edit.SplineTool("fit"));
    final fitting = SketchToolHarness(fit);
    fitting.click(0, 0).click(2, 3).click(5, 4).click(8, 1).click(10, 0);
    check(fit.keyDown("Enter"), "Enter finishes a fit spline");
    final fitted = splineOf(fit);
    check(fitted != null, "a fit spline was made");
    final curve:SketchEntity = fitted ?? throw Exception("Missing curve");
    final s2 = solvedOf(fit);
    final cx = [for (id in curve.controls) s2.x(id)];
    final cy = [for (id in curve.controls) s2.y(id)];
    for (click in [[2.0, 3.0], [5.0, 4.0], [8.0, 1.0]]) {
      final found = SketchSpline.foot(cx, cy, curve.degree, click[0], click[1]);
      near(found.r, 0, "the curve passes through the click", 1e-5);
    }
    final onCurve =
      [for (constraint in fit.sketch().constraints()) if (constraint.kind == "pointOn") constraint].length;
    check(onCurve == 3, "the middle clicks are held on the curve: " + onCurve);
    check(SketchSpline.interpolate([0.0, 0.0], [0.0, 0.0], 1) == null, "coincident points fit nothing");
  }

  /** The editing commands carry splines: copies keep their control points, and trimming says no rather than doing something wrong. */
  static function editing():Void {
    final editor = SketchEditor(fixed());
    editor.selection.addEntity("curve");
    final clip = SketchTransforms.copy(editor);
    check(clip != null && SketchTransforms.paste(editor, clip, 0, 10).ok,
      "paste a spline");
    final copies =
      [for (entity in editor.sketch().entities()) if (entity.kind == "spline" && entity.id != "curve") entity];
    check(copies.length == 1 && copies[0].controls.length == 6, "a copy with its own control points");
    final s = solvedOf(editor);
    near(s.y(copies[0].controls[0]), 10, "moved 10 up");
    final cut = SketchOperations.split(editor, 5, 6, 0.05);
    check(!cut.ok, "a spline cannot be split");
  }

  static function saved():Void {
    final sketch = fixed();
    final document = Document();
    document.add(ConstrainedSketchFeature(sketch));
    final text = DocumentCodec.encode(document);
    final reloaded = DocumentCodec.decode(text, false, false);
    final loaded = cast(reloaded.featureAt(0), ConstrainedSketchFeature);
    var found:Null<SketchEntity> = null;
    for (entity in loaded.sketch().entities()) {
      if (entity.id == "curve")
        found = entity;
    }
    final spline:SketchEntity = found ?? throw Exception("Missing spline");
    check(spline.kind == "spline" && spline.degree == 3 && spline.controls.join(",") == "q0,q1,q2,q3,q4,q5",
      "the spline survives a save");
    check(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }

  static function model():Void {
    final spline = SketchEntity.spline("s", ["a", "b", "c", "d", "e"], 3, true);
    check(spline.pointIds().join(",") == "a,b,c,d,e" && spline.first == "a" && spline.second == "e"
      && spline.degree == 3 && spline.construction, "the spline entity");
    check(spline.withId("t").controls.length == 5 && spline.asConstruction(false).controls.length == 5
      && !spline.asConstruction(false).construction, "copies keep the controls");
    var refused = false;
    try SketchEntity.spline("x", ["a", "b", "c"], 3) catch (_:Exception) refused = true;
    check(refused, "too few control points for the degree");
  }
}
