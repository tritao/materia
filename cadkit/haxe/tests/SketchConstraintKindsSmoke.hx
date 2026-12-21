import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchBuilder;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolvedSketch;

/**
	midpoint, collinear, point symmetry, the signed horizontal, vertical and
	point-to-line distances, diameter and arc length, and the inactive flag. The analytic Jacobians are checked by
	`SketchJacobianSmoke`; this checks that each kind means what its name says once solved, measures as a
	reference dimension, and survives a save.
*/
class SketchConstraintKindsSmoke {
  public static function run():Void {
    geometry();
    signedDistances();
    referenceMeasures();
    inactiveConstraints();
    saved();
  }

  static function geometry():Void {
    // A midpoint, a collinear line and a point symmetric through a centre.
    var s = new SketchBuilder();
    var a = s.point(0, 0), b = s.point(10, 1), m = s.point(4, 2);
    var c = s.point(2, 0.2), d = s.point(12, 4);
    var ab = s.line(a, b), cd = s.line(c, d);
    var p = s.point(1, 1), q = s.point(7, 8), centre = s.point(3, 3);
    s.fix(a).fix(b).midpoint(m, ab).collinear(cd, ab).fix(c).fix(centre).fix(p).pointSymmetric(p, q, centre);
    var solved = solve(s.sketch());
    near(solved.x(m), 5, "midpoint x");
    near(solved.y(m), 0.5, "midpoint y");
    near(solved.x(q), 5, "symmetric x");
    near(solved.y(q), 5, "symmetric y");
    // cd lies on ab's line: both of its ends have ab's slope.
    near(cross(solved, a, b, a, c), 0, "collinear start");
    near(cross(solved, a, b, a, d), 0, "collinear end", 1e-6);
    expect(summaryOf(s.sketch()).indexOf("dof=") >= 0, "the sketch solves");

    // A diameter and an arc length about a fixed centre and start.
    var arcs = new SketchBuilder();
    var centrePoint = arcs.point(0, 0), start = arcs.point(4, 0), end = arcs.point(0.2, 3.9);
    var arc = arcs.arc(centrePoint, start, end);
    arcs.fix(centrePoint).diameter(arc, 8).fix(start).arcLength(arc, 4 * Math.PI / 2);
    var arcSolved = solve(arcs.sketch());
    near(arcSolved.radius(arc), 4, "diameter 8 is radius 4");
    var turn = Math.atan2(arcSolved.y(end), arcSolved.x(end)) - Math.atan2(arcSolved.y(start), arcSolved.x(start));
    near(4 * turn, 4 * Math.PI / 2, "arc length 2π gives a quarter turn of radius 4", 1e-5);
    // The same length clockwise goes the other way round.
    var clockwise = new SketchBuilder();
    var cc = clockwise.point(0, 0), cs = clockwise.point(4, 0), ce = clockwise.point(0, -4);
    var ca = clockwise.arc(cc, cs, ce, true);
    clockwise.fix(cc).fix(cs).arcLength(ca, 4 * Math.PI / 2);
    var turned = solve(clockwise.sketch());
    near(turned.x(ce), 0, "a clockwise quarter ends below the start x", 1e-5);
    near(turned.y(ce), -4, "a clockwise quarter ends below the start y", 1e-5);
  }

  /** Horizontal, vertical and point-to-line distances are signed: the sign says which side. */
  static function signedDistances():Void {
    for (sign in [1.0, -1.0]) {
      var s = new SketchBuilder();
      var a = s.point(0, 0),
        b = s.point(sign * 3, sign * 2),
        c = s.point(10, 0),
        d = s.point(10, 10),
        e = s.point(5, sign * 2);
      var line = s.line(c, d);
      s.fix(a).horizontalDistance(a, b, sign * 7).verticalDistance(a, b, sign * 4).fix(c).fix(d).lineDistance(e, line,
        sign * 3).verticalDistance(a, e, 1);
      var solved = solve(s.sketch());
      near(solved.x(b), sign * 7, "horizontal offset keeps its sign");
      near(solved.y(b), sign * 4, "vertical offset keeps its sign");
      // The line runs up from (10, 0): its right is +x, so a positive distance is x = 10 + 3.
      near(solved.x(e), 10 + sign * 3, "point-to-line distance is positive on the right");
    }
  }

  /** Reference dimensions of the new kinds measure after the solve and never constrain. */
  static function referenceMeasures():Void {
    var s = new SketchBuilder();
    var a = s.point(0, 0), b = s.point(6, -2), c = s.point(1, 5);
    var ab = s.line(a, b);
    s.fix(a).fix(b).fix(c);
    var sketch = s.sketch();
    var arcs = new SketchBuilder();
    var centre = arcs.point(0, 0), start = arcs.point(5, 0), end = arcs.point(0, 5);
    var arc = arcs.arc(centre, start, end);
    arcs.fix(centre).fix(start).fix(end);
    var arcSketch = arcs.sketch();
    sketch.addConstraint(SketchConstraint.horizontalDistance("h", a, b, 1).asReference())
      .addConstraint(SketchConstraint.verticalDistance("v", a, b, 1).asReference())
      .addConstraint(SketchConstraint.lineDistance("side", c, ab, 1).asReference());
    var solved = solve(sketch);
    near(solved.measured("h"), 6, "measured horizontal offset");
    near(solved.measured("v"), -2, "measured vertical offset");
    var length = Math.sqrt(40);
    near(solved.measured("side"), ((1 - 0) * (-2) - (5 - 0) * 6) / length, "measured signed side");
    expect(summaryOf(sketch) == "fully-constrained dof=0",
      "reference dimensions never over-constrain: " + summaryOf(sketch));
    arcSketch.addConstraint(SketchConstraint.diameter("d", arc,
      1).asReference()).addConstraint(SketchConstraint.arcLength("len", arc, 1).asReference());
    var arcSolved = solve(arcSketch);
    near(arcSolved.measured("d"), 10, "measured diameter");
    near(arcSolved.measured("len"), 5 * Math.PI / 2, "measured arc length");
  }

  /** An inactive constraint stays in the sketch and out of the solve. */
  static function inactiveConstraints():Void {
    var s = new SketchBuilder();
    var a = s.point(0, 0), b = s.point(9, 1);
    var ab = s.line(a, b);
    s.fix(a).horizontal(ab).length(ab, 10, "length");
    var active = s.sketch();
    expect(summaryOf(active) == "fully-constrained dof=0", "active: " + summaryOf(active));
    var off = new ConstrainedSketch();
    for (point in active.points()) off.addPoint(point);
    for (entity in active.entities()) off.addEntity(entity);
    for (constraint in active.constraints())
      off.addConstraint(constraint.id == "length" ? constraint.asInactive() : constraint);
    expect(summaryOf(off) == "under-constrained dof=1",
      "an inactive length leaves the line free to stretch: " + summaryOf(off));
    var conflict = new ConstrainedSketch();
    for (point in active.points()) conflict.addPoint(point);
    for (entity in active.entities()) conflict.addEntity(entity);
    for (constraint in active.constraints()) conflict.addConstraint(constraint);
    conflict.addConstraint(SketchConstraint.distance("short", a, b, 3).asInactive());
    expect(summaryOf(conflict) == "fully-constrained dof=0",
      "an inactive contradiction is ignored: " + summaryOf(conflict));
    // A dimension keeps its parameter while inactive.
    var document = new Document();
    var feature = document.add(new ConstrainedSketchFeature(off));
    near(feature.dimension("length").value, 10, "the parameter survives");
    document.close();
  }

  /** The new kinds and both flags survive a save. */
  static function saved():Void {
    var s = new SketchBuilder();
    var a = s.point(0, 0), b = s.point(8, 1), m = s.point(4, 0.5), c = s.point(1, 4), d = s.point(9, 5);
    var ab = s.line(a, b), cd = s.line(c, d);
    s.fix(a).midpoint(m, ab).collinear(cd, ab).horizontalDistance(a, b, 8).verticalDistance(a, c, 4).lineDistance(d, ab,
      -1.5)
      .pointSymmetric(a, b, m);
    var sketch = s.sketch();
    sketch.addConstraint(SketchConstraint.translated("shifted", c, a,
      ab)).addConstraint(SketchConstraint.rotated("turned", d, b, m, 0.5));
    sketch.addConstraint(SketchConstraint.horizontal("level", ab).asInactive());
    sketch.addConstraint(SketchConstraint.verticalDistance("spare", a, b, 1).asReference().asInactive().withValue(2));
    var document = new Document();
    var added = document.add(new ConstrainedSketchFeature(sketch));
    var text = DocumentCodec.encode(document);
    var reloaded = DocumentCodec.decode(text, false, false);
    var loaded:ConstrainedSketchFeature = cast reloaded.featureAt(0);
    var before = [for (constraint in sketch.constraints()) describe(constraint)].join("\n");
    var after = [for (constraint in loaded.sketch().constraints()) describe(constraint)].join("\n");
    expect(before == after, "constraints changed in the round trip\n" + before + "\n--\n" + after);
    expect(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }

  static function describe(constraint:SketchConstraint):String
    return '${constraint.id} ${constraint.kind} ${constraint.first} ${constraint.second} ${constraint.third} ${constraint.value} reference=${constraint.reference} inactive=${constraint.inactive}';

  static function cross(s:SolvedSketch, a:String, b:String, c:String, d:String):Float {
    var abx = s.x(b) - s.x(a), aby = s.y(b) - s.y(a), cdx = s.x(d) - s.x(c), cdy = s.y(d) - s.y(c);
    return (abx * cdy - aby * cdx) / Math.sqrt(abx * abx + aby * aby) / Math.sqrt(cdx * cdx + cdy * cdy);
  }

  static function solve(sketch:ConstrainedSketch):SolvedSketch {
    try {
      return sketch.solve();
    } catch (error:SketchSolveError) {
      throw "SketchConstraintKindsSmoke: the sketch did not solve: " + error.diagnostic.message + " "
        + error.diagnostic.constraintIds.join(",");
    }
  }

  static function summaryOf(sketch:ConstrainedSketch):String {
    try {
      var diagnostic = sketch.solve().diagnostic;
      return diagnostic.status + " dof=" + diagnostic.degreesOfFreedom;
    } catch (error:SketchSolveError) {
      return error.diagnostic.status;
    }
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchConstraintKindsSmoke: " + message;
  }
}
