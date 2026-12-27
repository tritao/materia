import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConic;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchToolHarness;
import cadkit.sketch.edit.SketchTransforms;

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
    var w = Math.sqrt(0.5);
    for (step in 0...11) {
      var at = SketchConic.point(1, 0, 1, 1, 0, 1, w, step / 10);
      near(Math.sqrt(at[0] * at[0] + at[1] * at[1]), 1, "on the unit circle at " + step, 1e-12);
    }
    // The tangent is the derivative.
    for (u in [0.2, 0.5, 0.8]) {
      var h = 1e-6,
        a = SketchConic.point(1, 0, 1, 1, 0, 1, w, u - h),
        b = SketchConic.point(1, 0, 1, 1, 0, 1, w, u + h),
        t = SketchConic.tangent(1, 0, 1, 1, 0, 1, w, u);
      near(t[0], (b[0] - a[0]) / (2 * h), "tangent x", 1e-6);
      near(t[1], (b[1] - a[1]) / (2 * h), "tangent y", 1e-6);
    }
    // The nearest point of a ray from the origin is where it crosses the circle.
    var found = SketchConic.foot(1, 0, 1, 1, 0, 1, w / (1 + w), 3, 3);
    near(found.r, -(Math.sqrt(18) - 1),
      "signed distance of (3, 3) from the arc (outside: on the right of the counterclockwise walk)", 1e-6);
    var rho = w / (1 + w);
    near(SketchConic.weight(rho), w, "rho and weight");
  }

  /** The unit circle's quarter, from S = (4, 0) to E = (0, 4) with apex (4, 4): radius 4. */
  static function quarter():ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("s", 4, 0)).addPoint(new SketchPoint("p", 4, 4)).addPoint(new SketchPoint("e", 0,
      4));
    var w = Math.sqrt(0.5);
    sketch.addEntity(SketchEntity.conic("arc", "s", "p", "e", w / (1 + w)));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("fp",
      "p")).addConstraint(SketchConstraint.fixed("fe", "e"));
    return sketch;
  }

  static function solving():Void {
    // A point on the arc at x = 2.4: its place on the quarter circle of radius 4 (y = 3.2) fixes rho, since the point is the only thing holding it.
    var sketch = quarter();
    sketch.addPoint(new SketchPoint("q", 2.4, 3.0)).addConstraint(SketchConstraint.pointOn("on", "q", "arc"));
    sketch.addPoint(new SketchPoint("ref", 2.4, 0)).addConstraint(SketchConstraint.fixed("fr",
      "ref")).addConstraint(SketchConstraint.horizontalDistance("same-x", "ref", "q", 0));
    sketch.addConstraint(SketchConstraint.verticalDistance("high", "ref", "q", 3.2));
    var solved = solve(sketch);
    var w = SketchConic.weight(solved.radius("arc"));
    near(w, Math.sqrt(0.5), "the point on a circle's arc makes the weight cos 45 degrees", 1e-5);
    // A horizontal line tangent to the arc rests on its highest point: the arc ends at E = (0, 4) and S = (4, 0), the circle's top is at E.
    var tangent = quarter();
    tangent.addPoint(new SketchPoint("a", -2, 4.4)).addPoint(new SketchPoint("b", 6,
      4.4)).addEntity(SketchEntity.line("top", "a", "b"));
    tangent.addConstraint(SketchConstraint.horizontal("level", "top")).addConstraint(SketchConstraint.tangent("rest",
      "top", "arc"));
    var top = solve(tangent);
    near(top.y("a"), 4, "the line rests on the top of the arc", 1e-5);
    // Tangency to a circle is refused.
    var refused = quarter();
    refused.addPoint(new SketchPoint("o", 9, 9)).addEntity(SketchEntity.circle("c", "o",
      2)).addConstraint(SketchConstraint.tangent("bad", "arc", "c"));
    var thrown = false;
    try refused.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "conic-circle tangency is refused");
    // G1 with a line at the start: the apex is on the line's extension; G2 is refused.
    var join = new ConstrainedSketch();
    join.addPoint(new SketchPoint("a", 0, -3)).addPoint(new SketchPoint("s", 4, 0)).addPoint(new SketchPoint("p", 4.1,
      3)).addPoint(new SketchPoint("e", 0, 4));
    join.addEntity(SketchEntity.line("run", "a", "s")).addEntity(SketchEntity.conic("arc", "s", "p", "e", 0.5));
    join.addConstraint(SketchConstraint.fixed("fa", "a")).addConstraint(SketchConstraint.fixed("fs",
      "s")).addConstraint(SketchConstraint.fixed("fe", "e"));
    join.addConstraint(SketchConstraint.verticalDistance("rise", "s", "p", 3));
    join.addConstraint(SketchConstraint.g1("smooth", "run", "arc", "s"));
    var joined = solve(join);
    var run = [4.0 - 0.0, 0.0 - -3.0];
    var out = [joined.x("p") - 4, joined.y("p") - 0];
    near(run[0] * out[1] - run[1] * out[0], 0, "the arc leaves along the line", 1e-6);
    var curved = new ConstrainedSketch();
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
      var sketch = new ConstrainedSketch();
      sketch.addPoint(new SketchPoint("s", 4 * scale, 0)).addPoint(new SketchPoint("p", 4 * scale,
        4 * scale)).addPoint(new SketchPoint("e", 0, 4 * scale));
      var w = Math.sqrt(0.5);
      sketch.addEntity(SketchEntity.conic("arc", "s", "p", "e", 0.3));
      sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("fp",
        "p")).addConstraint(SketchConstraint.fixed("fe", "e"));
      sketch.addPoint(new SketchPoint("q", 2.4 * scale, 3.1 * scale)).addConstraint(SketchConstraint.pointOn("on", "q",
        "arc"));
      sketch.addPoint(new SketchPoint("ref", 2.4 * scale, 0)).addConstraint(SketchConstraint.fixed("fr",
        "ref")).addConstraint(SketchConstraint.horizontalDistance("same-x", "ref", "q", 0));
      sketch.addConstraint(SketchConstraint.verticalDistance("high", "ref", "q", 3.2 * scale));
      var solved = solve(sketch);
      near(SketchConic.weight(solved.radius("arc")), w, "the weight at scale " + scale, 1e-5);
    }
  }

  static function geometry():Void {
    var sketch = quarter();
    sketch.addEntity(SketchEntity.line("chord", "e", "s"));
    var solved = solve(sketch);
    var native = SketchGeometry.build(sketch, solved);
    var hits = native.intersections();
    check(hits.length >= 2, "the chord meets the arc at its ends: " + hits.length);
    var found = native.nearest(8, 8, 100);
    check(found != null, "a nearest point");
    var region = native.regions();
    check(region.length == 1, "the arc and its chord enclose one region");
    near(region[0].area, Math.PI * 16 / 4 - 8, "the circular segment", 1e-9);
    native.close();
    // A face from it.
    var face = SketchProfile.build(sketch, solved);
    near(face.shape.area(), Math.PI * 4 - 8, "the face of a conic and its chord", 1e-8);
    face.close();
    // Copy keeps the conic and its rho (a ratio, so it does not scale: but scaling the points does).
    var editor = new SketchEditor(quarter());
    editor.selection.addEntity("arc");
    check(SketchTransforms.scale(editor, 0, 0, 2).ok, "scale a conic");
    var scaledSolution = editor.solution();
    if (scaledSolution == null) throw "SketchConicSmoke: expected solution after scaling";
    near(scaledSolution.radius("arc"), Math.sqrt(0.5) / (1 + Math.sqrt(0.5)), "rho is a ratio and stays", 1e-9);
    near(scaledSolution.x("s"), 8, "its points scale", 1e-9);
    var copy = new SketchEditor(quarter());
    copy.selection.addEntity("arc");
    var clip = SketchTransforms.copy(copy);
    check(clip != null && SketchTransforms.paste(copy, clip, 0, 10).ok,
      "paste a conic");
    check([for (entity in copy.sketch().entities()) if (entity.kind == "conic") entity].length == 2, "two conics");
  }

  static function tool():Void {
    var editor = new SketchEditor(new ConstrainedSketch());
    check(editor.keyDown("v") && editor.tool().name() == "conic", "v picks the conic tool");
    var harness = new SketchToolHarness(editor);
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
    var conic:SketchEntity = found ?? throw new Exception("Missing conic");
    near(conic.radius, 0.41421356, "rho from the shoulder click", 1e-6);
    check(editor.undo() && editor.sketch().entities().length == 0, "it undoes");
    // Enter finishes with a parabola.
    harness.click(0, 0).click(6, 0).click(3, 4);
    check(editor.keyDown("Enter"), "Enter finishes");
    var parabola:SketchEntity = [for (entity in editor.sketch().entities()) if (entity.kind == "conic") entity][0]
      ?? throw new Exception("Missing parabola");
    near(parabola.radius, 0.5, "a parabola by default");
  }

  static function saved():Void {
    var sketch = quarter();
    var document = new Document();
    document.add(new ConstrainedSketchFeature(sketch));
    var text = DocumentCodec.encode(document);
    var reloaded = DocumentCodec.decode(text, false, false);
    var loaded = cast(reloaded.featureAt(0), ConstrainedSketchFeature);
    var found:Null<SketchEntity> = null;
    for (entity in loaded.sketch().entities()) {
      if (entity.id == "arc")
        found = entity;
    }
    var arc:SketchEntity = found ?? throw new Exception("Missing arc");
    check(arc.kind == "conic" && arc.first == "s" && arc.second == "p" && arc.third == "e" && arc.radius > 0.4,
      "the conic survives a save");
    check(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }
}
