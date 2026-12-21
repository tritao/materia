import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.edit.FullyDefineOptions;
import cadkit.sketch.edit.SketchDiagnosisTools;
import cadkit.sketch.edit.SketchEditor;
import cadkit.sketch.edit.SketchFullyDefine;

/** working with what the solver reports (culprits, resolution sets, redundancy) and Fully Define. */
class SketchDiagnosisSmoke {
  public static function run():Void {
    conflicts();
    redundancy();
    finding();
    fullyDefine();
    schemes();
  }

  static function check(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchDiagnosisSmoke: " + message;
  }

  static function status(editor:SketchEditor):String {
    var d = editor.diagnostic();
    return d == null ? "none" : d.status;
  }

  static function dof(editor:SketchEditor):Int {
    var d = editor.diagnostic();
    return d == null ? -1 : d.degreesOfFreedom;
  }

  static function twoPoints():ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 5, 0)).addEntity(SketchEntity.line("l",
      "a", "b"));
    sketch.addConstraint(SketchConstraint.fixed("fix-a", "a")).addConstraint(SketchConstraint.horizontal("level", "l"));
    return sketch;
  }

  static function conflicts():Void {
    var sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("five", "a", "b", 5)).addConstraint(SketchConstraint.distance("six",
      "a", "b", 6));
    var editor = new SketchEditor(sketch);
    check(status(editor) == "conflicting", "the sketch conflicts: " + status(editor));
    var culprits = SketchDiagnosisTools.culprits(editor);
    check(culprits.indexOf("five") >= 0 && culprits.indexOf("six") >= 0, "both distances are blamed: " + culprits);
    check(SketchDiagnosisTools.selectCulprits(editor) && editor.selection.constraints().length == culprits.length,
      "the culprits are selected");

    var sets = SketchDiagnosisTools.resolutionSets(editor);
    check(sets.length >= 2, "at least two ways out: " + sets.length);
    for (set in sets)
      check(set.restores, "every set offered restores the sketch: " + set.label());
    var ids = [for (set in sets) set.constraintIds.join("+")];
    check(ids.indexOf("five") >= 0 && ids.indexOf("six") >= 0, "either distance can go: " + ids);
    var resolved = SketchDiagnosisTools.resolve(editor, sets[0]);
    check(resolved.ok, "resolve: " + resolved.message);
    check(status(editor) != "conflicting" && editor.sketch().constraints().length == 3, "resolved: " + status(editor));
    check(editor.undo(), "resolving undoes");
    check(status(editor) == "conflicting", "back to the conflict");

    // Nothing to resolve in a healthy sketch.
    check(SketchDiagnosisTools.resolutionSets(new SketchEditor(twoPoints())).length == 0,
      "no sets for a healthy sketch");
    check(!SketchDiagnosisTools.selectCulprits(new SketchEditor(twoPoints())), "no culprits either");
  }

  static function redundancy():Void {
    var sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("five", "a", "b",
      5)).addConstraint(SketchConstraint.distance("also-five", "a", "b", 5));
    var editor = new SketchEditor(sketch);
    check(status(editor) == "redundant", "redundant: " + status(editor));
    var sets = SketchDiagnosisTools.resolutionSets(editor);
    check(sets.length >= 1 && sets[0].restores && sets[0].clean, "a clean way out: " + sets.length);
    var removed = SketchDiagnosisTools.removeRedundant(editor);
    check(removed.ok, "remove redundant: " + removed.message);
    check(status(editor) == "fully-constrained" && editor.sketch().constraints().length == 3,
      "one distance left: " + status(editor));
    check(!SketchDiagnosisTools.removeRedundant(editor).ok, "nothing redundant now");
  }

  static function finding():Void {
    var sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("Length", "a", "b", 5));
    check(SketchDiagnosisTools.find(sketch, "len").join(",") == "Length", "by name, any case");
    check(SketchDiagnosisTools.find(sketch, "", "fixed").join(",") == "fix-a", "by kind");
    check(SketchDiagnosisTools.find(sketch, "level", "distance").length == 0, "name and kind together");
    check(SketchDiagnosisTools.find(sketch, "").length == 3, "everything");
  }

  /** Free-standing shapes of several kinds, nothing constrained. */
  static function shapes():Array<{name:String, sketch:ConstrainedSketch}> {
    var rect = new ConstrainedSketch();
    rect.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 4, 0)).addPoint(new SketchPoint("c", 4,
      2)).addPoint(new SketchPoint("d", 0, 2));
    rect.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("cd", "c", "d")).addEntity(SketchEntity.line("da", "d", "a"));

    var triangle = new ConstrainedSketch();
    triangle.addPoint(new SketchPoint("a", 0.3, 0.1)).addPoint(new SketchPoint("b", 5.2,
      0.7)).addPoint(new SketchPoint("c", 2.1, 4.4));
    triangle.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("ca", "c", "a"));

    var round = new ConstrainedSketch();
    round.addPoint(new SketchPoint("o", 1, 1)).addPoint(new SketchPoint("p", 8, 3)).addEntity(SketchEntity.circle("c1",
      "o", 2)).addEntity(SketchEntity.circle("c2", "p", 2));

    var arc = new ConstrainedSketch();
    arc.addPoint(new SketchPoint("o", 0, 0)).addPoint(new SketchPoint("s", 3, 0)).addPoint(new SketchPoint("e", 0,
      3.1));
    arc.addEntity(SketchEntity.arc("arc", "o", "s", "e")).addPoint(new SketchPoint("t", 6,
      6)).addEntity(SketchEntity.line("tail", "e", "t"));

    var mixed = new ConstrainedSketch();
    mixed.addPoint(new SketchPoint("a", 0, 0)).addPoint(new SketchPoint("b", 6, 0.4)).addPoint(new SketchPoint("m", 3,
      4));
    mixed.addEntity(SketchEntity.line("base", "a", "b")).addEntity(SketchEntity.circle("hole", "m",
      1)).addPoint(new SketchPoint("x", 9, 9));
    return [
      {name: "rectangle", sketch: rect},
      {name: "triangle", sketch: triangle},
      {name: "circles", sketch: round},
      {name: "arc and tail", sketch: arc},
      {name: "mixed", sketch: mixed}
    ];
  }

  static function fullyDefine():Void {
    for (shape in shapes()) {
      var editor = new SketchEditor(shape.sketch);
      check(dof(editor) > 0, shape.name + " starts free");
      var result = SketchFullyDefine.run(editor);
      check(result.ok, shape.name + ": " + result.message);
      check(status(editor) == "fully-constrained",
        shape.name + " ends fully constrained: " + status(editor) + " dof=" + dof(editor));
      check(result.message == "", shape.name + ": " + result.message);
      check(editor.undo() && status(editor) != "fully-constrained", shape.name + " undoes in one step");
      check(editor.redo() && status(editor) == "fully-constrained", shape.name + " redoes");
      check(!SketchFullyDefine.run(editor).ok, shape.name + " is already defined");
    }
    // Relations that hold come first: a rectangle is defined with horizontal, vertical and equal rather than only distances.
    var editor = new SketchEditor(shapes()[0].sketch);
    SketchFullyDefine.run(editor);
    var kinds = [for (constraint in editor.sketch().constraints()) constraint.kind];
    check(kinds.indexOf("horizontal") >= 0 && kinds.indexOf("vertical") >= 0, "relations are used: " + kinds);
    // Without relations it uses dimensions only.
    var plain = new SketchEditor(shapes()[0].sketch);
    var options = new FullyDefineOptions();
    options.relations = false;
    check(SketchFullyDefine.run(plain, options).ok && status(plain) == "fully-constrained",
      "dimensions alone can do it");
    var geometric = [for (constraint in plain.sketch().constraints()) if (constraint.kind == "horizontal"
      || constraint.kind == "vertical" || constraint.kind == "equal") constraint];
    check(geometric.length == 0, "no relations were added");
    // The geometry did not move.
    var original = new SketchEditor(shapes()[1].sketch);
    var before = original.solution();
    SketchFullyDefine.run(original);
    var after = original.solution();
    if (before == null || after == null) throw "SketchDiagnosisSmoke: expected solutions before and after";
    for (id in ["a", "b", "c"])
      check(Math.abs(before.x(id) - after.x(id)) < 1e-6 && Math.abs(before.y(id) - after.y(id)) < 1e-6,
        "point " + id + " stayed put: " + before.x(id) + "," + before.y(id) + " -> " + after.x(id) + "," + after.y(id)
        + " using " + [for (c in original.sketch().constraints()) c.id + "=" + c.value].join(" "));
    // A chosen datum is the point pinned.
    var datumed = new SketchEditor(shapes()[1].sketch);
    var chosen = new FullyDefineOptions();
    chosen.datum = "c";
    SketchFullyDefine.run(datumed, chosen);
    var fixed = [for (constraint in datumed.sketch().constraints()) if (constraint.kind == "fixed") constraint.first];
    check(fixed.join(",") == "c", "the datum is c: " + fixed);
  }

  static function schemes():Void {
    // Deterministic: the same sketch twice gives the same constraints.
    var one = new SketchEditor(shapes()[4].sketch), two = new SketchEditor(shapes()[4].sketch);
    SketchFullyDefine.run(one);
    SketchFullyDefine.run(two);
    var describe = (e:SketchEditor) -> [for (c in e.sketch().constraints()) c.id + ":" + c.kind + ":" + c.first + ":"
      + c.second + ":" + c.value].join("|");
    check(describe(one) == describe(two), "Fully Define is deterministic");
    // Baseline and chain both finish, and differ in what they measure from.
    var chain = new SketchEditor(shapes()[1].sketch), baseline = new SketchEditor(shapes()[1].sketch);
    var options = new FullyDefineOptions();
    options.scheme = "baseline";
    check(SketchFullyDefine.run(chain).ok && SketchFullyDefine.run(baseline, options).ok, "both schemes run");
    check(status(chain) == "fully-constrained" && status(baseline) == "fully-constrained", "and both finish");
  }
}
