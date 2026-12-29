import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.SketchArrays;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchKeymap;
import materia.cad.sketch.edit.SketchOperations;
import materia.cad.sketch.edit.SketchToolHarness;
import materia.cad.sketch.edit.SketchTransforms;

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
    final result = editor.solution();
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
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 5, 0));
    sketch.addEntity(SketchEntity.ellipse("e", "c", "m", 3));
    sketch.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.fixed("fm",
      "m")).addConstraint(SketchConstraint.radius("minor", "e", 3));
    return sketch;
  }

  static function pointsOnEllipses():Void {
    final sketch = base();
    // A point at x = 2 on the ellipse: y = 3 sqrt(1 - 4/25).
    sketch.addPoint(SketchPoint("p", 2, 2)).addConstraint(SketchConstraint.pointOn("on", "p", "e"));
    sketch.addPoint(SketchPoint("anchor", 2, 0)).addConstraint(SketchConstraint.fixed("fa", "anchor"));
    sketch.addConstraint(SketchConstraint.horizontalDistance("hx", "anchor", "p", 0));
    final solved = solve(sketch);
    near(solved.x("p"), 2, "x");
    near(solved.y("p"), 3 * Math.sqrt(1 - 4 / 25), "y on the ellipse");
  }

  static function tangentLines():Void {
    // The line y = 3 + k touches the ellipse (a = 5, b = 3) from above at its top: it must sit at y = 3.
    final sketch = base();
    sketch.addPoint(SketchPoint("l0", -6, 3.4)).addPoint(SketchPoint("l1", 6,
      3.4)).addEntity(SketchEntity.line("top", "l0", "l1"));
    sketch.addConstraint(SketchConstraint.horizontal("level", "top")).addConstraint(SketchConstraint.tangent("touch",
      "top", "e"));
    final solved = solve(sketch);
    near(solved.y("l0"), 3, "tangent from above");
    // And from the left: a vertical line at x = -5.
    final side = base();
    side.addPoint(SketchPoint("v0", -5.4, -4)).addPoint(SketchPoint("v1", -5.4,
      4)).addEntity(SketchEntity.line("left", "v0", "v1"));
    side.addConstraint(SketchConstraint.vertical("upright", "left")).addConstraint(SketchConstraint.tangent("touch",
      "left", "e"));
    near(solve(side).x("v0"), -5, "tangent from the left");
    // Tangency to a circle or another ellipse is refused, not silently wrong.
    final refused = base();
    refused.addPoint(SketchPoint("o", 9, 0)).addEntity(SketchEntity.circle("c2", "o",
      2)).addConstraint(SketchConstraint.tangent("bad", "e", "c2"));
    var thrown = false;
    try refused.solve() catch (_:SketchSolveError) thrown = true;
    check(thrown, "ellipse-circle tangency is refused");
  }

  static function arcs():Void {
    // An arc of the ellipse from the point at x = 4 (fixed there, on the ellipse) to the top, counterclockwise; the end is only told to be above the centre.
    final sketch = base();
    sketch.addPoint(SketchPoint("s", 4, 3 * Math.sqrt(1 - 16 / 25))).addPoint(SketchPoint("t", 0.3, 3.2));
    sketch.addEntity(SketchEntity.ellipseArc("arc", "c", "m", 3, "s", "t"));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.horizontalDistance("x-of-t",
      "c", "t", 0));
    final solved = solve(sketch);
    final q = [solved.x("s"), solved.y("s")];
    near(q[0] * q[0] / 25 + q[1] * q[1] / 9, 1, "the start is on the ellipse", 1e-6);
    final r = [solved.x("t"), solved.y("t")];
    near(r[0] * r[0] / 25 + r[1] * r[1] / 9, 1, "the end is on the ellipse", 1e-6);
    near(solved.x("t"), 0, "the end is above the centre");
    near(solved.y("t"), 3, "and so at the top of the ellipse");
  }

  static function dimensions():Void {
    // Radius is the minor radius; the major radius is the distance from the centre to the major end.
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 4, 1)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 1));
    sketch.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.horizontal("flat",
      "axis")).addEntity(SketchEntity.line("axis", "c", "m"));
    sketch.addConstraint(SketchConstraint.distance("major", "c", "m",
      6)).addConstraint(SketchConstraint.diameter("minor-diameter", "e", 5));
    final solved = solve(sketch);
    near(solved.x("m"), 6, "the major radius");
    near(solved.radius("e"), 2.5, "the minor radius from the diameter");
  }

  /** The solved ellipse as native geometry: where a line meets it, the nearest point, and an arc of it. */
  static function geometry():Void {
    final sketch = base();
    sketch.addPoint(SketchPoint("l0", -9, 1)).addPoint(SketchPoint("l1", 9,
      1)).addEntity(SketchEntity.line("cut", "l0", "l1"));
    sketch.addConstraint(SketchConstraint.fixed("f0", "l0")).addConstraint(SketchConstraint.fixed("f1", "l1"));
    // The upper half, counterclockwise from the right end to the left end.
    sketch.addPoint(SketchPoint("s", 5, 0)).addPoint(SketchPoint("t", -5, 0));
    sketch.addEntity(SketchEntity.ellipseArc("half", "c", "m", 3, "s", "t"));
    sketch.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    final solved = solve(sketch);
    final native = SketchGeometry.build(sketch, solved);
    final hits = native.intersections();
    // The line y = 1 meets the full ellipse twice and the upper half twice: ellipse/cut (2), half/cut (2); ellipse and half overlap.
    final withCut = [for (hit in hits) if (hit.first == "cut" || hit.second == "cut") hit];
    check(withCut.length == 4, "four meetings with the line: " + withCut.length);
    final x = 5 * Math.sqrt(1 - 1 / 9);
    for (hit in withCut)
      near(Math.abs(hit.x), x, "x of a meeting", 1e-6);
    final near2 = native.nearest(0, 10, 100);
    check(near2 != null && near2.distance > 6.99 && near2.distance < 7.01, "nearest point from above");
    final lines = native.polylines(0.01);
    check(lines.length == 3 && lines[0].length > 80,
      "tessellation of the ellipse: " + lines.length + " " + lines[0].length);
    native.close();
  }

  /** Profiles from ellipses: the faces features consume, with the right area. */
  static function profiles():Void {
    // A lone ellipse, a = 5 and b = 3: a face of area pi a b.
    final sketch = base();
    final solved = solve(sketch);
    final disc = SketchProfile.build(sketch, solved);
    near(disc.shape.area(), Math.PI * 15, "the area of an ellipse", 1e-6);
    disc.close();
    // Tilted so the minor semi-axis is the one along the major end: still pi a b.
    final wide = ConstrainedSketch();
    wide.addPoint(SketchPoint("c", 1, 1)).addPoint(SketchPoint("m", 1, 3)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 4));
    final wideSolved = solve(wide);
    final wideFace = SketchProfile.build(wide, wideSolved);
    near(wideFace.shape.area(), Math.PI * 8, "the minor semi-axis longer than the one placed", 1e-6);
    wideFace.close();
    // Half an ellipse closed by its chord: half the area.
    final half = base();
    half.addPoint(SketchPoint("s", 5, 0)).addPoint(SketchPoint("t", -5, 0));
    half.addEntity(SketchEntity.ellipseArc("upper", "c", "m", 3, "s", "t")).addEntity(SketchEntity.line("chord", "t",
      "s"));
    half.addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    final halfSketch = ConstrainedSketch();
    for (point in half.points()) {
      if (point.id != "m") halfSketch.addPoint(point);
    }
    halfSketch.addPoint(SketchPoint("m", 5, 0));
    for (entity in half.entities()) {
      if (entity.id != "e") halfSketch.addEntity(entity);
    }
    for (constraint in half.constraints()) {
      if (constraint.id != "minor") halfSketch.addConstraint(constraint);
    }
    final halfSolved = solve(halfSketch);
    final halfFace = SketchProfile.build(halfSketch, halfSolved);
    near(halfFace.shape.area(), Math.PI * 15 / 2, "half an ellipse", 1e-5);
    halfFace.close();
    // An ellipse with a circle inside it: a ring.
    final ring = base();
    ring.addPoint(SketchPoint("o", 0, 0.1)).addEntity(SketchEntity.circle("hole", "o", 1));
    final ringSolved = solve(ring);
    final ringFace = SketchProfile.build(ring, ringSolved);
    near(ringFace.shape.area(), Math.PI * 15 - Math.PI, "an ellipse with a round hole", 1e-5);
    ringFace.close();
  }

  /** Drawing one: centre, major end, a point it passes through. */
  static function tool():Void {
    final editor = SketchEditor(ConstrainedSketch());
    check(editor.keyDown("n") && editor.tool().name() == "ellipse", "n picks the ellipse tool");
    final harness = SketchToolHarness(editor);
    harness.click(2, 1).click(7, 1);
    check(editor.sketch().entities().length == 0, "two clicks make nothing yet");
    harness.move(4, 3);
    final preview = editor.preview();
    check(preview.ellipses.length == 5 && Math.abs(preview.ellipses[2] - 5) < 1e-9
      && Math.abs(preview.ellipses[3] - 2) < 1e-9, "the preview ellipse: " + preview.ellipses);
    harness.click(4, 3);
    var found:Null<SketchEntity> = null;
    for (entity in editor.sketch().entities()) {
      if (entity.kind == "ellipse")
        found = entity;
    }
    check(found != null, "an ellipse was made");
    final solved = solvedOf(editor);
    final ellipse:SketchEntity = found ?? throw Exception("Missing ellipse");
    near(solved.x(ellipse.first), 2, "centre x");
    near(solved.x(ellipse.second ?? throw Exception("Missing second point")), 7, "major end x");
    near(solved.radius(ellipse.id), 2, "minor radius");
    check(editor.undo() && editor.sketch().entities().length == 0, "drawing it undoes");
    // A third click on the axis has no width: ignored, the tool keeps waiting.
    harness.click(2, 1).click(7, 1).click(4, 1);
    check(editor.sketch().entities().length == 0, "no width, no ellipse");
    check(SketchKeymap.toolFor("tool:ellipse") != null, "the keymap has it");
  }

  /** The editing commands know ellipses: copies, mirrors, scaling and arrays keep them ellipses, and trimming is refused rather than wrong. */
  static function editing():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 2));
    sketch.addPoint(SketchPoint("a0", -3, -9)).addPoint(SketchPoint("a1", -3,
      9)).addEntity(SketchEntity.line("axis", "a0", "a1"));
    final editor = SketchEditor(sketch);
    editor.selection.addEntity("e");
    // Mirrored across the vertical line x = -3: the centre lands at x = -6 and the minor radius is held equal.
    check(SketchTransforms.mirror(editor, "axis").ok, "mirror an ellipse");
    final copies =
      [for (entity in editor.sketch().entities()) if (entity.kind == "ellipse" && entity.id != "e") entity];
    check(copies.length == 1, "one mirrored ellipse");
    final s = solvedOf(editor);
    near(s.x(copies[0].first), -6, "mirrored centre");
    near(s.x(copies[0].second ?? throw Exception("Missing second point")), -10, "mirrored major end");
    near(s.radius(copies[0].id), 2, "same minor radius");
    // Scaling carries the minor radius with it.
    final scaled = SketchEditor(ConstrainedSketch().addPoint(SketchPoint("c", 0,
      0)).addPoint(SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e", "c", "m", 2)));
    scaled.selection.addEntity("e");
    check(SketchTransforms.scale(scaled, 0, 0, 2).ok, "scale an ellipse");
    final scaledSol = solvedOf(scaled);
    near(scaledSol.radius("e"), 4, "scaled minor radius");
    near(scaledSol.x("m"), 8, "scaled major end");
    // Copy and paste.
    final pasted = SketchEditor(ConstrainedSketch().addPoint(SketchPoint("c", 0,
      0)).addPoint(SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e", "c", "m", 2)));
    pasted.selection.addEntity("e");
    final clip = SketchTransforms.copy(pasted);
    check(clip != null && SketchTransforms.paste(pasted, clip, 0, 10).ok,
      "paste an ellipse");
    check([for (entity in pasted.sketch().entities()) if (entity.kind == "ellipse") entity].length == 2,
      "two ellipses");
    // An array of an elliptic arc.
    final arc = ConstrainedSketch();
    arc.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 4, 0)).addPoint(SketchPoint("s", 4,
      0)).addPoint(SketchPoint("t", 0, 2));
    arc.addEntity(SketchEntity.ellipseArc("q", "c", "m", 2, "s", "t"));
    arc.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.fixed("fm",
      "m")).addConstraint(SketchConstraint.fixed("fs", "s")).addConstraint(SketchConstraint.fixed("ft", "t"));
    final arrayed = SketchEditor(arc);
    arrayed.selection.addEntity("q");
    check(SketchArrays.polar(arrayed, 0, 0, Math.PI, 2).ok, "a polar array of an elliptic arc");
    final quarters = [for (entity in arrayed.sketch().entities()) if (entity.kind == "ellipseArc") entity];
    check(quarters.length == 2, "two arcs");
    final turned = solvedOf(arrayed);
    near(turned.x(quarters[1].first), 0, "the copy is about the same centre");
    near(turned.x(quarters[1].second ?? throw Exception("Missing second point")), -4,
      "its major end is turned half way round");
    // Trimming and splitting say no.
    final cut = ConstrainedSketch();
    cut.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 4, 0)).addEntity(SketchEntity.ellipse("e",
      "c", "m", 2));
    cut.addPoint(SketchPoint("p", 0, -5)).addPoint(SketchPoint("q", 0, 5)).addEntity(SketchEntity.line("v", "p",
      "q"));
    final trimmed = SketchEditor(cut);
    check(!SketchOperations.split(trimmed, 2.8284271247, 1.4142135624, 0.05).ok, "an ellipse cannot be split");
    check(trimmed.sketch().entities().length == 2, "nothing changed");
    // Trimmed by the line x = 0 (which cuts it at (0, 2) and (0, -2)): the right part goes, and what is left is an elliptic arc of the same ellipse.
    check(SketchOperations.trim(trimmed, 2.8284271247, 1.4142135624, 0.05).ok, "trim an ellipse");
    var left:Null<SketchEntity> = null;
    for (entity in trimmed.sketch().entities()) {
      if (entity.id == "e")
        left = entity;
    }
    final kept:SketchEntity = left ?? throw Exception("Missing kept part");
    check(kept.kind == "ellipseArc", "the ellipse became an arc of itself");
    final after = solvedOf(trimmed);
    check(after.x(kept.third ?? throw Exception("Missing third point")) <= 1e-6
      && after.x(kept.fourth ?? throw Exception("Missing fourth point")) <= 1e-6, "the arc is the left part");
    near(after.radius("e"), 2, "same minor radius");
    near(after.x(kept.third ?? throw Exception("Missing third point")), 0, "an end on the cutter");
    // Trim an elliptic arc in the middle: it becomes two arcs of one ellipse with the same minor radius.
    final whole = ConstrainedSketch();
    whole.addPoint(SketchPoint("c", 0, 0)).addPoint(SketchPoint("m", 4, 0)).addPoint(SketchPoint("s", 4,
      0)).addPoint(SketchPoint("t", -4, 0));
    whole.addEntity(SketchEntity.ellipseArc("up", "c", "m", 2, "s", "t"));
    whole.addPoint(SketchPoint("l0", 1, -1)).addPoint(SketchPoint("l1", 1,
      5)).addEntity(SketchEntity.line("cut1", "l0", "l1"));
    whole.addPoint(SketchPoint("k0", -1, -1)).addPoint(SketchPoint("k1", -1,
      5)).addEntity(SketchEntity.line("cut2", "k0", "k1"));
    final middle = SketchEditor(whole);
    check(SketchOperations.trim(middle, 0, 2, 0.05).ok, "trim the middle of an elliptic arc");
    final pieces = [for (entity in middle.sketch().entities()) if (entity.kind == "ellipseArc") entity];
    check(pieces.length == 2, "two arcs: " + pieces.length);
    final equalRadii =
      [for (constraint in middle.sketch().constraints()) if (constraint.kind == "equal") constraint].length;
    check(equalRadii == 1, "held to the same ellipse");
  }

  static function saved():Void {
    final sketch = base();
    sketch.addPoint(SketchPoint("s", 5, 0)).addPoint(SketchPoint("t", 0, 3));
    sketch.addEntity(SketchEntity.ellipseArc("arc", "c", "m", 3, "s", "t", {clockwise: true}));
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
    check(arc.kind == "ellipseArc" && arc.third == "s" && arc.fourth == "t" && arc.clockwise && arc.radius == 3,
      "the elliptic arc survives a save");
    check(DocumentCodec.encode(reloaded) == text, "re-encoding differs");
    reloaded.close();
    document.close();
  }
}
