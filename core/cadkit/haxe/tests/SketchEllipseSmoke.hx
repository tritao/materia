import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchArrays;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchKeymap;
import cadkit.sketch.edit.SketchOperations;
import cadkit.sketch.edit.SketchToolHarness;
import cadkit.sketch.edit.SketchTransforms;

/**
  ellipses and elliptic arcs as solver entities. An ellipse is a centre, the end of its major semi-axis
  and a minor radius. This checks that the constraints mean what they say once solved; the Jacobians are checked by `SketchJacobianSmoke`.
 */
class SketchEllipseSmoke {
  public static function run():Void {
    pointsOnEllipses();
    tangentLines();
    arcs();
    dimensions();
    geometry();
    profiles();
    tool();
    editing();
    saved();
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchEllipseSmoke: " + message;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    check(Math.abs(actual - expected) <= tolerance, what + ": expected " + expected + ", got " + actual);

  static function solvedOf(editor:SketchEditor):SolvedSketch {
    var result = editor.solution();
    if (result == null)
      throw "SketchEllipseSmoke: expected solution";
    return result;
  }

  static function solve(sketch:ConstrainedSketch):SolvedSketch {
    try {
      return sketch.solve();
    } catch (error:SketchSolveError) {
      throw "SketchEllipseSmoke: does not solve: " + error.diagnostic.message;
    }
  }

  /** Centre (0,0) fixed, major end (5,0) fixed, minor radius 3. */
  static function base():ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 5, 0));
    sketch.addEntity(SketchEntity.ellipse("e", "c", "m", 3));
    sketch.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.fixed("fm",
      "m")).addConstraint(SketchConstraint.radius("minor", "e", 3));
    return sketch;
  }

  static function pointsOnEllipses():Void {
    var sketch = base();
    // A point at x = 2 on the ellipse: y = 3 sqrt(1 - 4/25).
    sketch.addPoint(new SketchPoint("p", 2, 2)).addConstraint(SketchConstraint.pointOn("on", "p", "e"));
    sketch.addPoint(new SketchPoint("anchor", 2, 0)).addConstraint(SketchConstraint.fixed("fa", "anchor"));
    sketch.addConstraint(SketchConstraint.horizontalDistance("hx", "anchor", "p", 0));
    var solved = solve(sketch);
    near(solved.x("p"), 2, "x");
    near(solved.y("p"), 3 * Math.sqrt(1 - 4 / 25), "y on the ellipse");
  }

  static function tangentLines():Void {
    // The line y = 3 + k touches the ellipse (a = 5, b = 3) from above at its top: it must sit at y = 3.
    var sketch = base();
    sketch.addPoint(new SketchPoint("l0", -6, 3.4)).addPoint(new SketchPoint("l1", 6,
      3.4)).addEntity(SketchEntity.line("top", "l0", "l1"));
    sketch.addConstraint(SketchConstraint.horizontal("level", "top")).addConstraint(SketchConstraint.tangent("touch",
      "top", "e"));
    var solved = solve(sketch);
    near(solved.y("l0"), 3, "tangent from above");
    // And from the left: a vertical line at x = -5.
    var side = base();
    side.addPoint(new SketchPoint("v0", -5.4, -4)).addPoint(new SketchPoint("v1", -5.4,
      4)).addEntity(SketchEntity.line("left", "v0", "v1"));
    side.addConstraint(SketchConstraint.vertical("upright", "left")).addConstraint(SketchConstraint.tangent("touch",
      "left", "e"));
    near(solve(side).x("v0"), -5, "tangent from the left");
    // Tangency to a circle or another ellipse is refused, not silently wrong.
    var refused = base();
    refused.addPoint(new SketchPoint("o", 9, 0)).addEntity(SketchEntity.circle("c2", "o",
      2)).addConstraint(SketchConstraint.tangent("bad", "e", "c2"));
    var thrown = false;
    try refused.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "ellipse-circle tangency is refused");
  }

  static function arcs():Void {
    // An arc of the ellipse from the point at x = 4 (fixed there, on the ellipse) to the top, counterclockwise; the end is only told to be above the centre.
    var sketch = base();
    sketch.addPoint(new SketchPoint("s", 4, 3 * Math.sqrt(1 - 16 / 25))).addPoint(new SketchPoint("t", 0.3, 3.2));
    sketch.addEntity(SketchEntity.ellipseArc("arc", "c", "m", 3, "s", "t"));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.horizontalDistance("x-of-t",
      "c", "t", 0));
    var solved = solve(sketch);
    var q = [solved.x("s"), solved.y("s")];
    near(q[0] * q[0] / 25 + q[1] * q[1] / 9, 1, "the start is on the ellipse", 1e-6);
    var r = [solved.x("t"), solved.y("t")];
    near(r[0] * r[0] / 25 + r[1] * r[1] / 9, 1, "the end is on the ellipse", 1e-6);
    near(solved.x("t"), 0, "the end is above the centre");
    near(solved.y("t"), 3, "and so at the top of the ellipse");
  }

  static function dimensions():Void {
    // Radius is the minor radius; the major radius is the distance from the centre to the major end.
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 4, 1)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 1));
    sketch.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.horizontal("flat",
      "axis")).addEntity(SketchEntity.line("axis", "c", "m"));
    sketch.addConstraint(SketchConstraint.distance("major", "c", "m",
      6)).addConstraint(SketchConstraint.diameter("minor-diameter", "e", 5));
    var solved = solve(sketch);
    near(solved.x("m"), 6, "the major radius");
    near(solved.radius("e"), 2.5, "the minor radius from the diameter");
  }

  /** The solved ellipse as native geometry: where a line meets it, the nearest point, and an arc of it. */
  static function geometry():Void {
    var sketch = base();
    sketch.addPoint(new SketchPoint("l0", -9, 1)).addPoint(new SketchPoint("l1", 9,
      1)).addEntity(SketchEntity.line("cut", "l0", "l1"));
    sketch.addConstraint(SketchConstraint.fixed("f0", "l0")).addConstraint(SketchConstraint.fixed("f1", "l1"));
    // The upper half, counterclockwise from the right end to the left end.
    sketch.addPoint(new SketchPoint("s", 5, 0)).addPoint(new SketchPoint("t", -5, 0));
    sketch.addEntity(SketchEntity.ellipseArc("half", "c", "m", 3, "s", "t"));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    var solved = solve(sketch);
    var native = SketchGeometry.build(sketch, solved);
    var hits = native.intersections();
    // The line y = 1 meets the full ellipse twice and the upper half twice: ellipse/cut (2), half/cut (2); ellipse and half overlap.
    var withCut = [for (hit in hits) if (hit.first == "cut" || hit.second == "cut") hit];
    check(withCut.length == 4, "four meetings with the line: " + withCut.length);
    var x = 5 * Math.sqrt(1 - 1 / 9);
    for (hit in withCut)
      near(Math.abs(hit.x), x, "x of a meeting", 1e-6);
    var near2 = native.nearest(0, 10, 100);
    check(near2 != null && near2.distance > 6.99 && near2.distance < 7.01, "nearest point from above");
    var lines = native.polylines(0.01);
    check(lines.length == 3 && lines[0].length > 80,
      "tessellation of the ellipse: " + lines.length + " " + lines[0].length);
    native.close();
  }

  /** Profiles from ellipses: the faces features consume, with the right area. */
  static function profiles():Void {
    // A lone ellipse, a = 5 and b = 3: a face of area pi a b.
    var sketch = base();
    var solved = solve(sketch);
    var disc = SketchProfile.build(sketch, solved);
    near(disc.shape.area(), Math.PI * 15, "the area of an ellipse", 1e-6);
    disc.close();
    // Tilted so the minor semi-axis is the one along the major end: still pi a b.
    var wide = new ConstrainedSketch();
    wide.addPoint(new SketchPoint("c", 1, 1)).addPoint(new SketchPoint("m", 1, 3)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 4));
    var wideSolved = solve(wide);
    var wideFace = SketchProfile.build(wide, wideSolved);
    near(wideFace.shape.area(), Math.PI * 8, "the minor semi-axis longer than the one placed", 1e-6);
    wideFace.close();
    // Half an ellipse closed by its chord: half the area.
    var half = base();
    half.addPoint(new SketchPoint("s", 5, 0)).addPoint(new SketchPoint("t", -5, 0));
    half.addEntity(SketchEntity.ellipseArc("upper", "c", "m", 3, "s", "t")).addEntity(SketchEntity.line("chord", "t",
      "s"));
    half.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    var halfSketch = new ConstrainedSketch();
    for (point in half.points()) {
      if (point.id != "m") halfSketch.addPoint(point);
    }
    halfSketch.addPoint(new SketchPoint("m", 5, 0));
    for (entity in half.entities()) {
      if (entity.id != "e") halfSketch.addEntity(entity);
    }
    for (constraint in half.constraints()) {
      if (constraint.id != "minor") halfSketch.addConstraint(constraint);
    }
    var halfSolved = solve(halfSketch);
    var halfFace = SketchProfile.build(halfSketch, halfSolved);
    near(halfFace.shape.area(), Math.PI * 15 / 2, "half an ellipse", 1e-5);
    halfFace.close();
    // An ellipse with a circle inside it: a ring.
    var ring = base();
    ring.addPoint(new SketchPoint("o", 0, 0.1)).addEntity(SketchEntity.circle("hole", "o", 1));
    var ringSolved = solve(ring);
    var ringFace = SketchProfile.build(ring, ringSolved);
    near(ringFace.shape.area(), Math.PI * 15 - Math.PI, "an ellipse with a round hole", 1e-5);
    ringFace.close();
  }

  /** Drawing one: centre, major end, a point it passes through. */
  static function tool():Void {
    var editor = new SketchEditor(new ConstrainedSketch());
    check(editor.keyDown("n") && editor.tool().name() == "ellipse", "n picks the ellipse tool");
    var harness = new SketchToolHarness(editor);
    harness.click(2, 1).click(7, 1);
    check(editor.sketch().entities().length == 0, "two clicks make nothing yet");
    harness.move(4, 3);
    var preview = editor.preview();
    check(preview.ellipses.length == 5 && Math.abs(preview.ellipses[2] - 5) < 1e-9
      && Math.abs(preview.ellipses[3] - 2) < 1e-9, "the preview ellipse: " + preview.ellipses);
    harness.click(4, 3);
    var found:Null<SketchEntity> = null;
    for (entity in editor.sketch().entities()) {
      if (entity.kind == "ellipse")
        found = entity;
    }
    check(found != null, "an ellipse was made");
    var solved = solvedOf(editor);
    var ellipse:SketchEntity = found ?? throw new Exception("Missing ellipse");
    near(solved.x(ellipse.first), 2, "centre x");
    near(solved.x(ellipse.second ?? throw new Exception("Missing second point")), 7, "major end x");
    near(solved.radius(ellipse.id), 2, "minor radius");
    check(editor.undo() && editor.sketch().entities().length == 0, "drawing it undoes");
    // A third click on the axis has no width: ignored, the tool keeps waiting.
    harness.click(2, 1).click(7, 1).click(4, 1);
    check(editor.sketch().entities().length == 0, "no width, no ellipse");
    check(SketchKeymap.toolFor("tool:ellipse") != null, "the keymap has it");
  }

  /** The editing commands know ellipses: copies, mirrors, scaling and arrays keep them ellipses, and trimming is refused rather than wrong. */
  static function editing():Void {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 2));
    sketch.addPoint(new SketchPoint("a0", -3, -9)).addPoint(new SketchPoint("a1", -3,
      9)).addEntity(SketchEntity.line("axis", "a0", "a1"));
    var editor = new SketchEditor(sketch);
    editor.selection.addEntity("e");
    // Mirrored across the vertical line x = -3: the centre lands at x = -6 and the minor radius is held equal.
    check(SketchTransforms.mirror(editor, "axis").ok, "mirror an ellipse");
    var copies = [for (entity in editor.sketch().entities()) if (entity.kind == "ellipse" && entity.id != "e") entity];
    check(copies.length == 1, "one mirrored ellipse");
    var s = solvedOf(editor);
    near(s.x(copies[0].first), -6, "mirrored centre");
    near(s.x(copies[0].second ?? throw new Exception("Missing second point")), -10, "mirrored major end");
    near(s.radius(copies[0].id), 2, "same minor radius");
    // Scaling carries the minor radius with it.
    var scaled = new SketchEditor(new ConstrainedSketch().addPoint(new SketchPoint("c", 0,
      0)).addPoint(new SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e", "c", "m", 2)));
    scaled.selection.addEntity("e");
    check(SketchTransforms.scale(scaled, 0, 0, 2).ok, "scale an ellipse");
    var scaledSol = solvedOf(scaled);
    near(scaledSol.radius("e"), 4, "scaled minor radius");
    near(scaledSol.x("m"), 8, "scaled major end");
    // Copy and paste.
    var pasted = new SketchEditor(new ConstrainedSketch().addPoint(new SketchPoint("c", 0,
      0)).addPoint(new SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e", "c", "m", 2)));
    pasted.selection.addEntity("e");
    var clip = SketchTransforms.copy(pasted);
    check(clip != null && SketchTransforms.paste(pasted, clip, 0, 10).ok,
      "paste an ellipse");
    check([for (entity in pasted.sketch().entities()) if (entity.kind == "ellipse") entity].length == 2,
      "two ellipses");
    // An array of an elliptic arc.
    var arc = new ConstrainedSketch();
    arc.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 4, 0)).addPoint(new SketchPoint("s", 4,
      0)).addPoint(new SketchPoint("t", 0, 2));
    arc.addEntity(SketchEntity.ellipseArc("q", "c", "m", 2, "s", "t"));
    arc.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.fixed("fm",
      "m")).addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    var arrayed = new SketchEditor(arc);
    arrayed.selection.addEntity("q");
    check(SketchArrays.polar(arrayed, 0, 0, Math.PI, 2).ok, "a polar array of an elliptic arc");
    var quarters = [for (entity in arrayed.sketch().entities()) if (entity.kind == "ellipseArc") entity];
    check(quarters.length == 2, "two arcs");
    var turned = solvedOf(arrayed);
    near(turned.x(quarters[1].first), 0, "the copy is about the same centre");
    near(turned.x(quarters[1].second ?? throw new Exception("Missing second point")), -4,
      "its major end is turned half way round");
    // Trimming and splitting say no.
    var cut = new ConstrainedSketch();
    cut.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 2));
    cut.addPoint(new SketchPoint("p", 0, -5)).addPoint(new SketchPoint("q", 0, 5)).addEntity(SketchEntity.line("v", "p",
      "q"));
    var trimmed = new SketchEditor(cut);
    check(!SketchOperations.split(trimmed, 2.8284271247, 1.4142135624, 0.05).ok, "an ellipse cannot be split");
    check(trimmed.sketch().entities().length == 2, "nothing changed");
    // Trimmed by the line x = 0 (which cuts it at (0, 2) and (0, -2)): the right part goes, and what is left is an elliptic arc of the same ellipse.
    check(SketchOperations.trim(trimmed, 2.8284271247, 1.4142135624, 0.05).ok, "trim an ellipse");
    var left:Null<SketchEntity> = null;
    for (entity in trimmed.sketch().entities()) {
      if (entity.id == "e")
        left = entity;
    }
    var kept:SketchEntity = left ?? throw new Exception("Missing kept part");
    check(kept.kind == "ellipseArc", "the ellipse became an arc of itself");
    var after = solvedOf(trimmed);
    check(after.x(kept.third ?? throw new Exception("Missing third point")) <= 1e-6
      && after.x(kept.fourth ?? throw new Exception("Missing fourth point")) <= 1e-6, "the arc is the left part");
    near(after.radius("e"), 2, "same minor radius");
    near(after.x(kept.third ?? throw new Exception("Missing third point")), 0, "an end on the cutter");
    // Trim an elliptic arc in the middle: it becomes two arcs of one ellipse with the same minor radius.
    var whole = new ConstrainedSketch();
    whole.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("m", 4, 0)).addPoint(new SketchPoint("s", 4,
      0)).addPoint(new SketchPoint("t", -4, 0));
    whole.addEntity(SketchEntity.ellipseArc("up", "c", "m", 2, "s", "t"));
    whole.addPoint(new SketchPoint("l0", 1, -1)).addPoint(new SketchPoint("l1", 1,
      5)).addEntity(SketchEntity.line("cut1", "l0", "l1"));
    whole.addPoint(new SketchPoint("k0", -1, -1)).addPoint(new SketchPoint("k1", -1,
      5)).addEntity(SketchEntity.line("cut2", "k0", "k1"));
    var middle = new SketchEditor(whole);
    check(SketchOperations.trim(middle, 0, 2, 0.05).ok, "trim the middle of an elliptic arc");
    var pieces = [for (entity in middle.sketch().entities()) if (entity.kind == "ellipseArc") entity];
    check(pieces.length == 2, "two arcs: " + pieces.length);
    var equalRadii =
      [for (constraint in middle.sketch().constraints()) if (constraint.kind == "equal") constraint].length;
    check(equalRadii == 1, "held to the same ellipse");
  }

  static function saved():Void {
    var sketch = base();
    sketch.addPoint(new SketchPoint("s", 5, 0)).addPoint(new SketchPoint("t", 0, 3));
    sketch.addEntity(SketchEntity.ellipseArc("arc", "c", "m", 3, "s", "t", true));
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
    check(arc.kind == "ellipseArc" && arc.third == "s" && arc.fourth == "t" && arc.clockwise && arc.radius == 3,
      "the elliptic arc survives a save");
    check(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }
}
