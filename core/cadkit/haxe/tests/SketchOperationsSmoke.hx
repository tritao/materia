import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;
import cadkit.sketch.edit.SketchArrays;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchKeymap;
import cadkit.sketch.edit.SketchOperations;
import cadkit.sketch.edit.SketchPatternActions;
import cadkit.sketch.edit.SketchTransforms;

/** trim, extend and split on solved geometry, each one undoable edit. */
class SketchOperationsSmoke {
  public static function run():Void {
    trims();
    splits();
    extensions();
    corners();
    transforms();
    arrays();
    offsets();
    keys();
  }

  /** A horizontal line 0..10 crossed by verticals at x = 3 and x = 7. */
  static function crossed():SketchEditor {
    final sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 10, 0));
    sketch.addPoint(new SketchPoint("c", 3, -5)).addPoint(new SketchPoint("d", 3, 5));
    sketch.addPoint(new SketchPoint("e", 7, -5)).addPoint(new SketchPoint("f", 7, 5));
    sketch.addEntity(SketchEntity.line("h", "a", "b")).addEntity(SketchEntity.line("v1", "c",
      "d")).addEntity(SketchEntity.line("v2", "e", "f"));
    return new SketchEditor(sketch);
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchOperationsSmoke: " + message;
  }

  static function near(a:Float, b:Float, tolerance:Float = 1e-5):Bool return Math.abs(a - b) < tolerance;

  static function solvedOf(editor:SketchEditor):SolvedSketch {
    final result = editor.solution();
    if (result == null)
      throw "SketchOperationsSmoke: expected solution";
    return result;
  }

  /** x extents of the horizontal entities, sorted, as "lo-hi" pairs. */
  static function spans(editor:SketchEditor):String {
    final solved = solvedOf(editor);
    final result:Array<String> = [];
    for (entity in editor.sketch().entities()) {
      if (entity.kind != "line")
        continue;
      final a = solved.viewPoint(entity.first),
        b = solved.viewPoint(entity.second ?? throw new Exception("Missing second point"));
      if (Math.abs(a[1] - b[1]) > 1e-6)
        continue;
      result.push(Math.min(a[0], b[0]).roundTo(2) + "-" + Math.max(a[0], b[0]).roundTo(2));
    }
    std.Comparison.sort(result);
    return result.join(",");
  }

  static function trims():Void {
    final editor = crossed();
    check(SketchOperations.trim(editor, 5, 0, 0.05).ok, "trim between two cuts");
    check(spans(editor) == "0-3,7-10", "middle removed, got " + spans(editor));
    check(editor.undo() && spans(editor) == "0-10", "trim undoes in one step");

    check(SketchOperations.trim(editor, 1, 0, 0.05).ok, "trim the end piece");
    check(spans(editor) == "3-10", "start removed, got " + spans(editor));
    final solved = editor.solution();
    // The new end is held on the cutting line.
    var held = false;
    for (constraint in editor.sketch().constraints())
      held = held || (constraint.kind == "pointOn" && constraint.second == "v1");
    check(held, "the new end is on the cutter");
    check(solved != null, "still solves");

    check(SketchOperations.trim(editor, 3, 3, 0.05).ok, "trim a vertical past its only crossing");
    check(!SketchOperations.trim(editor, 50, 50, 0.05).ok, "nothing to trim away from curves");

    // An uncrossed curve is deleted with its end points.
    final lone = new ConstrainedSketch();
    lone.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 4, 0)).addEntity(SketchEntity.line("l", "a",
      "b"));
    final alone = new SketchEditor(lone);
    check(SketchOperations.trim(alone, 2, 0, 0.05).ok, "trim a lone line");
    check(alone.sketch().entities().length == 0 && alone.sketch().points().length == 0,
      "lone line and its points are gone");

    // A circle crossed twice becomes the arc that is left.
    final disc = new ConstrainedSketch();
    disc.addPoint(new SketchPoint("o", 0, 0)).addEntity(SketchEntity.circle("c", "o", 5));
    disc.addPoint(new SketchPoint("p", -10, 0)).addPoint(new SketchPoint("q", 10, 0)).addEntity(SketchEntity.line("x",
      "p", "q"));
    final round = new SketchEditor(disc);
    check(SketchOperations.trim(round, 0, 5, 0.05).ok, "trim the top half of a circle");
    var arc:Null<SketchEntity> = null;
    for (entity in round.sketch().entities()) {
      if (entity.id == "c")
        arc = entity;
    }
    check(arc != null, "the circle remains");
    final found:SketchEntity = arc ?? throw new Exception("Missing arc");
    check(found.kind == "arc", "the circle became an arc");
    final s = solvedOf(round);
    check(s.viewPoint(found.second ?? throw new Exception("Missing second point"))[1] < 1e-6
      && s.viewPoint(found.third ?? throw new Exception("Missing third point"))[1] < 1e-6,
      "the arc is the lower half");
    check(near(s.radius("c"), 5), "radius kept");
  }

  static function splits():Void {
    final editor = crossed();
    check(!SketchOperations.split(editor, 0, 0, 0.05).ok, "refuse an empty half at a line endpoint");
    check(SketchOperations.split(editor, 5, 0, 0.05).ok, "split a line");
    check(spans(editor) == "0-5,5-10", "two halves, got " + spans(editor));
    var collinear = false;
    for (constraint in editor.sketch().constraints())
      collinear = collinear || constraint.kind == "collinear";
    check(collinear, "halves stay collinear");
    check(editor.undo() && spans(editor) == "0-10", "split undoes");

    final disc = new ConstrainedSketch();
    disc.addPoint(new SketchPoint("o", 0, 0)).addEntity(SketchEntity.circle("c", "o", 5));
    check(!SketchOperations.split(new SketchEditor(disc), 5, 0, 0.05).ok, "a circle cannot be split");
  }

  static function extensions():Void {
    final sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 4, 0));
    sketch.addPoint(new SketchPoint("c", 8, -5)).addPoint(new SketchPoint("d", 8, 5));
    sketch.addEntity(SketchEntity.line("h", "a", "b")).addEntity(SketchEntity.line("wall", "c", "d"));
    final editor = new SketchEditor(sketch);
    check(!SketchOperations.extend(editor, 20, 20, 0.05).ok, "no end near the click");
    check(SketchOperations.extend(editor, 4, 0.1, 0.05).ok, "extend to the wall");
    check(spans(editor) == "0-8", "reaches x = 8, got " + spans(editor));
    check(!SketchOperations.extend(editor, 8, 0, 0.05).ok, "nothing further to meet");
    check(editor.undo() && spans(editor) == "0-4", "extend undoes");

    // An arc continues round its circle.
    final curved = new ConstrainedSketch();
    curved.addPoint(new SketchPoint("o", 0, 0)).addPoint(new SketchPoint("s", 5, 0)).addPoint(new SketchPoint("e", 0,
      5));
    curved.addEntity(SketchEntity.arc("arc", "o", "s", "e"));
    curved.addPoint(new SketchPoint("p", -10, 3)).addPoint(new SketchPoint("q", 10,
      3)).addEntity(SketchEntity.line("cut", "p", "q"));
    final round = new SketchEditor(curved);
    // The arc ends at (0,5) and crosses y = 3 again on its way round at (-4,3); the nearer hit going on is that one.
    check(SketchOperations.extend(round, 0, 5, 0.05).ok, "extend an arc");
    final solved = solvedOf(round);
    var end:Array<Float> = [0.0, 0.0];
    for (entity in round.sketch().entities()) {
      if (entity.id == "arc")
        end = solved.viewPoint(entity.third ?? throw new Exception("Missing third point"));
    }
    check(near(end[0], -4) && near(end[1], 3), "arc end at (-4,3)");
  }

  /** An L: (0,0) to (10,0) and (0,0) to (0,10). */
  static function lShape():SketchEditor {
    final sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("o", 0, 0)).addPoint(new SketchPoint("a", 10, 0)).addPoint(new SketchPoint("b", 0,
      10));
    sketch.addEntity(SketchEntity.line("h", "o", "a")).addEntity(SketchEntity.line("v", "o", "b"));
    return new SketchEditor(sketch);
  }

  static function corners():Void {
    final editor = lShape();
    check(SketchOperations.fillet(editor, 0.05, 0.02, 0.05, 2).ok, "fillet a right-angle corner");
    final solved = solvedOf(editor);
    var arc:Null<SketchEntity> = null;
    for (entity in editor.sketch().entities()) {
      if (entity.kind == "arc")
        arc = entity;
    }
    check(arc != null, "an arc was made");
    final made:SketchEntity = arc ?? throw new Exception("Missing arc");
    final centre = solved.viewPoint(made.first);
    check(near(centre[0], 2) && near(centre[1], 2), "centre at (2,2): " + centre);
    check(near(solved.radius(made.id), 2), "radius 2");
    final s = solved.viewPoint(made.second ?? throw new Exception("Missing second point")),
      e = solved.viewPoint(made.third ?? throw new Exception("Missing third point"));
    check((near(s[0], 2) && near(s[1], 0) && near(e[0], 0) && near(e[1], 2))
      || (near(e[0], 2) && near(e[1], 0) && near(s[0], 0) && near(s[1], 2)), "arc joins the cuts");
    check(made.clockwise == (s[0] > e[0]), "fillet follows the short quarter arc");
    check(editor.sketch().points().length == 5, "the old corner is gone");
    final kinds = [for (constraint in editor.sketch().constraints()) constraint.kind];
    check(kinds.contains("radius") && kinds.count(k -> k == "tangent") == 2, "tangent and radius held");
    check(editor.undo() && editor.sketch().entities().length == 2, "fillet undoes");

    check(!SketchOperations.fillet(editor, 0.05, 0.02, 0.05, 11).ok, "a fillet bigger than the lines is refused");
    check(!SketchOperations.fillet(editor, 5, 5, 0.05, 2).ok, "no corner at the click");
    check(SketchOperations.fillet(editor, 0, 0, 0.05, 2, true).ok, "fillet keeping the corner");
    check(editor.sketch().points().length == 6, "the corner stays");

    final cut = lShape();
    check(SketchOperations.chamfer(cut, 0, 0, 0.05, 3).ok, "chamfer");
    final s2 = solvedOf(cut);
    var diagonal = 0;
    for (entity in cut.sketch().entities()) {
      if (entity.kind == "line" && entity.id != "h" && entity.id != "v") {
        final a = s2.viewPoint(entity.first),
          b = s2.viewPoint(entity.second ?? throw new Exception("Missing second point"));
        check(near(Math.sqrt((a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1])), 3 * Math.sqrt(2)),
          "the chamfer cuts 3 each way");
        diagonal++;
      }
    }
    check(diagonal == 1, "one chamfer line");
    check(near(s2.x("o"), 0) && near(s2.y("o"), 0), "the corner stays in place");
    check(cut.undo() && cut.sketch().entities().length == 2, "chamfer undoes");
  }

  /** A 4 x 2 rectangle at the origin made of four lines, horizontal/vertical held, with a width dimension. */
  static function rectangle():SketchEditor {
    final sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 4, 0)).addPoint(new SketchPoint("c", 4,
      2)).addPoint(new SketchPoint("d", 0, 2));
    sketch.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("cd", "c", "d")).addEntity(SketchEntity.line("da", "d", "a"));
    sketch.addConstraint(SketchConstraint.horizontal("h1", "ab")).addConstraint(SketchConstraint.vertical("v1", "bc"));
    sketch.addConstraint(SketchConstraint.horizontal("h2", "cd")).addConstraint(SketchConstraint.vertical("v2", "da"));
    sketch.addConstraint(SketchConstraint.distance("width", "a", "b", 4));
    final editor = new SketchEditor(sketch);
    for (id in ["ab", "bc", "cd", "da"])
      editor.selection.addEntity(id);
    return editor;
  }

  static function transforms():Void {
    final editor = rectangle();
    check(SketchTransforms.move(editor, 3, 5).ok, "move");
    var s = solvedOf(editor);
    check(near(s.x("a"), 3) && near(s.y("a"), 5) && near(s.x("c"), 7), "moved by (3,5)");
    check(editor.undo() && near(solvedOf(editor).x("a"), 0), "move undoes");

    check(SketchTransforms.scale(editor, 0, 0, 2).ok, "scale");
    s = solvedOf(editor);
    check(near(s.x("b"), 8) && near(s.y("c"), 4), "scaled by 2");
    var width = 0.0;
    for (constraint in editor.sketch().constraints()) {
      if (constraint.id == "width")
        width = constraint.value;
    }
    check(near(width, 8), "the width dimension scales with it: " + width);
    check(!SketchTransforms.scale(editor, 0, 0, -1).ok, "a negative scale is refused");

    // Rotating a rectangle whose sides are held horizontal and vertical is refused by those constraints.
    final held = rectangle();
    check(!SketchTransforms.rotate(held, 0, 0, 0.5).ok, "rotation conflicts with horizontal and vertical");
    // With the constraints gone it turns.
    final free = new ConstrainedSketch();
    free.addPoint(new SketchPoint("a", 1, 0)).addPoint(new SketchPoint("b", 3, 0)).addEntity(SketchEntity.line("l", "a",
      "b"));
    final turning = new SketchEditor(free);
    turning.selection.addEntity("l");
    check(SketchTransforms.rotate(turning, 0, 0, Math.PI / 2).ok, "rotate a free line");
    s = solvedOf(turning);
    check(near(s.x("a"), 0) && near(s.y("a"), 1) && near(s.y("b"), 3), "turned a quarter");

    // Mirror a free line and a circle across a vertical axis.
    final sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("o", 0, -5)).addPoint(new SketchPoint("t", 0,
      5)).addEntity(SketchEntity.line("axis", "o", "t"));
    sketch.addPoint(new SketchPoint("p", 2, 0)).addPoint(new SketchPoint("q", 4, 1)).addEntity(SketchEntity.line("l",
      "p", "q"));
    sketch.addPoint(new SketchPoint("m", 6, 2)).addEntity(SketchEntity.circle("c", "m", 1));
    final mirrored = new SketchEditor(sketch);
    mirrored.selection.addEntity("l");
    mirrored.selection.addEntity("c");
    check(SketchTransforms.mirror(mirrored, "axis").ok, "mirror");
    s = solvedOf(mirrored);
    var lines = 0, circles = 0;
    for (entity in mirrored.sketch().entities()) {
      if (entity.id == "axis" || entity.id == "l" || entity.id == "c")
        continue;
      if (entity.kind == "line") {
        lines++;
        check(near(s.x(entity.first), -2) && near(s.y(entity.first), 0)
          && near(s.x(entity.second ?? throw new Exception("Missing second point")), -4)
          && near(s.y(entity.second ?? throw new Exception("Missing second point")), 1), "the line is reflected");
      } else {
        circles++;
        check(near(s.x(entity.first), -6) && near(s.y(entity.first), 2) && near(s.radius(entity.id), 1),
          "the circle is reflected, same size");
      }
    }
    check(lines == 1 && circles == 1, "one of each");
    final symmetric =
      [for (constraint in mirrored.sketch().constraints()) if (constraint.kind == "symmetric") constraint].length;
    check(symmetric == 3, "three points held symmetric: " + symmetric);
    // Move the original: the mirror follows.
    mirrored.selection.clear();
    mirrored.selection.addEntity("l");
    final moved = SketchTransforms.move(mirrored, 0, 1);
    check(moved.ok, "moving the original: " + moved.message);
    check(near(solvedOf(mirrored).y("p"), 1), "original moved");
    check(!SketchTransforms.mirror(mirrored, "c").ok, "mirror across something that is not a line");

    // Copy and paste: new ids, constraints come along.
    final source = rectangle();
    final clip = SketchTransforms.copy(source);
    check(clip != null && clip.points.length == 4 && clip.entities.length == 4, "copied the rectangle");
    check(SketchTransforms.paste(source, clip ?? throw new Exception("Missing clip"), 10, 0).ok, "paste");
    check(source.sketch().entities().length == 8 && source.sketch().points().length == 8, "eight lines and points");
    s = solvedOf(source);
    var rightmost = 0.0;
    for (point in source.sketch().points())
      rightmost = Math.max(rightmost, s.x(point.id));
    check(near(rightmost, 14), "the copy is 10 along");
    final horizontals =
      [for (constraint in source.sketch().constraints()) if (constraint.kind == "horizontal") constraint].length;
    check(horizontals == 4, "its constraints came too: " + horizontals);
    check(source.selection.entities().length == 4 && !source.selection.entities().contains("ab"),
      "the copy is selected");
    // The keys.
    final keyed = rectangle();
    check(keyed.keyDown("ctrl+c") && keyed.keyDown("ctrl+v") && keyed.sketch().entities().length == 8,
      "ctrl+c and ctrl+v");
    check(!rectangle().keyDown("ctrl+v"), "nothing to paste");
  }

  static function arrays():Void {
    final multi = rectangle();
    check(SketchArrays.linear(multi, 8, 0, 2).ok, "repeat a closed contour");
    final pattern = multi.sketch().patterns()[0];
    check(SketchArrays.resize(multi, pattern.id, 4).ok, "append two complete contours");
    final expanded = multi.sketch().patterns()[0];
    check(expanded.members.length == 16 && expanded.links.length == 12, "one transform per shared corner");
    check(SketchArrays.resize(multi, pattern.id, 2).ok
      && multi.sketch().patterns()[0].members.join(",") == pattern.members.join(","), "preserve shared endpoints");
    multi.selection.selectEntity(pattern.members[4]);
    check(!multi.deleteSelected() && multi.sketch().patterns()[0].members.length == 8,
      "individual deletion cannot break a pattern");
    check(pattern.members.length == 8, "a refused deletion leaves an earlier snapshot whole");

    // Three copies of the rectangle's first side, 6 apart along x.
    final editor = rectangle();
    editor.selection.clear();
    editor.selection.addEntity("ab");
    final made = SketchArrays.linear(editor, 6, 1, 3);
    check(made.ok, "linear array: " + made.message);
    check(made.created == "arr0", "the array is named: " + made.created);
    final s = solvedOf(editor);
    final lines = [for (entity in editor.sketch().entities()) if (entity.kind == "line" && entity.id != "bc"
      && entity.id != "cd" && entity.id != "da" && !entity.construction) entity];
    check(lines.length == 3, "three copies of the side: " + lines.length);
    final starts = [for (entity in lines) s.x(entity.first).roundTo(3)];
    std.Comparison.sort(starts);
    check(starts.join(",") == "0,6,12", "6 apart: " + starts.join(","));
    // Changing the step (the dimensions on the step line) moves all the copies.
    final edited = editor.peek();
    var width = 0.0;
    for (constraint in edited.constraints()) {
      if (constraint.id == "arr0.dx")
        width = constraint.value;
    }
    check(width == 6, "the step is a dimension");
    check(SketchArrays.arrays(editor.sketch()).join(",") == "arr0", "the array is found again");
    check(editor.undo() && editor.sketch().entities().length == 4, "the array undoes in one step");

    // Moving the original moves the copies, because they are held to it.
    final held = rectangle();
    held.selection.clear();
    held.selection.addEntity("ab");
    check(SketchArrays.linear(held, 6, 0, 2).ok, "two copies");
    check(held.apply("Widen", function(d:ConstrainedSketch):Void {
      for (constraint in d.constraints()) {
        if (constraint.id == "width")
          d.replaceConstraint(constraint.withValue(7));
      }
    }).ok, "widen the original");
    final widened = solvedOf(held);
    var copy:Null<SketchEntity> = null;
    for (entity in held.sketch().entities()) {
      if (entity.kind == "line" && !entity.construction && (switch entity.id {
        case "ab" | "bc" | "cd" | "da": false;
        default: true;
      })) {
        copy = entity;
      }
    }
    if (copy == null)
      throw "SketchOperationsSmoke: expected copied line";
    final copySecond = copy.second;
    if (copySecond == null)
      throw "SketchOperationsSmoke: expected copied line second point";
    check(near(widened.x(copySecond) - widened.x(copy.first), 7), "the copy widens with the original");

    // A circle copies with an equal radius.
    final disc = new ConstrainedSketch();
    disc.addPoint(new SketchPoint("o", 1, 1)).addEntity(SketchEntity.circle("c", "o", 0.5));
    final round = new SketchEditor(disc);
    round.selection.addEntity("c");
    check(SketchArrays.linear(round, 2, 0, 4).ok, "four circles");
    final roundSol = solvedOf(round);
    final radii =
      [for (entity in round.sketch().entities()) if (entity.kind == "circle") roundSol.radius(entity.id)];
    check(radii.length == 4 && radii.count(r -> near(r, 0.5)) == 4, "equal radii");

    final patternId = round.sketch().patterns()[0].id;
    final last = round.sketch().patterns()[0].members[3];
    check(round.apply("Downstream dimension", d -> {
      d.addConstraint(SketchConstraint.radius("later", last, 0.5));
    }).ok, "add dependent radius");
    final before = round.undoLabel();
    check(!SketchArrays.resize(round, patternId, 3).ok && round.undoLabel() == before
      && round.sketch().patterns()[0].count == 4, "refuse to discard referenced copies");
    final blockers = SketchPatternActions.blockers(round.peek(), round.peek().patterns()[0], 3);
    check(blockers.length == 1 && blockers[0].id == "later" && blockers[0].instance == 4
      && blockers[0].target == last && blockers[0].constraint, "diagnose the exact copy and outside constraint");
    check(SketchPatternActions.blockers(round.peek(), round.peek().patterns()[0], 4).length == 0,
      "retaining a referenced copy needs no warning");
    final blocked = SketchPatternActions.deletePattern(round, patternId);
    check(!blocked.ok && blocked.message.contains("later") && round.undoLabel() == before,
      "block deletion without disturbing undo or downstream references");
    check(SketchPatternActions.dissolve(round, patternId).ok && round.peek().patterns().length == 0
      && round.peek().entities().length == 4 && round.peek().constraints().length == 1
      && round.peek().constraints()[0].id == "later", "dissolve retains outside constraints");
    check(round.undo() && round.peek().patterns().length == 1, "restore linked copies");
    check(round.undo() && SketchArrays.resize(round, patternId, 2).ok, "shrink after removing dependency");
    check(SketchArrays.resize(round, patternId, 5).ok, "regrow copies");
    check(round.sketch().patterns()[0].members.length == 5, "all members recorded");

    check(SketchPatternActions.deletePattern(round, patternId).ok && round.peek().entities().length == 1
      && round.peek().points().length == 1 && round.peek().constraints().length == 0, "collect private vector");
    check(round.undo(), "restore generated helper");
    final vector = round.peek().patterns()[0].helpers[0];
    check(round.apply("Use guide", d -> {
      d.addConstraint(SketchConstraint.horizontal("use", vector));
    }).ok, "reference vector separately");
    check(SketchPatternActions.deletePattern(round, patternId).ok && round.peek().entities().length == 2
      && round.peek().entities().find(e -> e.id == vector) != null, "preserve shared vector");

    final radial = new SketchEditor(disc);
    radial.selection.addEntity("c");
    check(SketchArrays.polar(radial, 5, 5, Math.PI / 2, 4).ok, "generate pivot");
    final ring = radial.peek().patterns()[0];
    radial.selection.selectPoint("o");
    check(SketchPatternActions.related(radial).length == 1, "resolve pattern from seed point");
    check(SketchPatternActions.select(radial, ring.id).ok && radial.selection.entities().length == 4,
      "explicit group selection");
    check(SketchPatternActions.dissolve(radial, ring.id).ok && radial.peek().points().length == 4,
      "generated pivot released");

    final gestures = new SketchEditor(disc);
    final input = new cadkit.sketch.edit.SketchToolHarness(gestures);
    final patternTool = new cadkit.sketch.edit.PatternTool(false);
    gestures.selection.addEntity("c");
    gestures.setTool(patternTool);
    input.click(1, 1).key("1").click(4, 1);
    check(patternTool.lastResult?.ok == false && gestures.sketch().entities().length == 1, "reject a total of one");
    input.key("Escape").click(1, 1).key("2").key("5").key("7").click(4, 1);
    check(patternTool.lastResult?.ok == false, "refuse excessive expansion");
    input.key("Escape").click(1, 1).move(4, 1);
    check(patternTool.preview().lines.length == 4, "preview the step");
    input.key("Escape");
    check(patternTool.preview().lines.length == 0 && gestures.sketch().entities().length == 1, "cancel pending step");

    // Polar: a point at (3,0) round the origin, six copies.
    final dial = new ConstrainedSketch();
    dial.addPoint(new SketchPoint("c", 0, 0)).addPoint(new SketchPoint("p", 3, 0)).addPoint(new SketchPoint("q", 4,
      0)).addEntity(SketchEntity.line("spoke", "p", "q"));
    // The original is anchored, so respacing the copies cannot move it.
    dial.addConstraint(SketchConstraint.fixed("fc", "c")).addConstraint(SketchConstraint.fixed("fp",
      "p")).addConstraint(SketchConstraint.fixed("fq", "q"));
    final wheel = new SketchEditor(dial);
    wheel.selection.addEntity("spoke");
    final spun = SketchArrays.polar(wheel, 0, 0, SketchArrays.fullTurn(6), 6);
    check(spun.ok, "polar array: " + spun.message);
    check(wheel.sketch().points().length == 3 + 10, "the centre point was reused: " + wheel.sketch().points().length);
    final turned = [for (entity in wheel.sketch().entities()) if (entity.kind == "line") entity];
    check(turned.length == 6, "six spokes");
    final sol = solvedOf(wheel);
    final angles:Array<Float> = [];
    for (entity in turned) {
      final a = sol.viewPoint(entity.first),
        b = sol.viewPoint(entity.second ?? throw new Exception("Missing second point"));
      check(near(Math.sqrt(a[0] * a[0] + a[1] * a[1]), 3) && near(Math.sqrt(b[0] * b[0] + b[1] * b[1]), 4),
        "each spoke keeps its length and radius");
      angles.push(Math.atan2(a[1], a[0]).roundTo(3));
    }
    std.Comparison.sort(angles);
    check(near(angles[1] - angles[0], Math.PI / 3, 1e-3) || near(angles[1] - angles[0], Math.PI / 3 - 0.001, 1e-3),
      "60 degrees apart: " + angles.join(","));
    // Changing the angle step respaces every copy.
    check(SketchArrays.setStep(wheel, "arr0", Math.PI / 6).ok, "set the step");
    final sol2 = solvedOf(wheel);
    var maxAngle = 0.0;
    for (entity in wheel.sketch().entities()) {
      if (entity.kind == "line") {
        final a = sol2.viewPoint(entity.first);
        maxAngle = Math.max(maxAngle, Math.atan2(a[1], a[0]));
      }
    }
    check(near(maxAngle, 5 * Math.PI / 6, 1e-6), "the copies respaced: " + maxAngle);
    check(!SketchArrays.setStep(wheel, "nothing", 1).ok, "an unknown array is refused");
    check(!SketchArrays.linear(wheel, 1, 0, 1).ok, "one copy is not an array");
  }

  static function offsets():Void {
    // A rectangle offset inwards: a smaller rectangle, held as plain geometry.
    final editor = rectangle();
    editor.selection.clear();
    final made = SketchOperations.offset(editor, 2, 0, 0.05, 0.5, 2, 1);
    check(made.ok, "offset a rectangle: " + made.message);
    final s = solvedOf(editor);
    final inner = [for (id in editor.selection.entities()) id];
    check(inner.length == 4, "four new lines, selected: " + inner.length);
    final xs:Array<Float> = [], ys:Array<Float> = [];
    for (entity in editor.sketch().entities()) {
      if (inner.contains(entity.id)) {
        xs.push(s.x(entity.first));
        ys.push(s.y(entity.first));
      }
    }
    std.Comparison.sort(xs);
    std.Comparison.sort(ys);
    check(near(xs[0], 0.5) && near(xs[3], 3.5) && near(ys[0], 0.5) && near(ys[3], 1.5),
      "inset by 0.5: " + xs + " " + ys);
    check(editor.sketch().points().length == 8, "corners are shared: " + editor.sketch().points().length);
    check(editor.undo() && editor.sketch().entities().length == 4, "offset undoes");

    // Outwards, with the distance taken from the side point: rounded corners.
    final outside = rectangle();
    final grown = SketchOperations.offset(outside, 2, 0, 0.05, 0, 2, -1);
    check(grown.ok, "offset outwards: " + grown.message);
    final arcs = [for (entity in outside.sketch().entities()) if (entity.kind == "arc") entity].length;
    check(arcs == 4, "rounded corners: " + arcs);
    final picker = outside.picker() ?? throw "missing offset picker";
    check(picker.chain(outside.selection.entities()[0]).length == 8, "offset arcs share endpoints with both lines");
    check(!SketchOperations.offset(rectangle(), 50, 50, 0.05, 1, 0, 0).ok, "nothing under the click");

    // The tool: pick, then say which side.
    final tooled = rectangle();
    final tool = new cadkit.sketch.edit.OffsetTool(0.25);
    tooled.setTool(tool);
    tooled.pointerDown(new cadkit.sketch.edit.SketchPointerEvent(2, 0, 0.05));
    tooled.pointerDown(new cadkit.sketch.edit.SketchPointerEvent(2, 1, 0.05));
    check(tool.lastResult != null && tool.lastResult.ok && tooled.sketch().entities().length == 8, "the offset tool");
    check(SketchKeymap.actionFor("i") == "tool:offset", "offset key");
  }

  static function keys():Void {
    check(SketchKeymap.actionFor("t") == "tool:trim" && SketchKeymap.toolFor("tool:trim") != null, "trim key");
    check(SketchKeymap.actionFor("f") == "tool:fillet" && SketchKeymap.actionFor("k") == "tool:chamfer",
      "fillet and chamfer keys");
    check(SketchKeymap.actionFor("m") == "tool:mirror" && SketchKeymap.toolFor("tool:mirror") != null, "mirror key");
    check(SketchKeymap.actionFor("e") == "tool:extend" && SketchKeymap.actionFor("b") == "tool:split",
      "extend and split keys");
  }
}
