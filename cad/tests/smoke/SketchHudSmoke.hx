import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.ArcTool;
import materia.cad.sketch.edit.CircleTool;
import materia.cad.sketch.edit.HudField;
import materia.cad.sketch.edit.LineTool;
import materia.cad.sketch.edit.PolygonTool;
import materia.cad.sketch.edit.RectangleTool;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchToolHarness;
import materia.cad.sketch.edit.SlotTool;

/**
  the numbers beside the cursor. Tab locks what was typed and moves on, a
  locked number holds while the cursor moves, Enter finishes the gesture with them, and each locked number becomes a
  dimension in the sketch.
 */
class SketchHudSmoke {
  public static function run():Void {
    lines();
    rectangles();
    circles();
    arcs();
    slots();
    polygons();
    counts();
    mistakes();
  }

  static function fresh():SketchToolHarness
    return SketchToolHarness(SketchEditor(ConstrainedSketch()));

  static function solved(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchHudSmoke: the draft has no solution";
    return result;
  }

  static function field(editor:SketchEditor, name:String):HudField {
    for (candidate in editor.hud.fields()) {
      if (candidate.name == name)
        return candidate;
    }
    throw "SketchHudSmoke: no field " + name + " among " + [for (f in editor.hud.fields()) f.name].join(",");
  }

  static function count(editor:SketchEditor, kind:String):Int
    return [for (constraint in editor.sketch().constraints()) if (constraint.kind == kind) constraint].length;

  static function lines():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(LineTool());
    expect(editor.hud.fields().length == 0, "no fields before a line is started");
    h.click(0, 0).move(7, 3);
    final length = field(editor, "length");
    final angle = field(editor, "angle");
    near(length.value, Math.sqrt(58), "the live length");
    near(angle.value, Math.atan2(3, 7) * 180 / Math.PI, "the live angle, in degrees");
    expect(!length.locked && !angle.locked && editor.hud.focus() == 0, "nothing locked, focus on the length");

    // Type a length and press Tab: it locks and focus moves to the angle.
    editor.hud.type("10");
    expect(editor.hud.tab().ok && editor.hud.focus() == 1, "Tab accepts and moves on");
    expect(field(editor, "length").locked, "the length is locked");
    // The cursor no longer changes it, only the direction.
    h.move(50, 0);
    near(field(editor, "length").value, 10, "a locked length holds as the cursor moves");
    near(field(editor, "angle").value, 0, "while the angle follows");
    expect(Math.abs(editor.preview().lines[2] - 10) < 1e-9, "and the preview line is 10 long");
    h.move(7, 7);
    near(field(editor, "angle").value, 45, "the angle follows the cursor");

    // Lock the angle and finish with Enter.
    editor.hud.type("30");
    expect(editor.keyDown("Enter"), "Enter finishes the line");
    final sketch = editor.sketch();
    expect(sketch.entities().length == 2 && sketch.entities().count(e -> e.construction) == 1,
      "the line and the construction horizontal it is measured from");
    expect(count(editor, "distance") == 1 && count(editor, "angle") == 1 && count(editor, "horizontal") == 1,
      "the locked numbers are dimensions");
    final s = solved(editor);
    final dx = s.x("p1") - s.x("p0");
    final dy = s.y("p1") - s.y("p0");
    near(Math.sqrt(dx * dx + dy * dy), 10, "the line is 10 long");
    near(Math.atan2(dy, dx) * 180 / Math.PI, 30, "at 30 degrees");
    expect(editor.hud.fields().length == 2 && !editor.hud.fields()[0].locked && !editor.hud.fields()[1].locked,
      "the next segment starts fresh");
    editor.cancel();

    // Only a length typed: no construction line.
    final only = fresh();
    only.editor.setTool(LineTool());
    only.click(0, 0).move(4, 4);
    only.editor.hud.type("6.5");
    only.editor.keyDown("Enter");
    expect(only.editor.sketch().entities().length == 1 && count(only.editor, "distance") == 1
      && count(only.editor, "angle") == 0, "a length alone: one dimension");
    final t = solved(only.editor);
    near(Math.sqrt((t.x("p1") - t.x("p0")) * (t.x("p1") - t.x("p0")) + (t.y("p1") - t.y("p0"))
      * (t.y("p1") - t.y("p0"))), 6.5, "6.5 long");
    // Typed in other units, by name of unit.
    final inches = fresh();
    inches.editor.setTool(LineTool());
    inches.click(0, 0).move(5, 0);
    inches.editor.hud.type("1 in");
    inches.editor.keyDown("Enter");
    final u = solved(inches.editor);
    near(u.x("p1") - u.x("p0"), 25.4, "1 in is 25.4 mm");

    // Without anything typed Enter still ends a chain, as before.
    final chain = fresh();
    chain.editor.setTool(LineTool());
    chain.click(0, 0).click(8, 3);
    expect(chain.editor.keyDown("Enter") && chain.editor.hud.fields().length == 0,
      "Enter with nothing typed ends the chain");
  }

  static function rectangles():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(RectangleTool());
    h.click(0, 0).move(12, 7);
    near(field(editor, "width").value, 12, "live width");
    near(field(editor, "height").value, 7, "live height");
    editor.hud.type("20");
    expect(editor.hud.tab().ok, "lock the width");
    h.move(5, -4);
    near(field(editor, "width").value, 20, "the width holds");
    near(field(editor, "height").value, 4, "the height follows");
    editor.hud.type("10");
    expect(editor.keyDown("Enter"), "Enter draws it");
    expect(count(editor, "distance") == 2, "two dimensions: " + count(editor, "distance"));
    final s = solved(editor);
    near(Math.abs(s.x("p1") - s.x("p0")), 20, "20 wide");
    near(Math.abs(s.y("p2") - s.y("p1")), 10, "10 tall");
    expect(s.x("p1") > s.x("p0") && s.y("p2") < s.y("p1"), "drawn to the right and downwards, where the cursor went");
    // Unlocking gives the cursor back.
    final u = fresh();
    u.editor.setTool(RectangleTool());
    u.click(0, 0).move(3, 3);
    u.editor.hud.type("9");
    u.editor.hud.tab();
    u.editor.hud.unlock(0);
    u.move(6, 3);
    near(field(u.editor, "width").value, 6, "an unlocked field follows the cursor again");
  }

  static function circles():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(CircleTool());
    h.click(2, 2).move(5, 2);
    near(field(editor, "radius").value, 3, "live radius");
    editor.hud.type("4.5");
    expect(editor.keyDown("Enter"), "Enter draws the circle");
    expect(count(editor, "radius") == 1, "and its radius is a dimension");
    near(solved(editor).radius("circle0"), 4.5, "radius 4.5");
    final through = fresh();
    through.editor.setTool(CircleTool("threePoint"));
    through.click(0, 0);
    expect(through.editor.hud.fields().length == 0, "three-point circles have no radius field");
  }

  static function arcs():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(ArcTool());
    h.click(0, 0).move(3, 4);
    near(field(editor, "radius").value, 5, "the radius, once the centre is down");
    editor.hud.type("6");
    expect(editor.hud.enter().ok, "Enter takes it as the start point");
    near(field(editor, "sweep").value, 0, "then the sweep is asked for", 360);
    // The pointer goes round counterclockwise, then the sweep is typed.
    h.move(2, 6).move(-3, 5).move(-6, 1);
    editor.hud.type("90");
    expect(editor.hud.enter().ok, "Enter draws the arc");
    final arc = [for (entity in editor.sketch().entities()) if (entity.kind == "arc") entity][0];
    expect(!arc.clockwise, "counterclockwise, as the pointer went");
    final s = solved(editor);
    near(s.radius(arc.id), 6, "radius 6");
    final from = Math.atan2(s.y(arc.second ?? throw Exception("Missing second point")) - s.y(arc.first),
      s.x(arc.second ?? throw Exception("Missing second point")) - s.x(arc.first));
    final to = Math.atan2(s.y(arc.third ?? throw Exception("Missing third point")) - s.y(arc.first),
      s.x(arc.third ?? throw Exception("Missing third point")) - s.x(arc.first));
    var sweep = to - from;
    while (sweep < 0) sweep += 2 * Math.PI;
    near(sweep, Math.PI / 2, "a quarter turn");
    expect(count(editor, "radius") == 1 && count(editor, "angle") == 1, "both numbers are dimensions");
    // Three-point arcs have no fields.
    final three = fresh();
    three.editor.setTool(ArcTool("threePoint"));
    three.click(5, 0);
    expect(three.editor.hud.fields().length == 0, "three-point arcs have no fields");
  }

  static function slots():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(SlotTool());
    h.click(0, 0).move(8, 0);
    near(field(editor, "length").value, 8, "the distance between the centres");
    editor.hud.type("10");
    expect(editor.hud.enter().ok, "Enter takes the second centre");
    h.move(5, 3);
    near(field(editor, "width").value, 6, "then the width");
    editor.hud.type("4");
    expect(editor.hud.enter().ok, "Enter draws the slot");
    expect(count(editor, "distance") == 1 && count(editor, "diameter") == 1, "length and width are dimensions");
    final face = SketchProfile.build(editor.sketch(), solved(editor));
    near(face.shape.area(), 10 * 4 + Math.PI * 4, "a 10-long, 4-wide slot", 1e-3);
    face.close();
  }

  static function polygons():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(PolygonTool());
    h.click(0, 0).move(5, 0);
    final fields = editor.hud.fields();
    expect(fields.length == 2 && fields[0].name == "radius" && fields[1].name == "sides" && fields[1].value == 6,
      "radius and sides");
    editor.hud.type("7");
    expect(editor.hud.tab().ok && editor.hud.focus() == 1, "the radius locks");
    editor.hud.type("5");
    expect(editor.keyDown("Enter"), "Enter draws it");
    final sketch = editor.sketch();
    expect([for (e in sketch.entities()) if (e.kind == "line") e].length == 5, "five sides");
    expect(count(editor, "radius") == 1, "the radius is a dimension");
    final face = SketchProfile.build(sketch, solved(editor));
    near(face.shape.area(), 2.5 * 49 * Math.sin(2 * Math.PI / 5), "a pentagon of circumradius 7", 1e-3);
    face.close();
    // Circumscribed: the number is the distance to a side.
    final outer = fresh();
    outer.editor.setTool(PolygonTool(6, "circumscribed"));
    outer.click(0, 0).move(0, 4);
    expect(field(outer.editor, "radius").label == "Apothem", "the field says apothem");
    outer.editor.hud.type("5");
    expect(outer.editor.hud.enter().ok, "drawn");
    expect(count(outer.editor, "lineDistance") == 1, "the distance to a side is a dimension");
    final big = SketchProfile.build(outer.editor.sketch(), solved(outer.editor));
    near(big.shape.area(), 2 * Math.sqrt(3) * 25, "a hexagon with sides 5 from the centre", 1e-3);
    big.close();
  }

  static function counts():Void {
    final kind = materia.cad.parametric.ParameterKind.Count;
    near(materia.cad.sketch.edit.DimensionInput.parse("6", kind, "mm").canonical, 6, "a whole number");
    near(materia.cad.sketch.edit.DimensionInput.parse("2 * 3", kind, "mm").canonical, 6, "an expression");
    for (bad in ["6.5", "0", "-3", "2 mm", "abc"])
      expect(!materia.cad.sketch.edit.DimensionInput.parse(bad, kind, "mm").ok, "not a count: " + bad);
  }

  static function mistakes():Void {
    final h = fresh();
    final editor = h.editor;
    editor.setTool(LineTool());
    h.click(0, 0).move(5, 5);
    editor.hud.type("abc");
    final result = editor.hud.tab();
    expect(!result.ok && result.message.contains("unknown parameter abc"), "an unknown name: " + result.message);
    expect(editor.hud.focus() == 0 && field(editor, "length").error != "" && !field(editor, "length").locked,
      "focus stays, the error is shown, nothing locked");
    editor.hud.type("-4");
    expect(editor.hud.tab().ok && !field(editor, "length").locked,
      "a negative length is accepted as text but not locked");
    editor.hud.focusField(0);
    editor.hud.type("5 deg");
    final wrongKind = editor.hud.tab();
    expect(!wrongKind.ok && wrongKind.message.contains("expected a length"),
      "an angle typed into a length: " + wrongKind.message);
    // A named parameter, when the editor knows one.
    editor.hud.resolve = (name:String) -> name == "reach" ? materia.cad.parametric.ExpressionValue(30,
      materia.cad.parametric.ParameterKind.Length) : null;
    editor.hud.type("reach / 3");
    expect(editor.hud.tab().ok && field(editor, "length").locked, "a named parameter");
    near(field(editor, "length").value, 10, "reach / 3 is 10");
    // Escape drops the line and everything typed.
    expect(editor.cancel() && editor.hud.fields().length == 0, "Escape drops the line and its numbers");
    expect(!editor.hud.enter().ok, "Enter with nothing being drawn is refused");
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchHudSmoke: " + message;
  }
}
