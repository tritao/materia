import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchBuilder;
import materia.cad.sketch.SketchCheck;
import materia.cad.sketch.SketchGeometry;
import materia.cad.sketch.SketchIssue;

/** what the sketch check finds, and the fix it offers for a gap. */
class SketchCheckSmoke {
  public static function run():Void {
    clean();
    gaps();
    openEnds();
    tinyAndOverlapping();
  }

  static function issuesOf(sketch:ConstrainedSketch):Array<SketchIssue>
    return SketchCheck.run(sketch, sketch.solve());

  static function kinds(issues:Array<SketchIssue>):String {
    final result = [for (issue in issues) issue.kind];
    std.Comparison.sort(result);
    return result.join(",");
  }

  static function regionCount(sketch:ConstrainedSketch):Int {
    final geometry = SketchGeometry.build(sketch, sketch.solve());
    final count = geometry.regions().length;
    geometry.close();
    return count;
  }

  static function clean():Void {
    final s = SketchBuilder();
    s.rectangle(0, 0, 10, 10);
    expect(issuesOf(s.sketch()).length == 0, "a closed rectangle has nothing wrong: " + kinds(issuesOf(s.sketch())));
    final circle = SketchBuilder();
    circle.circle(circle.point(0, 0), 5);
    expect(issuesOf(circle.sketch()).length == 0, "a lone circle is closed");
    expect(issuesOf(ConstrainedSketch()).length == 0, "an empty sketch has nothing to check");
    // Construction geometry is not checked: an open construction line is fine.
    s.line(s.point(20, 20), s.point(30, 25), "guide", true);
    expect(issuesOf(s.sketch()).length == 0, "construction lines are left alone");
  }

  static function gaps():Void {
    // A rectangle whose last side stops a little short of where the first begins.
    final s = SketchBuilder();
    final a = s.point(0, 0, "a");
    final b = s.point(10, 0, "b");
    final c = s.point(10, 10, "c");
    final d = s.point(0, 10, "d");
    final almost = s.point(0, 0.1, "almost");
    s.line(a, b, "bottom");
    s.line(b, c, "right");
    s.line(c, d, "top");
    s.line(d, almost, "left");
    final sketch = s.sketch();
    final found = issuesOf(sketch);
    expect(kinds(found) == "empty,gap",
      "one gap (its two ends are not also reported as open), and nothing enclosed: " + kinds(found));
    final gap = [for (issue in found) if (issue.kind == "gap") issue][0];
    expect(gap.entityIds.join(",") == "bottom,left" || gap.entityIds.join(",") == "left,bottom",
      "between the bottom and left sides: " + gap.entityIds.join(","));
    expect(gap.pointIds.length == 2 && gap.fix != null, "and it offers a fix");
    expect(Math.abs(gap.y - 0.05) < 1e-9, "located in the middle of the gap: " + gap.y);
    expect(regionCount(sketch) == 0, "the gap leaves nothing enclosed");
    final closed = SketchCheck.close(sketch, gap);
    expect(closed.constraints().length == 1 && closed.constraints()[0].kind == "coincident",
      "the fix is a coincident constraint");
    expect(issuesOf(closed).length == 0, "and with it the sketch is clean: " + kinds(issuesOf(closed)));
    expect(regionCount(closed) == 1, "and encloses a region");
    // The original is untouched.
    expect(sketch.constraints().length == 0, "the fix is applied to a copy");
    // The same through the editor: one undoable step.
    final editor = materia.cad.sketch.edit.SketchEditor(sketch);
    final editorGap = [for (issue in editor.check()) if (issue.kind == "gap") issue][0];
    expect(editor.closeGap(editorGap).ok && editor.check().length == 0, "the editor closes the gap");
    expect(editor.undo() && editor.check().length == 2, "undo reopens it");
    editor.close();
    // A gap too wide to be one is two open ends.
    final wide = SketchBuilder();
    wide.rectangle(0, 0, 10, 10);
    wide.line(wide.point(40, 0), wide.point(50, 0), "far");
    expect(kinds(issuesOf(wide.sketch())) == "open-end,open-end",
      "two ends far apart are open ends: " + kinds(issuesOf(wide.sketch())));
  }

  static function openEnds():Void {
    // A rectangle with a spur sticking out of a corner.
    final s = SketchBuilder();
    s.rectangle(0, 0, 10, 10);
    s.line("p0", s.point(-5, -5), "spur");
    final found = issuesOf(s.sketch());
    expect(kinds(found) == "open-end", "the end of a spur joins nothing: " + kinds(found));
    expect(found[0].entityIds.join(",") == "spur", "and names it");
    // An arc and a line that are a joined, closed shape are fine; with one end left off they are not.
    final d = SketchBuilder();
    final centre = d.point(0, 0);
    final left = d.point(-5, 0);
    final right = d.point(5, 0);
    d.arc(centre, right, left, false, "dome");
    d.line(left, right, "floor");
    expect(issuesOf(d.sketch()).length == 0, "a half disc is closed");
    final broken = SketchBuilder();
    final bc = broken.point(0, 0);
    final bl = broken.point(-5, 0);
    final br = broken.point(5, 0);
    final bf = broken.point(5, 0.0001, "off");
    broken.arc(bc, br, bl, false, "dome");
    broken.line(bl, bf, "floor");
    // The line crosses the arc just short of its end, so this one still encloses a region: the check reports only the loose ends.
    expect(kinds(issuesOf(broken.sketch())) == "gap",
      "an end 0.0001 off is a gap: " + kinds(issuesOf(broken.sketch())));
  }

  static function tinyAndOverlapping():Void {
    final s = SketchBuilder();
    s.rectangle(0, 0, 100, 100);
    final a = s.point(10, 10);
    final b = s.point(10.001, 10);
    s.line(a, b, "speck");
    final found = issuesOf(s.sketch());
    expect(kinds(found).contains("tiny"), "a line a thousandth of the size is tiny: " + kinds(found));
    // Two lines on the same stretch.
    final o = SketchBuilder();
    o.rectangle(0, 0, 10, 10);
    o.line(o.point(2, 0), o.point(7, 0), "double");
    final overlap = issuesOf(o.sketch());
    expect(kinds(overlap).contains("overlap"), "a line along a side overlaps it: " + kinds(overlap));
    final named = [for (issue in overlap) if (issue.kind == "overlap") issue][0];
    expect(named.entityIds.contains("double"), "and names it");
    // Curves that enclose nothing.
    final none = SketchBuilder();
    none.line(none.point(0, 0), none.point(10, 0), "one");
    none.line(none.point(10, 0), none.point(10, 10), "two");
    expect(kinds(issuesOf(none.sketch())).contains("empty"), "a path that encloses nothing is said to");
  }

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchCheckSmoke: " + message;
  }
}
