import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.ExpressionValue;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.sketch.edit.RectangleTool;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.sketch.edit.SketchToolHarness;
import std.collections.ReadonlyArray;

/**
  the parts that need no window: what a dimension field accepts, where a sketch is in the scene, and the editor's tools, selection, picking and undo
  () driven by scripted pointer input.
 */
class SketchEditorSmoke {
  public static function run():Void {
    dimensionInput();
    sketchSpace();
    rectangleAndUndo();
    selecting();
    dragging();
    deleting();
    escape();
    ids();
  }

  /** Ids stay unique across add, copy and remove (they are tracked, not rescanned), and a removed id can be used again. */
  static function ids():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 1, 0)).addEntity(SketchEntity.line("ab",
      "a", "b"));
    var failed = false;
    try sketch.addPoint(SketchPoint("ab", 2, 2)) catch (_:Exception) failed = true;
    expect(failed, "an entity's id cannot be used for a point");
    final copy = sketch.copy();
    failed = false;
    try copy.addEntity(SketchEntity.line("a", "a", "b")) catch (_:Exception) failed = true;
    expect(failed, "a copy knows its ids too");
    copy.addPoint(SketchPoint("c", 5, 5));
    failed = false;
    try sketch.addPoint(SketchPoint("c", 5, 5)) catch (_:Exception) failed = true;
    expect(!failed, "and the original does not know the copy's new ones");
    copy.removeEntity("ab");
    copy.addPoint(SketchPoint("ab", 3, 3));
    expect(copy.points().length == 4, "a removed id can be used again");
    expect(sketch.entities().length == 1 && sketch.viewEntities().length == 1 && sketch.viewPoints().length == 3,
      "the original is untouched");
  }

  // ---- Dimension input ------------------------------------------------------------------------------------

  static function dimensionInput():Void {
    final named = function(name:String):Null<ExpressionValue> return switch name {
      case "width": ExpressionValue(40, ParameterKind.Length);
      case "count": ExpressionValue(3, ParameterKind.Scalar);
      case "turn": ExpressionValue(Math.PI / 2, ParameterKind.Angle);
      default: null;
    };
    final length = (text:String, units:String) -> DimensionInput.parse(text, ParameterKind.Length, units, named);
    final angle = (text:String) -> DimensionInput.parse(text, ParameterKind.Angle, "mm", named);

    near(length("42", "mm").canonical, 42, "a bare number is in the sketch's unit");
    near(length("42", "in").canonical, 42 * 25.4, "a bare number in inches");
    near(length("42 mm", "in").canonical, 42, "a unit overrides the sketch's");
    near(length("1.5in + 2", "mm").error == null ? 0 : 1, 1, "inches plus a bare number do not add (type mismatch)");
    near(length("1.5in + 2 mm", "mm").canonical, 40.1, "inches plus millimetres");
    near(length("2 * 10 mm", "mm").canonical, 20, "scalar times length");
    near(length("width / 2", "mm").canonical, 20, "a named length");
    expect(length("width / 2", "mm").expression == "width / 2"
      && length("width / 2", "mm").dependencies.join(",") == "width", "an expression keeps its text and names");
    expect(length("42 mm", "mm").expression == null, "a plain value is not an expression");
    near(length("width * count", "mm").canonical, 120, "length times a scalar parameter");
    near(length("(1 + 2) * 3", "cm").canonical, 90, "arithmetic in centimetres");
    near(length("-5", "mm").canonical, -5, "signed distances can be negative");
    near(angle("45").canonical, Math.PI / 4, "a bare angle is degrees");
    near(angle("45 deg").canonical, Math.PI / 4, "degrees");
    near(angle("1 rad").canonical, 1, "radians");
    near(angle("turn").canonical, Math.PI / 2, "a named angle");
    near(angle("90").shown, 90, "shown back in degrees");
    near(length("25.4 mm", "in").shown, 1, "shown back in the sketch's unit");

    final assignment = length("x = 42 mm", "mm");
    expect(assignment.ok && assignment.name == "x" && assignment.canonical == 42, "x = 42 mm names a parameter");
    final derived = length("half = width / 2", "mm");
    expect(derived.name == "half" && derived.expression == "width / 2", "a derived parameter keeps its expression");
    expectError(length("", "mm"), "type a value");
    expectError(length("wide", "mm"), "unknown parameter wide");
    expectError(length("x = x + 1 mm", "mm"), "cannot depend on itself");
    expectError(length("45 deg", "mm"), "expected a length, got an angle");
    expectError(angle("10 mm"), "expected an angle, got a length");
    expectError(length("width * width", "mm"), "expected a length, got an area");
    expectError(length("3 +", "mm"), "");
    expectError(DimensionInput.parse("1", ParameterKind.Area, "mm"), "a dimension is a length or an angle");
    near(length("3 meters", "mm").error == null ? 0 : 1, 1, "an unknown unit is an error");
  }

  // ---- Where a sketch is ----------------------------------------------------------------------------------

  static function sketchSpace():Void {
    // A millimetre sketch on the XY plane of a part placed at (1, 2, 3): 10 mm is 10 mm in the scene, not 10 m.
    final placed = SketchSpace(Plane.XY(), "mm", Vector(1, 2, 3));
    final world = placed.toWorld(10, 20);
    near(world.x, 1.01, "x in metres at the part's place");
    near(world.y, 2.02, "y in metres at the part's place");
    near(world.z, 3, "z on the sketch plane");
    near(SketchSpace(Plane.XY(), "in").toWorld(1, 0).x, 0.0254, "an inch is 25.4 mm is 0.0254 m");
    near(SketchSpace(Plane.XY(), "mm").unitsPerMetre(), 1000, "1000 mm per metre");

    // Round trips on a tilted plane, a placed and rotated part, and an offset: every point comes back.
    final turn = Math.sin(0.4);
    final turnW = Math.cos(0.4);
    final axis = Vector(1, 2, 3).normalized();
    final rotation = [axis.x * turn, axis.y * turn, axis.z * turn, turnW];
    for (units in ["mm", "cm", "in"]) {
      final space = SketchSpace(Plane.XZ().offset(7), units, Vector(-2, 0.5, 4), rotation);
      for (point in [[0.0, 0.0], [3.5, -2.0], [-120.0, 40.0]]) {
        final back = space.toLocal(space.toWorld(point[0], point[1]));
        near(back.x, point[0], "round trip x in " + units, 1e-9);
        near(back.y, point[1], "round trip y in " + units, 1e-9);
        near(back.offset, 0, "on the sketch plane in " + units, 1e-9);
      }
    }

    // A ray through a world point of the plane lands on that sketch point, from any side; one parallel or pointing away misses.
    final space = SketchSpace(Plane.XZ().offset(7), "mm", Vector(-2, 0.5, 4), rotation);
    final target = space.toWorld(12, -5);
    final eye = target.add(Vector(0.3, -0.8, 0.5));
    final hit = space.rayToLocal(eye, target.subtract(eye));
    expect(hit != null, "the ray meets the plane");
    final spot:{x:Float, y:Float} = hit ?? throw Exception("Missing spot");
    near(spot.x, 12, "ray x", 1e-7);
    near(spot.y, -5, "ray y", 1e-7);
    expect(space.rayToLocal(eye, eye.subtract(target)) == null, "a ray pointing away misses");
    final inPlane = space.toWorld(1, 0).subtract(space.toWorld(0, 0));
    expect(space.rayToLocal(eye, inPlane) == null, "a ray parallel to the plane misses");
  }

  // ---- The editor -----------------------------------------------------------------------------------------

  static function newEditor():SketchToolHarness {
    final editor = SketchEditor(ConstrainedSketch());
    return SketchToolHarness(editor);
  }

  /** Draws a 10 x 5 rectangle by dragging, with the rectangle tool. */
  static function rectangle(harness:SketchToolHarness):Void {
    harness.editor.setTool(RectangleTool());
    harness.drag(0, 0, 10, 5);
    harness.editor.cancel(); // back to select
  }

  static function rectangleAndUndo():Void {
    final harness = newEditor();
    final editor = harness.editor;
    editor.setTool(RectangleTool());
    // Two clicks and a drag both draw one; a degenerate one draws nothing.
    harness.click(0, 0).click(10, 5);
    final sketch = editor.sketch();
    expect(sketch.points().length == 4 && sketch.entities().length == 4 && sketch.constraints().length == 4,
      "a rectangle is 4 points, 4 lines, 4 constraints");
    expect(editor.selection.entities().length == 4, "the new lines are selected");
    expect(solved(editor).diagnostic.status == "under-constrained", "and it solves");
    harness.drag(20, 0, 20, 5);
    expect(editor.sketch().entities().length == 4, "a zero-width rectangle is not drawn");
    harness.drag(20, 0, 25, 5);
    expect(editor.sketch().entities().length == 8, "a drag draws a second rectangle");
    expect(editor.sketch().points().length == 8 && editor.freshIds("p", 1)[0] == "p8", "ids do not collide");

    expect(editor.undoLabel() == "Rectangle" && editor.undo(), "undo takes back the second rectangle");
    expect(editor.sketch().entities().length == 4 && editor.selection.entities().length == 0,
      "one rectangle left, and the selection (which was the other one) is pruned");
    expect(editor.undo() && editor.sketch().entities().length == 0 && !editor.canUndo(), "undo takes back the first");
    expect(editor.redo() && editor.redo() && editor.sketch().entities().length == 8 && !editor.canRedo(),
      "redo brings both back");
    editor.undo();
    harness.click(30, 0).click(35, 5);
    expect(!editor.canRedo(), "a new edit drops what could be redone");

    // Repeated edits with one key are one undo step.
    final merged = newEditor().editor;
    for (step in 0...3) {
      merged.edit("Nudge", function(draft:ConstrainedSketch):Void draft.addPoint(SketchPoint("n" + step, step, 0)),
        "nudge");
    }
    expect(merged.sketch().points().length == 3 && merged.undo() && merged.sketch().points().length == 0,
      "edits with one key undo together");
  }

  static function selecting():Void {
    final harness = newEditor();
    final editor = harness.editor;
    final selection = editor.selection;
    rectangle(harness);
    selection.clear();
    final circle = editor.edit("Circle", function(draft:ConstrainedSketch):Void {
      draft.addPoint(SketchPoint("hub", 20, 2)).addEntity(SketchEntity.circle("ring", "hub", 3));
    });
    expect(circle, "a circle is added");

    // A click on a corner picks the point (not the lines meeting there); on a line, the line; on nothing, nothing.
    harness.click(10.02, 0.01);
    expect(selection.points().join(",") == "p1" && selection.entities().length == 0,
      "a corner click picks the point: " + selection.describe());
    harness.click(5, 0.02);
    expect(selection.entities().join(",") == "line0" && selection.points().length == 0,
      "a click on a side picks the line: " + selection.describe());
    harness.click(10, 2.5, true);
    expect(selection.entities().join(",") == "line0,line1", "shift adds: " + selection.describe());
    harness.click(10, 2.5, true);
    expect(selection.entities().join(",") == "line0", "shift again removes: " + selection.describe());
    harness.click(50, 50);
    expect(selection.isEmpty(), "a click on nothing clears");
    harness.click(17.05, 2);
    expect(selection.entities().join(",") == "ring", "the circle is picked on its rim");

    // Boxes: left to right takes what is inside, right to left everything it touches.
    harness.drag(-1, -1, 12, 6);
    expect(selection.points().length == 4 && selection.entities().length == 4,
      "a box that encloses the rectangle takes its points and lines: " + selection.describe());
    harness.drag(19, 1, 21, 3);
    expect(selection.points().join(",") == "hub" && selection.entities().length == 0,
      "enclosing only the centre takes only the point: " + selection.describe());
    harness.drag(21, 3, 17, -1);
    expect(selection.points().join(",") == "hub" && selection.entities().join(",") == "ring",
      "the same box drawn backwards also takes the circle it touches: " + selection.describe());
    harness.drag(6, 1, 4, -1, 5, true);
    expect(selection.entities().contains("line0") && selection.entities().contains("ring")
      && selection.points().join(",") == "hub",
      "shift keeps the selection and adds to it: " + selection.describe());

    // A double click takes the chain; a line that touches nothing is not part of it.
    editor.edit("Loose line", function(draft:ConstrainedSketch):Void {
      draft.addPoint(SketchPoint("l0", 30, 0)).addPoint(SketchPoint("l1", 34,
        3)).addEntity(SketchEntity.line("loose", "l0", "l1"));
    });
    harness.doubleClick(5, 0.01);
    expect(sorted(selection.entities()) == "line0,line1,line2,line3",
      "a double click selects the connected lines: " + selection.describe());
    harness.doubleClick(32, 1.5);
    expect(selection.entities().join(",") == "loose", "a lone line is its own chain: " + selection.describe());

    // Joining two lines with a coincident constraint joins their chain.
    editor.edit("Join", function(draft:ConstrainedSketch):Void {
      draft.addPoint(SketchPoint("l2", 34.1, 3.1)).addPoint(SketchPoint("l3", 40,
        3)).addEntity(SketchEntity.line("tail", "l2", "l3"));
      draft.addConstraint(materia.cad.sketch.SketchConstraint.coincident("join", "l1", "l2"));
    });
    harness.doubleClick(32, 1.5);
    expect(sorted(selection.entities()) == "loose,tail",
      "a coincident constraint makes one chain: " + selection.describe());
  }

  static function dragging():Void {
    final harness = newEditor();
    final editor = harness.editor;
    rectangle(harness);
    // Pulling the free corner (10, 5) to (12, 7) carries its neighbours along the horizontal and vertical sides.
    harness.drag(10, 5, 12, 7, 10);
    final after = solved(editor);
    expect(after.x("p2") > 11.5 && after.y("p2") > 6.5,
      "the corner follows the pointer: " + after.point("p2").join(","));
    near(after.x("p1"), after.x("p2"), "the vertical side stays vertical", 1e-6);
    near(after.y("p3"), after.y("p2"), "the horizontal side stays horizontal", 1e-6);
    expect(editor.undoLabel() == "Move", "the drag is one undo step");
    expect(editor.sketch().points().filter(p -> p.id == "p2")[0].x > 11.5, "and the move is kept in the draft");
    editor.undo();
    near(solved(editor).x("p2"), 10, "undo puts the corner back", 1e-6);
    expect(editor.undoLabel() == "Rectangle", "after the move comes the rectangle");

    // Escape in the middle of a drag puts everything back and does not leave a step behind.
    final second = newEditor();
    final other = second.editor;
    rectangle(second);
    other.pointerDown(materia.cad.sketch.edit.SketchPointerEvent(10, 5, 0.05));
    other.pointerMove(materia.cad.sketch.edit.SketchPointerEvent(14, 9, 0.05));
    expect(other.isDragging(), "the drag is under way");
    expect(other.keyDown("Escape") && !other.isDragging(), "Escape abandons it");
    near(solved(other).x("p2"), 10, "the corner is where it was", 1e-6);
    expect(other.undoLabel() == "Rectangle", "no step was recorded");
  }

  static function deleting():Void {
    final harness = newEditor();
    final editor = harness.editor;
    rectangle(harness);
    harness.click(5, 0.01); // the bottom line
    harness.key("Delete");
    var sketch = editor.sketch();
    expect(sketch.entities().length == 3, "the line is gone");
    expect(sketch.constraints().length == 3,
      "so is the constraint that named it: " + [for (c in sketch.constraints()) c.id].join(","));
    expect(sketch.points().length == 4, "its corners still serve the other lines");
    expect(editor.undo() && editor.sketch().entities().length == 4 && editor.sketch().constraints().length == 4,
      "undo brings it all back");

    // Deleting a point takes the lines that end there and the points only they used.
    harness.click(0.01, 0.01);
    harness.key("Delete");
    sketch = editor.sketch();
    expect(!sketch.points().any(p -> p.id == "p0"), "the point is gone");
    expect(sketch.entities().length == 2,
      "with the two lines that ended at it: " + [for (e in sketch.entities()) e.id].join(","));
    expect(!editor.keyDown("Delete"), "with nothing selected, Delete is not used");
  }

  static function escape():Void {
    final harness = newEditor();
    final editor = harness.editor;
    editor.setTool(RectangleTool());
    harness.click(0, 0);
    expect(editor.preview().lines.length == 16, "the half-drawn rectangle is previewed");
    expect(editor.cancel(), "the first Escape drops the rectangle in progress");
    expect(editor.preview().lines.length == 0 && editor.tool().name() == "rectangle", "and stays in the tool");
    expect(editor.cancel() && editor.tool().name() == "select", "the second leaves the tool");
    harness.click(0, 0).click(10, 5);
    expect(editor.sketch().entities().length == 0, "now in select, clicks draw nothing");
    editor.setTool(RectangleTool());
    harness.click(0, 0).click(10, 5);
    editor.cancel();
    expect(!editor.selection.isEmpty() && editor.cancel() && editor.selection.isEmpty(), "then the selection goes");
    expect(!editor.cancel(), "with nothing left, Escape is not used (it never leaves the sketch)");
  }

  static function sorted(ids:ReadonlyArray<String>):String {
    final copy = ids.copy();
    std.Comparison.sort(copy);
    return copy.join(",");
  }

  static function solved(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchEditorSmoke: the draft has no solution";
    return result;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expectError(result:DimensionInput, contains:String):Void {
    final error = result.error;
    expect(!result.ok && (contains == "" || (error != null && error.contains(contains))),
      "expected an error containing \"" + contains + "\", got "
      + (result.ok ? "a value " + result.canonical : error));
  }

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchEditorSmoke: " + message;
  }
}
