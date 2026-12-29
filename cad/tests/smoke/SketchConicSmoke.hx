import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConic;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchToolHarness;
import materia.cad.sketch.edit.SketchTransforms;

/** conic arcs by rho, as a rational quadratic Bezier with the apex's weight rho / (1 - rho). */
class SketchConicSmoke {
  public static function run():Void {
    curve();
    solving();
    largeSketch();
    geometry();
    tool();
    saved();
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchConicSmoke: " + message;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-9):Void
    check(Math.abs(actual - expected) <= tolerance, what + ": expected " + expected + ", got " + actual);

  static function solve(sketch:ConstrainedSketch):SolvedSketch {
    try {
      return sketch.solve();
    } catch (error:SketchSolveError) {
      throw "SketchConicSmoke: does not solve: " + error.diagnostic.message;
    }
  }

  static function curve():Void {
    // The weight is rho / (1 - rho); one half is a parabola (weight 1, an ordinary Bezier).
    near(SketchConic.weight(0.5), 1, "a half is a parabola");
    near(SketchConic.weight(0.25), 1 / 3, "weight for rho = 1/4");
    // The quarter of the unit circle: S = (1, 0), E = (0, 1), apex (1, 1), weight cos 45 degrees: rho = w / (1 + w).
    final w = Math.sqrt(0.5);
    final quarterControl = {sx: 1.0, sy: 0.0, px: 1.0, py: 1.0, ex: 0.0, ey: 1.0};
    for (step in 0...11) {
      final at = SketchConic.point(quarterControl, w, step / 10);
      near(Math.sqrt(at[0] * at[0] + at[1] * at[1]), 1, "on the unit circle at " + step, 1e-12);
    }
    // The tangent is the derivative.
    for (u in [0.2, 0.5, 0.8]) {
      final h = 1e-6;
      final a = SketchConic.point(quarterControl, w, u - h);
      final b = SketchConic.point(quarterControl, w, u + h);
      final t = SketchConic.tangent(quarterControl, w, u);
      near(t[0], (b[0] - a[0]) / (2 * h), "tangent x", 1e-6);
      near(t[1], (b[1] - a[1]) / (2 * h), "tangent y", 1e-6);
    }
    // The nearest point of a ray from the origin is where it crosses the circle.
    final found = SketchConic.foot(quarterControl, w / (1 + w), 3, 3);
    near(found.r, -(Math.sqrt(18) - 1),
      "signed distance of (3, 3) from the arc (outside: on the right of the counterclockwise walk)", 1e-6);
    final rho = w / (1 + w);
    near(SketchConic.weight(rho), w, "rho and weight");
  }

  /** The unit circle's quarter, from S = (4, 0) to E = (0, 4) with apex (4, 4): radius 4. */
  static function quarter():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("s", 4, 0)).addPoint(SketchPoint("p", 4, 4)).addPoint(SketchPoint("e", 0,
      4));
    final w = Math.sqrt(0.5);
    sketch.addEntity(SketchEntity.conic("arc", "s", "p", "e", w / (1 + w)));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("fp",
      "p")).addConstraint(SketchConstraint.fixed("fe", "e"));
    return sketch;
  }

  static function solving():Void {
    // A point on the arc at x = 2.4: its place on the quarter circle of radius 4 (y = 3.2) fixes rho, since the point is the only thing holding it.
    final sketch = quarter();
    sketch.addPoint(SketchPoint("q", 2.4, 3.0)).addConstraint(SketchConstraint.pointOn("on", "q", "arc"));
    sketch.addPoint(SketchPoint("ref", 2.4, 0)).addConstraint(SketchConstraint.fixed("fr",
      "ref")).addConstraint(SketchConstraint.horizontalDistance("same-x", "ref", "q", 0));
    sketch.addConstraint(SketchConstraint.verticalDistance("high", "ref", "q", 3.2));
    final solved = solve(sketch);
    final w = SketchConic.weight(solved.radius("arc"));
    near(w, Math.sqrt(0.5), "the point on a circle's arc makes the weight cos 45 degrees", 1e-5);
    // A horizontal line tangent to the arc rests on its highest point: the arc ends at E = (0, 4) and S = (4, 0), the circle's top is at E.
    final tangent = quarter();
    tangent.addPoint(SketchPoint("a", -2, 4.4)).addPoint(SketchPoint("b", 6,
      4.4)).addEntity(SketchEntity.line("top", "a", "b"));
    tangent.addConstraint(SketchConstraint.horizontal("level", "top")).addConstraint(SketchConstraint.tangent("rest",
      "top", "arc"));
    final top = solve(tangent);
    near(top.y("a"), 4, "the line rests on the top of the arc", 1e-5);
    // Tangency to a circle is refused.
    final refused = quarter();
    refused.addPoint(SketchPoint("o", 9, 9)).addEntity(SketchEntity.circle("c", "o",
      2)).addConstraint(SketchConstraint.tangent("bad", "arc", "c"));
    var thrown = false;
    try refused.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "conic-circle tangency is refused");
    // G1 with a line at the start: the apex is on the line's extension; G2 is refused.
    final join = ConstrainedSketch();
    join.addPoint(SketchPoint("a", 0, -3)).addPoint(SketchPoint("s", 4, 0)).addPoint(SketchPoint("p", 4.1,
      3)).addPoint(SketchPoint("e", 0, 4));
    join.addEntity(SketchEntity.line("run", "a", "s")).addEntity(SketchEntity.conic("arc", "s", "p", "e", 0.5));
    join.addConstraint(SketchConstraint.fixed("fa", "a")).addConstraint(SketchConstraint.fixed("fs",
      "s")).addConstraint(SketchConstraint.fixed("fe", "e"));
    join.addConstraint(SketchConstraint.verticalDistance("rise", "s", "p", 3));
    join.addConstraint(SketchConstraint.g1("smooth", "run", "arc", "s"));
    final joined = solve(join);
    final run = [4.0 - 0.0, 0.0 - -3.0];
    final out = [joined.x("p") - 4, joined.y("p") - 0];
    near(run[0] * out[1] - run[1] * out[0], 0, "the arc leaves along the line", 1e-6);
    final curved = ConstrainedSketch();
    for (point in join.points()) curved.addPoint(point);
    for (entity in join.entities()) curved.addEntity(entity);
    for (constraint in join.constraints()) {
      curved.addConstraint(constraint.kind == "g1" ? SketchConstraint.g2("smooth",
        "run", "arc", "s") : constraint);
    }
    var thrownG2 = false;
    try curved.solve() catch (_:SketchSolveError) thrownG2 = true;
    check(thrownG2, "G2 with a conic is refused");
  }

  /** rho is a ratio: on a sketch a million times larger it is still found as exactly as on a small one. */
  static function largeSketch():Void {
    for (scale in [1e-6, 1.0, 1e6]) {
      final sketch = ConstrainedSketch();
      sketch.addPoint(SketchPoint("s", 4 * scale, 0)).addPoint(SketchPoint("p", 4 * scale,
        4 * scale)).addPoint(SketchPoint("e", 0, 4 * scale));
      final w = Math.sqrt(0.5);
      sketch.addEntity(SketchEntity.conic("arc", "s", "p", "e", 0.3));
      sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("fp",
        "p")).addConstraint(SketchConstraint.fixed("fe", "e"));
      sketch.addPoint(SketchPoint("q", 2.4 * scale, 3.1 * scale)).addConstraint(SketchConstraint.pointOn("on", "q",
        "arc"));
      sketch.addPoint(SketchPoint("ref", 2.4 * scale, 0)).addConstraint(SketchConstraint.fixed("fr",
        "ref")).addConstraint(SketchConstraint.horizontalDistance("same-x", "ref", "q", 0));
      sketch.addConstraint(SketchConstraint.verticalDistance("high", "ref", "q", 3.2 * scale));
      final solved = solve(sketch);
      near(SketchConic.weight(solved.radius("arc")), w, "the weight at scale " + scale, 1e-5);
    }
  }

  static function geometry():Void {
    final sketch = quarter();
    sketch.addEntity(SketchEntity.line("chord", "e", "s"));
    final solved = solve(sketch);
    final native = SketchGeometry.build(sketch, solved);
    final hits = native.intersections();
    check(hits.length >= 2, "the chord meets the arc at its ends: " + hits.length);
    final found = native.nearest(8, 8, 100);
    check(found != null, "a nearest point");
    final region = native.regions();
    check(region.length == 1, "the arc and its chord enclose one region");
    near(region[0].area, Math.PI * 16 / 4 - 8, "the circular segment", 1e-9);
    native.close();
    // A face from it.
    final face = SketchProfile.build(sketch, solved);
    near(face.shape.area(), Math.PI * 4 - 8, "the face of a conic and its chord", 1e-8);
    face.close();
    // Copy keeps the conic and its rho (a ratio, so it does not scale: but scaling the points does).
    final editor = SketchEditor(quarter());
    editor.selection.addEntity("arc");
    check(SketchTransforms.scale(editor, 0, 0, 2).ok, "scale a conic");
    final scaledSolution = editor.solution();
    if (scaledSolution == null) throw "SketchConicSmoke: expected solution after scaling";
    near(scaledSolution.radius("arc"), Math.sqrt(0.5) / (1 + Math.sqrt(0.5)), "rho is a ratio and stays", 1e-9);
    near(scaledSolution.x("s"), 8, "its points scale", 1e-9);
    final copy = SketchEditor(quarter());
    copy.selection.addEntity("arc");
    final clip = SketchTransforms.copy(copy);
    check(clip != null && SketchTransforms.paste(copy, clip, 0, 10).ok,
      "paste a conic");
    check([for (entity in copy.sketch().entities()) if (entity.kind == "conic") entity].length == 2, "two conics");
  }

  static function tool():Void {
    final editor = SketchEditor(ConstrainedSketch());
    check(editor.keyDown("v") && editor.tool().name() == "conic", "v picks the conic tool");
    final harness = SketchToolHarness(editor);
    // Start (4, 0), end (0, 4), apex (4, 4), then a shoulder click on the circle at (2.83, 2.83): on the line from the chord's middle (2, 2) to the apex, at 0.414 of the way.
    harness.click(4, 0).click(0, 4).click(4, 4);
    check(editor.sketch().entities().length == 0, "nothing until the shoulder or Enter");
    harness.click(2 + 2 * 0.41421356, 2 + 2 * 0.41421356);
    var found:Null<SketchEntity> = null;
    for (entity in editor.sketch().entities()) {
      if (entity.kind == "conic")
        found = entity;
    }
    check(found != null, "a conic was made");
    final conic:SketchEntity = found ?? throw Exception("Missing conic");
    near(conic.radius, 0.41421356, "rho from the shoulder click", 1e-6);
    check(editor.undo() && editor.sketch().entities().length == 0, "it undoes");
    // Enter finishes with a parabola.
    harness.click(0, 0).click(6, 0).click(3, 4);
    check(editor.keyDown("Enter"), "Enter finishes");
    final parabola:SketchEntity = [for (entity in editor.sketch().entities()) if (entity.kind == "conic") entity][0]
      ?? throw Exception("Missing parabola");
    near(parabola.radius, 0.5, "a parabola by default");
  }

  static function saved():Void {
    final sketch = quarter();
    final document = Document();
    document.add(ConstrainedSketchFeature(sketch));
    final text = DocumentCodec.encode(document);
    final reloaded = DocumentCodec.decode(text, false, false);
    final loaded = cast(reloaded.featureAt(0), ConstrainedSketchFeature);
    var found:Null<SketchEntity> = null;
    for (entity in loaded.sketch().entities()) {
      if (entity.id == "arc")
        found = entity;
    }
    final arc:SketchEntity = found ?? throw Exception("Missing arc");
    check(arc.kind == "conic" && arc.first == "s" && arc.second == "p" && arc.third == "e" && arc.radius > 0.4,
      "the conic survives a save");
    check(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }
}
