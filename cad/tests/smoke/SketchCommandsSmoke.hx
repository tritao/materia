import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.CircleTool;
import materia.cad.sketch.edit.DimensionTool;
import materia.cad.sketch.edit.LineTool;
import materia.cad.sketch.edit.PolygonTool;
import materia.cad.sketch.edit.RectangleTool;
import materia.cad.sketch.edit.SketchConstrainer;
import materia.cad.sketch.edit.SketchDimensions;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchToolHarness;
import materia.cad.sketch.edit.SlotTool;

/**
  constraints applied to the selection, the Dimension tool and what a dimension
  does when it would over-constrain, and the slot and polygon tools, whose results are checked by the area of the
  profile they make.
 */
class SketchCommandsSmoke {
  public static function run():Void {
    constraints();
    dimensions();
    dimensionTool();
    slots();
    polygons();
  }

  static function fresh():SketchToolHarness
    return SketchToolHarness(SketchEditor(ConstrainedSketch()));

  static function solved(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchCommandsSmoke: the draft has no solution";
    return result;
  }

  static function count(editor:SketchEditor, kind:String):Int
    return [for (constraint in editor.sketch().constraints()) if (constraint.kind == kind) constraint].length;

  /** Two lines drawn with Ctrl so nothing snaps or is inferred: line0 from (0,0) to (10,3), line1 from (0,10) to (8,18). */
  static function twoLines():SketchToolHarness {
    final h = fresh();
    h.editor.setTool(LineTool());
    h.ctrl = true;
    h.click(0, 0).click(10, 3).key("Enter").click(0, 10).click(8, 17).key("Enter");
    h.ctrl = false;
    h.editor.setTool(materia.cad.sketch.edit.SelectTool());
    return h;
  }

  static function constraints():Void {
    final h = twoLines();
    final editor = h.editor;
    expect(editor.sketch().entities().length == 2 && editor.sketch().constraints().length == 0, "two free lines");
    h.click(5, 1.5).click(4, 13.5, true);
    expect(editor.selection.entities().length == 2, "both selected");
    final result = SketchConstrainer.apply(editor, "parallel");
    expect(result.ok && count(editor, "parallel") == 1, "parallel: " + result.message);
    expect(solved(editor).diagnostic.converged, "and it solves");
    expect(!SketchConstrainer.apply(editor, "parallel").ok, "not twice");
    final conflict = SketchConstrainer.apply(editor, "perpendicular");
    expect(!conflict.ok && conflict.message.startsWith("that conflicts with"),
      "parallel and perpendicular cannot both hold: " + conflict.message);
    expect(count(editor, "perpendicular") == 0 && count(editor, "parallel") == 1, "and the refused one was taken back");
    expect(SketchConstrainer.apply(editor, "equal").ok && count(editor, "equal") == 1, "equal lengths");
    expect(SketchConstrainer.apply(editor, "auto").ok && count(editor, "horizontal") + count(editor, "vertical") == 2,
      "auto makes each line level or upright");
    expect(!SketchConstrainer.apply(editor, "tangent").ok, "two lines cannot be tangent");

    // Points: coincident, a point on a line, midpoint, fix, symmetric.
    final p = twoLines();
    final points = p.editor.sketch().points();
    p.editor.selection.clear();
    p.editor.selection.addPoint(points[1].id);
    p.editor.selection.addPoint(points[3].id);
    expect(SketchConstrainer.apply(p.editor, "coincident").ok && count(p.editor, "coincident") == 1,
      "two points made one");
    expect(!SketchConstrainer.apply(p.editor, "coincident").ok, "not twice");
    p.editor.selection.clear();
    p.editor.selection.addPoint(points[2].id);
    p.editor.selection.addEntity("line0");
    expect(SketchConstrainer.apply(p.editor, "coincident").ok && count(p.editor, "pointOn") == 1,
      "a point and a line: the point is held on it");
    p.editor.selection.clear();
    p.editor.selection.addPoint(points[0].id);
    p.editor.selection.addEntity("line1");
    expect(SketchConstrainer.apply(p.editor, "midpoint").ok && count(p.editor, "midpoint") == 1, "midpoint");
    p.editor.selection.clear();
    p.editor.selection.addEntity("line0");
    expect(SketchConstrainer.apply(p.editor, "fix").ok && count(p.editor, "fixed") == 2,
      "fixing a line fixes both its ends");
    expect(!SketchConstrainer.apply(p.editor, "midpoint").ok, "a line alone is not a midpoint");
    p.editor.selection.clear();
    expect(!SketchConstrainer.apply(p.editor, "fix").ok
      && SketchConstrainer.apply(p.editor, "fix").message == "select something to constrain", "nothing selected");
    expect(SketchConstrainer.kinds().length == 13, "the toolbar's kinds");

    // A circle and a line: tangent. Two circles: concentric and equal.
    final c = fresh();
    c.editor.setTool(CircleTool());
    c.ctrl = true;
    c.click(0, 0).click(5, 0).click(20, 0).click(24, 0);
    c.editor.setTool(LineTool());
    c.click(-10, 12).click(10, 11).key("Enter");
    c.editor.setTool(materia.cad.sketch.edit.SelectTool());
    c.ctrl = false;
    final circleIds = [for (entity in c.editor.sketch().entities()) if (entity.kind == "circle") entity.id];
    expect(circleIds.length == 2, "two circles drawn");
    c.editor.selection.clear();
    c.editor.selection.addEntity(circleIds[0]);
    c.editor.selection.addEntity(circleIds[1]);
    expect(SketchConstrainer.apply(c.editor, "equal").ok && count(c.editor, "equal") == 1, "equal circles");
    expect(SketchConstrainer.apply(c.editor, "concentric").ok && count(c.editor, "concentric") == 1,
      "concentric circles");
    c.editor.selection.clear();
    final lineId = [for (entity in c.editor.sketch().entities()) if (entity.kind == "line") entity.id][0];
    c.editor.selection.addEntity(circleIds[0]);
    c.editor.selection.addEntity(lineId);
    expect(SketchConstrainer.apply(c.editor, "tangent").ok && count(c.editor, "tangent") == 1,
      "a line and a circle: tangent");
    expect(solved(c.editor).diagnostic.converged, "and it solves");
  }

  static function dimensions():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(RectangleTool());
    h.click(0, 0).click(10, 5);
    editor.cancel();
    editor.selection.clear();
    editor.selection.addEntity("line0");
    final made = SketchDimensions.create(editor);
    expect(made.ok && made.created != null && made.message == "", "a line: its length: " + made.message);
    final dimension =
      [for (constraint in editor.sketch().constraints()) if (constraint.kind == "distance") constraint][0];
    expect(Math.abs(dimension.value - 10) < 1e-9, "starts at the measured 10: " + dimension.value);
    expect(editor.selection.constraints().join(",") == dimension.id, "and is selected, ready to be typed over");
    expect(SketchDimensions.setValue(editor, dimension.id, "12").ok, "typing 12");
    near(solved(editor).x("p1") - solved(editor).x("p0"), 12, "the rectangle is 12 wide");
    expect(SketchDimensions.setValue(editor, dimension.id, "1 in").ok, "typing 1 in");
    near(solved(editor).x("p1") - solved(editor).x("p0"), 25.4, "inches convert");
    final bad = SketchDimensions.setValue(editor, dimension.id, "abc");
    expect(!bad.ok && bad.message.contains("unknown parameter"), "an unknown name: " + bad.message);
    final negative = SketchDimensions.setValue(editor, dimension.id, "-3");
    expect(!negative.ok && negative.message.contains("larger than zero"),
      "a distance must be positive: " + negative.message);
    near(solved(editor).x("p1") - solved(editor).x("p0"), 25.4, "a refused value changes nothing");

    // The same line again: the width is already determined, so this is a measurement.
    editor.selection.clear();
    editor.selection.addEntity("line0");
    final again = SketchDimensions.create(editor);
    expect(again.ok && again.message.contains("reference"),
      "a second dimension of a dimensioned line becomes a reference: " + again.message);
    expect([for (constraint in editor.sketch().constraints()) if (constraint.reference) constraint].length == 1,
      "marked as one");
    final reference = [for (constraint in editor.sketch().constraints()) if (constraint.reference) constraint][0];
    near(solved(editor).measured(reference.id), 25.4, "and it measures");
    expect(SketchDimensions.toggleReference(editor, reference.id).ok, "a reference can be made to drive");
    expect(SketchDimensions.toggleReference(editor, dimension.id).ok,
      "and the original made a measurement, which gives the width back");

    // Two points: aligned, horizontal, vertical (M cycles through them). A point and a line. Two lines.
    final points = fresh();
    points.editor.setTool(RectangleTool());
    points.click(0, 0).click(10, 5);
    points.editor.cancel();
    points.editor.selection.clear();
    points.editor.selection.addPoint("p0");
    points.editor.selection.addPoint("p2");
    expect(SketchDimensions.modes(points.editor) == 3, "two points can be dimensioned three ways");
    final diagonal = SketchDimensions.create(points.editor, 0);
    final found =
      [for (constraint in points.editor.sketch().constraints()) if (constraint.kind == "distance") constraint][0];
    near(found.value, Math.sqrt(125), "the diagonal");
    expect(diagonal.ok, "made");
    points.editor.selection.clear();
    points.editor.selection.addPoint("p0");
    points.editor.selection.addPoint("p2");
    SketchDimensions.create(points.editor, 2);
    final vertical =
      [for (constraint in points.editor.sketch().constraints()) if (constraint.kind == "verticalDistance")
      constraint][0];
    near(vertical.value, 5, "the vertical offset");
    points.editor.selection.clear();
    points.editor.selection.addPoint("p3");
    points.editor.selection.addEntity("line0");
    final side = SketchDimensions.create(points.editor);
    final sideValue =
      [for (constraint in points.editor.sketch().constraints()) if (constraint.kind == "lineDistance") constraint][0];
    near(Math.abs(sideValue.value), 5, "a corner is 5 from the bottom side");
    expect(side.ok, "made: " + side.message);
    points.editor.selection.clear();
    points.editor.selection.addEntity("line0");
    points.editor.selection.addEntity("line1");
    final corner = SketchDimensions.create(points.editor);
    final angle =
      [for (constraint in points.editor.sketch().constraints()) if (constraint.kind == "angle") constraint][0];
    expect(corner.ok && Math.abs(Math.abs(angle.value) - Math.PI / 2) < 1e-9,
      "two lines: the angle between them, a right angle here: " + angle.value);
    expect(angle.reference && !SketchDimensions.setValue(points.editor, angle.id, "60").ok,
      "the rectangle already holds its right angle, so the measurement is read-only");

    final bend = fresh();
    bend.editor.setTool(LineTool());
    bend.click(0, 0).click(10, 0).click(14, 6);
    bend.editor.cancel();
    bend.editor.selection.clear();
    bend.editor.selection.addEntity("line0");
    bend.editor.selection.addEntity("line1");
    expect(SketchDimensions.create(bend.editor).ok, "dimension a free angle");
    final driving = [for (c in bend.editor.sketch().constraints()) if (c.kind == "angle") c][0];
    expect(!driving.reference && SketchDimensions.setValue(bend.editor, driving.id, "60").ok, "typed in degrees");
    near([for (c in bend.editor.sketch().constraints()) if (c.id == driving.id) c.value][0], Math.PI / 3,
      "driving angle is stored in radians");

    // A circle: radius, then diameter.
    final circle = fresh();
    circle.editor.setTool(CircleTool());
    circle.click(0, 0).click(3, 4);
    circle.editor.cancel();
    circle.editor.selection.clear();
    circle.editor.selection.addEntity("circle0");
    expect(SketchDimensions.modes(circle.editor) == 2, "a circle: radius or diameter");
    SketchDimensions.create(circle.editor, 1);
    final diameter =
      [for (constraint in circle.editor.sketch().constraints()) if (constraint.kind == "diameter") constraint][0];
    near(diameter.value, 10, "diameter 10");
    expect(SketchDimensions.setValue(circle.editor, diameter.id, "20").ok, "typed");
    near(solved(circle.editor).radius("circle0"), 10, "radius 10");
    circle.editor.selection.clear();
    expect(!SketchDimensions.create(circle.editor).ok, "nothing selected, nothing to dimension");
  }

  static function dimensionTool():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(RectangleTool());
    h.click(0, 0).click(10, 5);
    editor.cancel();
    final tool = DimensionTool();
    editor.setTool(tool);
    h.click(5, 0.01);
    expect(editor.selection.entities().join(",") == "line0" && editor.sketch().constraints().length == 4,
      "picking only selects");
    h.click(30, 30);
    expect(tool.lastCreated != null && tool.message == "", "clicking empty space places the dimension");
    expect(editor.sketch().constraints().length == 5, "one dimension added");
    // Two points then M then Enter: a horizontal distance.
    h.click(0, 0).click(10, 5);
    expect(editor.selection.points().length == 2, "two points picked");
    h.key("m").key("Enter");
    expect([for (constraint in editor.sketch().constraints()) if (constraint.kind == "horizontalDistance") constraint]
      .length == 1, "M chose the horizontal distance");
    expect(editor.cancel(), "Escape clears what was picked");
  }

  static function slots():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(SlotTool());
    h.click(0, 0).click(10, 0);
    expect(editor.preview().arcs.length == 0, "no width yet, so nothing but the centres");
    h.move(5, 2);
    expect(editor.preview().arcs.length == 10 && editor.preview().lines.length == 8,
      "with its sides and both ends: " + editor.preview().arcs.length + "/" + editor.preview().lines.length);
    h.click(5, 2);
    final sketch = editor.sketch();
    expect([for (e in sketch.entities()) if (e.kind == "line") e].length == 2
      && [for (e in sketch.entities()) if (e.kind == "arc") e].length == 2, "two lines and two arcs");
    expect(count(editor, "tangent") == 4 && count(editor, "equal") == 1, "four tangents and equal ends");
    expect(solved(editor).diagnostic.converged, "and it solves");
    final face = SketchProfile.build(sketch, solved(editor));
    near(face.shape.area(), 40 + 4 * Math.PI, "the area of a 10-long, 4-wide slot", 1e-3);
    face.close();
    // A slot on the other diagonal is the same slot.
    final back = fresh();
    back.editor.setTool(SlotTool());
    back.click(0, 0).click(-8, -6).click(1, -4);
    final other = SketchProfile.build(back.editor.sketch(), solved(back.editor));
    expect(other.shape.area() > 0, "a slot drawn the other way round is a face too");
    other.close();
    expect(editor.cancel() || true, "Escape is harmless afterwards");
    final cancelled = fresh();
    cancelled.editor.setTool(SlotTool());
    cancelled.click(0, 0).click(5, 0);
    expect(cancelled.editor.cancel() && cancelled.editor.sketch().entities().length == 0,
      "Escape drops a half-drawn slot");
  }

  static function polygons():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(PolygonTool());
    h.click(0, 0).click(5, 0);
    final sketch = editor.sketch();
    expect([for (e in sketch.entities()) if (e.kind == "line") e].length == 6
      && [for (e in sketch.entities()) if (e.kind == "circle" && e.construction) e].length == 1,
      "six sides and a construction circle");
    expect(count(editor, "equal") == 5 && count(editor, "pointOn") == 6, "equal sides, corners on the circle");
    expect(solved(editor).diagnostic.converged, "it solves");
    final face = SketchProfile.build(sketch, solved(editor));
    near(face.shape.area(), 3 * Math.sqrt(3) / 2 * 25, "a hexagon of circumradius 5", 1e-3);
    face.close();
    // Circumscribed: the click is the middle of a side.
    final outer = fresh();
    outer.editor.setTool(PolygonTool(6, "circumscribed"));
    outer.click(0, 0).click(0, 5);
    final big = SketchProfile.build(outer.editor.sketch(), solved(outer.editor));
    near(big.shape.area(), 2 * Math.sqrt(3) * 25, "a hexagon whose sides are 5 from the centre", 1e-3);
    big.close();
    // Other counts.
    final square = fresh();
    square.editor.setTool(PolygonTool(4));
    square.click(0, 0).click(3, 0);
    final four = SketchProfile.build(square.editor.sketch(), solved(square.editor));
    near(four.shape.area(), 2 * 9, "a square of circumradius 3 has area 18", 1e-3);
    four.close();
    expect(PolygonTool(1).sides == 3, "a polygon has at least three sides");
    final centre = fresh();
    centre.editor.setTool(PolygonTool());
    centre.click(0, 0);
    expect(centre.editor.cancel() && centre.editor.sketch().entities().length == 0,
      "Escape drops a polygon with only its centre");
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchCommandsSmoke: " + message;
  }
}
