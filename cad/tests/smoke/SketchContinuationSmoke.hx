import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchBuilder;
import materia.cad.sketch.SketchChirality;
import materia.cad.sketch.SketchContinuation;
import materia.cad.sketch.SketchSession;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolvedSketch;

/**
  a dimension edit that moves far is solved by walking to it, a solve
  that fails still reports what it got as far as, and a shape's facing is a thing that can be compared.
 */
class SketchContinuationSmoke {
  public static function run():Void {
    jumpsAreWalked();
    facing();
    partialSolutions();
    nothingToWalk();
  }

  /** A four-bar with the crank at `angle` (radians). */
  static function fourBar(angle:Float):ConstrainedSketch {
    final s = SketchBuilder();
    final a = s.point(0, 0, "a");
    final d = s.point(8, 0, "d");
    final b = s.point(1.5, 2.6, "b");
    final c = s.point(5, 5.5, "c");
    final ad = s.line(a, d, "ad");
    final ab = s.line(a, b, "ab");
    s.line(b, c, "bc");
    s.line(d, c, "dc");
    s.fix(a).fix(d).distance(a, b, 3, "crank").angle(ad, ab, angle, "turn").distance(b, c, 7, "coupler").distance(d, c,
      5, "rocker");
    return s.sketch();
  }

  static function jumpsAreWalked():Void {
    final seed = fourBar(60 * Math.PI / 180).solve();
    // Typing 240 degrees where the crank was at 60 stalls a plain solve; the walk reaches the same pose a drag would.
    final far = fourBar(240 * Math.PI / 180);
    var plain:Null<SolvedSketch> = null;
    var plainFailed = false;
    try plain = materia.cad.sketch.SketchSolver.solve(far, seed) catch (_:SketchSolveError) plainFailed = true;
    final jumped = far.solve(seed);
    expect(jumped.diagnostic.converged, "the jump solves");
    // The crank is 3 long at 240 degrees from the ground link.
    near(jumped.x("b"), 3 * Math.cos(240 * Math.PI / 180), "crank end x");
    near(jumped.y("b"), 3 * Math.sin(240 * Math.PI / 180), "crank end y");
    // And it is the pose a sweep in small steps finds.
    var swept = seed;
    for (step in 1...25)
      swept = fourBar((60 + 180.0 * step / 24) * Math.PI / 180).solve(swept);
    near(jumped.x("c"), swept.x("c"), "the coupler end is where the sweep puts it", 1e-5);
    near(jumped.y("c"), swept.y("c"), "and above or below the line the same way", 1e-5);
    expect(plainFailed || plain != null,
      "(the plain solve either stalled or converged, which this test does not depend on)");
  }

  static function facing():Void {
    function triangle(apexY:Float):ConstrainedSketch {
      final s = SketchBuilder();
      final a = s.point(0, 0, "a");
      final b = s.point(10, 0, "b");
      final c = s.point(4, apexY, "c");
      s.line(a, c, "ac");
      s.line(b, c, "bc");
      s.fix(a).fix(b);
      return s.sketch();
    }
    function signatureOf(sketch:ConstrainedSketch):Map<String, Float> {
      final coordinates = Map<String, Array<Float>>();
      for (point in sketch.points())
        coordinates.set(point.id, [point.x, point.y]);
      return SketchChirality.signature(sketch, coordinates, Map());
    }
    final above = signatureOf(triangle(5));
    final mirrored = signatureOf(triangle(-5));
    final nearlyFlat = signatureOf(triangle(0.01));
    expect(!SketchChirality.flipped(above, above), "a shape does not flip against itself");
    expect(SketchChirality.flipped(above, mirrored), "its mirror image does");
    expect(!SketchChirality.flipped(nearlyFlat, mirrored), "a sign that was nearly zero means nothing");
    expect(!SketchChirality.flipped(above, Map()), "nothing to compare, nothing flipped");
    final keys = [for (key in above.keys()) key];
    expect(keys.length == 1 && keys[0] == "junction:ac:bc:c", "one junction, at c: " + keys.join(","));
  }

  static function partialSolutions():Void {
    // Two parts that share nothing: one solves, the other cannot (two fixed points 4 apart, 3 demanded).
    final s = SketchBuilder();
    final a = s.point(0, 0);
    final b = s.point(4, 0.2);
    final c = s.point(10, 0);
    final d = s.point(14, 0);
    final ab = s.line(a, b);
    final cd = s.line(c, d);
    s.fix(a).horizontal(ab).length(ab, 5, "healthy").fix(c).fix(d).length(cd, 3, "contradiction");
    final sketch = s.sketch();
    var error:Null<SketchSolveError> = null;
    try sketch.solve() catch (caught:SketchSolveError) error = caught;
    expect(error != null, "the sketch does not solve");
    final failure = error ?? throw Exception("Missing solve error");
    final partial:SolvedSketch = failure.partial ?? throw Exception("Missing partial");
    expect(failure.partial != null, "but says how far it got");
    near(partial.x("p1"), 5, "the healthy part is solved", 1e-6);
    near(partial.y("p1"), 0, "and level", 1e-6);
    expect(partial.failedPoints.join(",") == "p2,p3" || partial.failedPoints.join(",") == "p3,p2",
      "the failing part is named: " + partial.failedPoints.join(","));
    expect(partial.failedEntities.join(",") == "line5", "and its line: " + partial.failedEntities.join(","));
    expect(failure.diagnostic.constraintIds.contains("contradiction"), "the diagnosis still names the constraint");

    // A session keeps the last good solution and offers the partial one beside it.
    final good = ConstrainedSketch();
    for (point in sketch.points()) good.addPoint(point);
    for (entity in sketch.entities()) good.addEntity(entity);
    final session = SketchSession(good);
    expect(session.partialSolution == null && session.solution != null, "an unconstrained draft solves");
    final kept = session.solution;
    final solved = session.edit(function(draft:ConstrainedSketch):Void {
      for (constraint in sketch.constraints())
        draft.addConstraint(constraint);
    });
    expect(!solved && session.solution == null && session.partialSolution != null,
      "an edit that does not solve leaves a partial solution");
    expect(session.lastValidSolution == kept, "and the last good one");
    session.edit(function(draft:ConstrainedSketch):Void draft.removeConstraint("contradiction"));
    expect(session.partialSolution == null && session.solution != null, "repairing it clears the partial solution");
  }

  static function nothingToWalk():Void {
    final seed = fourBar(60 * Math.PI / 180).solve();
    expect(!SketchContinuation.moved(fourBar(60 * Math.PI / 180), seed), "no dimension changed: no walk");
    expect(SketchContinuation.moved(fourBar(100 * Math.PI / 180), seed), "one did: there is a walk");
    expect(SketchContinuation.solve(fourBar(60 * Math.PI / 180), seed, null, true) == null,
      "a walk with nowhere to go says so");
    // A sketch that is truly in conflict stays in conflict however it is approached.
    final s = SketchBuilder();
    final a = s.point(0, 0);
    final b = s.point(5, 0);
    s.fix(a).fix(b).distance(a, b, 5, "d");
    final fine = s.sketch();
    final seeded = fine.solve();
    final broken = ConstrainedSketch();
    for (point in fine.points()) broken.addPoint(point);
    for (constraint in fine.constraints())
      broken.addConstraint(constraint.id == "d" ? constraint.withValue(9) : constraint);
    var failed = false;
    try broken.solve(seeded) catch (_:SketchSolveError) failed = true;
    expect(failed, "two fixed points cannot be made 9 apart by walking");
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchContinuationSmoke: " + message;
  }
}
