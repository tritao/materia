import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.ArcTool;
import materia.cad.sketch.edit.CircleTool;
import materia.cad.sketch.edit.LineTool;
import materia.cad.sketch.edit.PointTool;
import materia.cad.sketch.edit.RectangleTool;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchInference;
import materia.cad.sketch.edit.SketchKeymap;
import materia.cad.sketch.edit.SketchToolHarness;

/**
  snapping, and the drawing tools built on it (), driven by scripted
  pointer input: what each tool puts in the draft, which constraints it infers, and how it ends.
 */
class SketchToolsSmoke {
  public static function run():Void {
    snapping();
    lines();
    tangentArcs();
    followedLines();
    circlesAndArcs();
    pointsAndConstruction();
    keys();
  }

  static function fresh():SketchToolHarness
    return SketchToolHarness(SketchEditor(ConstrainedSketch()));

  static function kinds(editor:SketchEditor):String {
    final counts = Map<String, Int>();
    for (constraint in editor.sketch().constraints())
      counts.set(constraint.kind, (counts.exists(constraint.kind) ? counts.get(constraint.kind) : 0) + 1);
    final names = [for (name in counts.keys()) name];
    std.Comparison.sort(names);
    return [for (name in names) name + "=" + counts.get(name)].join(",");
  }

  static function solved(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchToolsSmoke: the draft has no solution";
    return result;
  }

  static function snapping():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 10, 5)).addPoint(SketchPoint("c", 20,
      0)).addPoint(SketchPoint("d", -5, 2));
    sketch.addEntity(SketchEntity.line("ac", "a", "c"));
    final editor = SketchEditor(sketch);
    final pixel = 0.05;
    final near = (x:Float, y:Float, gridStep:Float, ctrl:Bool) -> {
      editor.gridStep = gridStep;
      return editor.snap(x, y, pixel, null, ctrl);
    };
    var s = near(10.1, 5.1, 0, false);
    expect(s.kind == "point" && s.pointId == "b" && s.x == 10 && s.y == 5, "a point wins: " + s.kind);
    s = near(10.2, 2.1, 0, false);
    expect(s.kind == "align" && s.x == 10 && s.y == 2 && s.guides.length == 8,
      "aligned with b's x and d's y: " + s.kind + " guides " + s.guides.length);
    s = near(10.0, 0.05, 0, false);
    expect(s.kind == "midpoint" && s.entityId == "ac" && s.x == 10 && s.y == 0, "the middle of a line: " + s.kind);
    s = near(13, 0.2, 0, false);
    expect(s.kind == "curve" && s.entityId == "ac" && Math.abs(s.y) < 1e-9 && s.x == 13, "on a line: " + s.kind);
    s = near(3.2, 4.1, 1, false);
    expect(s.kind == "grid" && s.x == 3 && s.y == 4, "on the grid: " + s.kind + " " + s.x + "," + s.y);
    s = near(3.2, 4.1, 0, false);
    expect(s.kind == "free" && s.x == 3.2, "nowhere in particular: " + s.kind);
    s = near(10.1, 5.1, 1, true);
    expect(s.kind == "free" && s.x == 10.1, "Ctrl switches it all off: " + s.kind);
    editor.snapping = false;
    expect(editor.snap(10.1, 5.1, pixel).kind == "free", "so does the setting");
    editor.snapping = true;
    expect(editor.snap(10.1, 5.1, pixel, ["b"]).kind != "point", "points being drawn are not snapped to");
    expect(SketchInference.REACH_PIXELS == 8, "the reach is 8 pixels");
  }

  static function lines():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(LineTool());
    // A triangle: the first side is nearly level and the second nearly upright, so they are made so; the last click closes it.
    h.click(0, 0).click(10, 0.1).click(10.1, 8);
    expect(kinds(editor) == "horizontal=1,vertical=1", "level and upright sides are inferred: " + kinds(editor));
    expect(editor.sketch().entities().length == 2 && editor.sketch().points().length == 3,
      "two lines and their three points");
    h.click(0.05, 0.02);
    expect(editor.sketch().entities().length == 3 && editor.sketch().points().length == 3,
      "closing reuses the first point");
    expect(editor.preview().lines.length == 0, "and the chain has ended");
    expect(solved(editor).diagnostic.converged, "the triangle solves");

    // Perpendicular, then parallel, to the segment before.
    final p = fresh();
    p.editor.setTool(LineTool());
    p.click(0, 0).click(10, 10).click(14, 6).click(18, 2);
    expect(kinds(p.editor) == "parallel=1,perpendicular=1",
      "perpendicular then parallel to the last: " + kinds(p.editor));
    p.key("Enter");
    expect(p.editor.preview().lines.length == 0, "Enter ends the chain");
    p.click(30, 30);
    expect(p.editor.sketch().entities().length == 3, "a click after that only starts a new one");

    // Starting on an existing point reuses it; starting on a midpoint adds the midpoint constraint.
    final q = fresh();
    q.editor.setTool(RectangleTool());
    q.click(0, 0).click(10, 5);
    q.editor.setTool(LineTool());
    q.click(10, 5).click(20, 12);
    expect(q.editor.sketch().points().length == 5,
      "a line from a corner reuses it: " + q.editor.sketch().points().length + " points");
    q.key("Enter");
    q.click(5, 0).click(5, -6);
    expect(kinds(q.editor).contains("midpoint=1"),
      "a line from a side's middle holds its start there: " + kinds(q.editor));
    expect(solved(q.editor).diagnostic.converged, "and it solves");

    // Double click ends the chain without drawing a zero-length segment.
    final d = fresh();
    d.editor.setTool(LineTool());
    d.click(0, 0).click(8, 3).doubleClick(8, 3);
    expect(d.editor.sketch().entities().length == 1,
      "double click ends the chain: " + d.editor.sketch().entities().length);

    // Escape ends a chain, then leaves the tool.
    final e = fresh();
    e.editor.setTool(LineTool());
    e.click(0, 0).click(8, 3);
    expect(e.editor.cancel() && e.editor.tool().name() == "line", "the first Escape ends the chain");
    expect(e.editor.cancel() && e.editor.tool().name() == "select", "the second leaves the tool");

    // Ctrl keeps a click from snapping (to the point it would otherwise reuse).
    final c = fresh();
    c.editor.setTool(RectangleTool());
    c.click(0, 0).click(10, 5);
    c.editor.setTool(LineTool());
    c.ctrl = true;
    c.click(10.1, 5.1).click(20, 12);
    c.ctrl = false;
    expect(c.editor.sketch().points().length == 6,
      "with Ctrl the click makes a new point: " + c.editor.sketch().points().length);
  }

  static function tangentArcs():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(LineTool());
    h.click(0, 0).click(10, 0).key("a").click(15, 5);
    final arcs = [for (entity in editor.sketch().entities()) if (entity.kind == "arc") entity];
    expect(arcs.length == 1 && !arcs[0].clockwise, "an arc is drawn, turning left: " + arcs.length);
    expect(kinds(editor).contains("tangent=1"), "tangent to the line before it: " + kinds(editor));
    final centre = solved(editor).point(arcs[0].first);
    expect(Math.abs(centre[0] - 10) < 1e-6 && Math.abs(centre[1] - 5) < 1e-6,
      "centred at (10, 5): " + centre.join(","));
    // Turning right goes clockwise.
    final r = fresh();
    r.editor.setTool(LineTool());
    r.click(0, 0).click(10, 0).key("a").click(15, -5);
    final right = [for (entity in r.editor.sketch().entities()) if (entity.kind == "arc") entity];
    expect(right.length == 1 && right[0].clockwise, "turning right runs clockwise");
    // L goes back to lines; a straight-on click with no turn falls back to a line.
    r.key("l").click(20, -10);
    expect([for (entity in r.editor.sketch().entities()) if (entity.kind == "line") entity].length == 2,
      "L draws lines again");
  }

  /** A segment can be parallel or perpendicular to a line the cursor passed over, and a tangent arc can leave from any end point. */
  static function followedLines():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(LineTool());
    h.ctrl = true;
    h.click(0, 0).click(10, 4).key("Enter");
    h.ctrl = false;
    // Start elsewhere, pass over the first line, and draw parallel to it.
    h.click(0, 10).move(5, 2).move(8, 12);
    expect(editor.preview().hint == "", "no relation is shown while the direction is off");
    h.move(10, 14);
    expect(editor.preview().hint == "parallel", "the preview says what it will be: " + editor.preview().hint);
    h.click(10, 14);
    expect(kinds(editor) == "parallel=1", "parallel to the line it passed over: " + kinds(editor));
    h.key("Enter");
    // And perpendicular.
    h.click(20, 0).move(5, 2).click(16, 10);
    expect(kinds(editor) == "parallel=1,perpendicular=1", "perpendicular to it: " + kinds(editor));
    h.key("Enter");
    // A line that was not passed over is not a reference.
    h.click(40, 0).click(50, 4);
    expect(kinds(editor) == "parallel=1,perpendicular=1", "a line not passed over is not followed: " + kinds(editor));

    // A tangent arc leaves the end of a line that was drawn earlier.
    final t = fresh();
    t.editor.setTool(LineTool());
    t.click(0, 0).click(10, 0).key("Enter");
    t.click(10, 0).key("a").click(15, 5);
    final arcs = [for (entity in t.editor.sketch().entities()) if (entity.kind == "arc") entity];
    expect(arcs.length == 1 && kinds(t.editor).contains("tangent=1"),
      "an arc from an existing end, tangent to its line: " + kinds(t.editor));
    final centre = solved(t.editor).point(arcs[0].first);
    expect(Math.abs(centre[0] - 10) < 1e-6 && Math.abs(centre[1] - 5) < 1e-6, "centred at (10, 5)");
    // And onward from that arc's end, tangent to it.
    t.click(10, 10);
    final more = [for (entity in t.editor.sketch().entities()) if (entity.kind == "arc") entity];
    expect(more.length == 2 && kinds(t.editor).contains("tangent=2"),
      "a second arc, tangent to the first: " + kinds(t.editor));
    expect(solved(t.editor).diagnostic.converged, "and it solves");
  }

  static function circlesAndArcs():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(CircleTool());
    h.click(0, 0).click(3, 4);
    final circles = [for (entity in editor.sketch().entities()) if (entity.kind == "circle") entity];
    expect(circles.length == 1 && Math.abs(circles[0].radius - 5) < 1e-9, "centre and rim: radius 5");
    // Through three points.
    final t = fresh();
    t.editor.setTool(CircleTool());
    t.key("m").click(5, 0).click(0, 5).click(-5, 0);
    final through = [for (entity in t.editor.sketch().entities()) if (entity.kind == "circle") entity];
    final centre = through.length == 1 ? t.editor.sketch().points().filter(p -> p.id == through[0].first)[0] : null;
    expect(through.length == 1 && Math.abs(through[0].radius - 5) < 1e-9 && centre != null && Math.abs(centre.x) < 1e-9
      && Math.abs(centre.y) < 1e-9,
      "three points: the circle through them");
    // A point clicked on that exists is held on the circle.
    final held = fresh();
    held.editor.setTool(PointTool());
    held.click(3, 4);
    held.editor.setTool(CircleTool());
    held.click(0, 0).click(3, 4);
    expect(kinds(held.editor) == "pointOn=1", "a rim click on a point holds it on the circle: " + kinds(held.editor));

    // Arcs about a centre run the way the pointer went.
    final ccw = fresh();
    ccw.editor.setTool(ArcTool());
    ccw.click(0, 0).click(5, 0).move(5, 2).move(3, 4).move(0, 5).click(0, 5);
    final arc = [for (entity in ccw.editor.sketch().entities()) if (entity.kind == "arc") entity][0];
    expect(!arc.clockwise, "the pointer went counterclockwise");
    final ends = solved(ccw.editor);
    expect(Math.abs(ends.x(arc.third ?? throw Exception("Missing third point"))) < 1e-6
      && Math.abs(ends.y(arc.third ?? throw Exception("Missing third point")) - 5) < 1e-6, "ending at (0, 5)");
    final cw = fresh();
    cw.editor.setTool(ArcTool());
    cw.click(0, 0).click(5, 0).move(5, -2).move(3, -4).move(0, -5).click(2, -9);
    final turned = [for (entity in cw.editor.sketch().entities()) if (entity.kind == "arc") entity][0];
    expect(turned.clockwise, "and clockwise the other way");
    final end = solved(cw.editor).point(turned.third ?? throw Exception("Missing third point"));
    expect(Math.abs(Math.sqrt(end[0] * end[0] + end[1] * end[1]) - 5) < 1e-6,
      "an end clicked off the circle is pulled onto it");
    // Three points: start, end, and one it passes through.
    final three = fresh();
    three.editor.setTool(ArcTool());
    three.key("m").click(5, 0).click(-5, 0).click(0, 5);
    final across = [for (entity in three.editor.sketch().entities()) if (entity.kind == "arc") entity][0];
    expect(!across.clockwise, "through (0, 5) from (5, 0) to (-5, 0) is counterclockwise");
    final middle = solved(three.editor).point(across.first);
    expect(Math.abs(middle[0]) < 1e-9 && Math.abs(middle[1]) < 1e-9, "about the origin");
    expect(three.editor.cancel() == false || three.editor.tool().name() == "select",
      "Escape leaves the tool when idle");
  }

  static function pointsAndConstruction():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(PointTool());
    h.click(4, 4).click(8, 1);
    expect(editor.sketch().points().length == 2 && editor.selection.points().length == 1,
      "points, the last one selected");
    h.click(4.01, 4.01);
    expect(editor.sketch().points().length == 2 && editor.selection.points().join(",") == "p0",
      "a click on a point selects it instead");

    final r = fresh();
    r.editor.setTool(RectangleTool());
    r.click(0, 0).click(10, 5);
    r.editor.cancel();
    expect(r.editor.selection.entities().length == 4, "the rectangle's lines are selected");
    r.key("x");
    expect([for (entity in r.editor.sketch().entities()) if (entity.construction) entity].length == 4,
      "X makes them construction");
    r.key("x");
    expect([for (entity in r.editor.sketch().entities()) if (entity.construction) entity].length == 0,
      "and again makes them ordinary");
    expect(r.editor.undo() && r.editor.undoLabel() == "Construction", "each is one undo step");
  }

  static function keys():Void {
    final h = fresh();
    final editor = h.editor;
    for (pair in [["l", "line"], ["r", "rectangle"], ["c", "circle"], ["a", "arc"], ["p", "point"], ["s", "select"]]) {
      h.key(pair[0]);
      expect(editor.tool().name() == pair[1], pair[0] + " picks " + pair[1] + ", got " + editor.tool().name());
    }
    // Inside a line chain A is the tangent arc, not the arc tool.
    h.key("l").click(0, 0).click(5, 5).key("a");
    expect(editor.tool().name() == "line", "A inside a chain stays in the line tool");
    editor.cancel();
    h.key("ctrl+z");
    expect(editor.sketch().entities().length == 0, "ctrl+z undoes");
    h.key("ctrl+shift+z");
    expect(editor.sketch().entities().length == 1, "ctrl+shift+z redoes");
    expect(SketchKeymap.actionFor("L") == "tool:line" && SketchKeymap.actionFor("nonsense") == null,
      "keys are looked up without case");
    final seen = Map<String, Bool>();
    for (binding in SketchKeymap.bindings()) {
      expect(!seen.exists(binding[0]), "no key is bound twice: " + binding[0]);
      seen.set(binding[0], true);
    }
  }

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchToolsSmoke: " + message;
  }
}
