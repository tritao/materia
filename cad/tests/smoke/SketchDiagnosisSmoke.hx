import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.edit.FullyDefineOptions;
import materia.cad.sketch.edit.SketchDiagnosisTools;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchFullyDefine;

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
    final d = editor.diagnostic();
    return d?.status ?? "none";
  }

  static function dof(editor:SketchEditor):Int {
    final d = editor.diagnostic();
    return d?.degreesOfFreedom ?? -1;
  }

  static function twoPoints():ConstrainedSketch {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 5, 0)).addEntity(SketchEntity.line("l",
      "a", "b"));
    sketch.addConstraint(SketchConstraint.fixed("fix-a", "a")).addConstraint(SketchConstraint.horizontal("level", "l"));
    return sketch;
  }

  static function conflicts():Void {
    final sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("five", "a", "b", 5)).addConstraint(SketchConstraint.distance("six",
      "a", "b", 6));
    final editor = SketchEditor(sketch);
    check(status(editor) == "conflicting", "the sketch conflicts: " + status(editor));
    final culprits = SketchDiagnosisTools.culprits(editor);
    check(culprits.contains("five") && culprits.contains("six"), "both distances are blamed: " + culprits);
    check(SketchDiagnosisTools.selectCulprits(editor) && editor.selection.constraints().length == culprits.length,
      "the culprits are selected");

    final sets = SketchDiagnosisTools.resolutionSets(editor);
    check(sets.length >= 2, "at least two ways out: " + sets.length);
    for (set in sets)
      check(set.restores, "every set offered restores the sketch: " + set.label());
    final ids = [for (set in sets) set.constraintIds.join("+")];
    check(ids.contains("five") && ids.contains("six"), "either distance can go: " + ids);
    final resolved = SketchDiagnosisTools.resolve(editor, sets[0]);
    check(resolved.ok, "resolve: " + resolved.message);
    check(status(editor) != "conflicting" && editor.sketch().constraints().length == 3, "resolved: " + status(editor));
    check(editor.undo(), "resolving undoes");
    check(status(editor) == "conflicting", "back to the conflict");

    // Nothing to resolve in a healthy sketch.
    check(SketchDiagnosisTools.resolutionSets(SketchEditor(twoPoints())).length == 0,
      "no sets for a healthy sketch");
    check(!SketchDiagnosisTools.selectCulprits(SketchEditor(twoPoints())), "no culprits either");
  }

  static function redundancy():Void {
    final sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("five", "a", "b",
      5)).addConstraint(SketchConstraint.distance("also-five", "a", "b", 5));
    final editor = SketchEditor(sketch);
    check(status(editor) == "redundant", "redundant: " + status(editor));
    final sets = SketchDiagnosisTools.resolutionSets(editor);
    check(sets.length >= 1 && sets[0].restores && sets[0].clean, "a clean way out: " + sets.length);
    final removed = SketchDiagnosisTools.removeRedundant(editor);
    check(removed.ok, "remove redundant: " + removed.message);
    check(status(editor) == "fully-constrained" && editor.sketch().constraints().length == 3,
      "one distance left: " + status(editor));
    check(!SketchDiagnosisTools.removeRedundant(editor).ok, "nothing redundant now");
  }

  static function finding():Void {
    final sketch = twoPoints();
    sketch.addConstraint(SketchConstraint.distance("Length", "a", "b", 5));
    check(SketchDiagnosisTools.find(sketch, "len").join(",") == "Length", "by name, any case");
    check(SketchDiagnosisTools.find(sketch, "", "fixed").join(",") == "fix-a", "by kind");
    check(SketchDiagnosisTools.find(sketch, "level", "distance").length == 0, "name and kind together");
    check(SketchDiagnosisTools.find(sketch, "").length == 3, "everything");
  }

  /** Free-standing shapes of several kinds, nothing constrained. */
  static function shapes():Array<{name:String, sketch:ConstrainedSketch}> {
    final rect = ConstrainedSketch();
    rect.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 4, 0)).addPoint(SketchPoint("c", 4,
      2)).addPoint(SketchPoint("d", 0, 2));
    rect.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("cd", "c", "d")).addEntity(SketchEntity.line("da", "d", "a"));

    final triangle = ConstrainedSketch();
    triangle.addPoint(SketchPoint("a", 0.3, 0.1)).addPoint(SketchPoint("b", 5.2,
      0.7)).addPoint(SketchPoint("c", 2.1, 4.4));
    triangle.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("ca", "c", "a"));

    final round = ConstrainedSketch();
    round.addPoint(SketchPoint("o", 1, 1)).addPoint(SketchPoint("p", 8, 3)).addEntity(SketchEntity.circle("c1",
      "o", 2)).addEntity(SketchEntity.circle("c2", "p", 2));

    final arc = ConstrainedSketch();
    arc.addPoint(SketchPoint("o", 0, 0)).addPoint(SketchPoint("s", 3, 0)).addPoint(SketchPoint("e", 0,
      3.1));
    arc.addEntity(SketchEntity.arc("arc", "o", "s", "e")).addPoint(SketchPoint("t", 6,
      6)).addEntity(SketchEntity.line("tail", "e", "t"));

    final mixed = ConstrainedSketch();
    mixed.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 6, 0.4)).addPoint(SketchPoint("m", 3,
      4));
    mixed.addEntity(SketchEntity.line("base", "a", "b")).addEntity(SketchEntity.circle("hole", "m",
      1)).addPoint(SketchPoint("x", 9, 9));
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
      final editor = SketchEditor(shape.sketch);
      check(dof(editor) > 0, shape.name + " starts free");
      final result = SketchFullyDefine.run(editor);
      check(result.ok, shape.name + ": " + result.message);
      check(status(editor) == "fully-constrained",
        shape.name + " ends fully constrained: " + status(editor) + " dof=" + dof(editor));
      check(result.message == "", shape.name + ": " + result.message);
      check(editor.undo() && status(editor) != "fully-constrained", shape.name + " undoes in one step");
      check(editor.redo() && status(editor) == "fully-constrained", shape.name + " redoes");
      check(!SketchFullyDefine.run(editor).ok, shape.name + " is already defined");
    }
    // Relations that hold come first: a rectangle is defined with horizontal, vertical and equal rather than only distances.
    final editor = SketchEditor(shapes()[0].sketch);
    SketchFullyDefine.run(editor);
    final kinds = [for (constraint in editor.sketch().constraints()) constraint.kind];
    check(kinds.contains("horizontal") && kinds.contains("vertical"), "relations are used: " + kinds);
    // Without relations it uses dimensions only.
    final plain = SketchEditor(shapes()[0].sketch);
    final options = FullyDefineOptions();
    options.relations = false;
    check(SketchFullyDefine.run(plain, options).ok && status(plain) == "fully-constrained",
      "dimensions alone can do it");
    final geometric = [for (constraint in plain.sketch().constraints()) if (constraint.kind == "horizontal"
      || constraint.kind == "vertical" || constraint.kind == "equal") constraint];
    check(geometric.length == 0, "no relations were added");
    // The geometry did not move.
    final original = SketchEditor(shapes()[1].sketch);
    final before = original.solution();
    SketchFullyDefine.run(original);
    final after = original.solution();
    if (before == null || after == null) throw "SketchDiagnosisSmoke: expected solutions before and after";
    for (id in ["a", "b", "c"]) {
      check(Math.abs(before.x(id) - after.x(id)) < 1e-6 && Math.abs(before.y(id) - after.y(id)) < 1e-6,
        "point " + id + " stayed put: " + before.x(id) + "," + before.y(id) + " -> " + after.x(id) + "," + after.y(id)
        + " using " + [for (c in original.sketch().constraints()) c.id + "=" + c.value].join(" "));
    }
    // A chosen datum is the point pinned.
    final datumed = SketchEditor(shapes()[1].sketch);
    final chosen = FullyDefineOptions();
    chosen.datum = "c";
    SketchFullyDefine.run(datumed, chosen);
    final fixed = [for (constraint in datumed.sketch().constraints()) if (constraint.kind == "fixed") constraint.first];
    check(fixed.join(",") == "c", "the datum is c: " + fixed);
  }

  static function schemes():Void {
    // Deterministic: the same sketch twice gives the same constraints.
    final one = SketchEditor(shapes()[4].sketch);
    final two = SketchEditor(shapes()[4].sketch);
    SketchFullyDefine.run(one);
    SketchFullyDefine.run(two);
    final describe = (e:SketchEditor) -> [for (c in e.sketch().constraints()) c.id + ":" + c.kind + ":" + c.first + ":"
      + c.second + ":" + c.value].join("|");
    check(describe(one) == describe(two), "Fully Define is deterministic");
    // Baseline and chain both finish, and differ in what they measure from.
    final chain = SketchEditor(shapes()[1].sketch);
    final baseline = SketchEditor(shapes()[1].sketch);
    final options = FullyDefineOptions();
    options.scheme = "baseline";
    check(SketchFullyDefine.run(chain).ok && SketchFullyDefine.run(baseline, options).ok, "both schemes run");
    check(status(chain) == "fully-constrained" && status(baseline) == "fully-constrained", "and both finish");
  }
}
