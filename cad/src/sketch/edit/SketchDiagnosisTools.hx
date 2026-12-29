package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchSolveError;
import std.collections.ReadonlyArray;

/**
  working with what the solver reports. The constraints at fault can be selected; each way of removing a
  conflict or a redundancy is listed as a resolution set, tried against the sketch, so the ones offered are known to work; redundant
  constraints can all be removed at once; and constraints can be found by name or kind.
 */
class SketchDiagnosisTools {
  /** The constraints the solver blames (in conflict, or redundant), visible ones only. */
  public static function culprits(editor:SketchEditor):ReadonlyArray<String> {
    final diagnostic = editor.diagnostic();
    if (diagnostic == null || (diagnostic.status != "conflicting" && diagnostic.status != "redundant"
      && diagnostic.status != "nonconvergent")) {
      return [];
    }
    return diagnostic.constraintIds;
  }

  /** Selects the culprits (and nothing else); false when there are none. */
  public static function selectCulprits(editor:SketchEditor):Bool {
    final ids = culprits(editor);
    if (ids.length == 0)
      return false;
    editor.selection.clear();
    for (id in ids)
      editor.selection.selectConstraint(id, true);
    return true;
  }

  /**
    The ways to make the sketch solvable (or not redundant) by deleting constraints: each single constraint of each dependency group, and the
    solver's own suggestion for the whole set. Each is tried, the ones that work first, then smaller ones, then the ones that leave more freedom
    out (fewer degrees of freedom first: they keep more of the design).
   */
  public static function resolutionSets(editor:SketchEditor):Array<ResolutionSet> {
    final diagnostic = editor.diagnostic();
    if (diagnostic == null || (diagnostic.status != "conflicting" && diagnostic.status != "redundant"
      && diagnostic.status != "nonconvergent")) {
      return [];
    }
    final candidates:Array<Array<String>> = [];
    final add = function(ids:Array<String>):Void {
      final sorted = ids.copy();
      std.Comparison.sort(sorted);
      for (known in candidates) {
        if (known.join(",") == sorted.join(","))
          return;
      }
      if (sorted.length > 0)
        candidates.push(sorted);
    };
    final report = diagnostic.report;
    if (report != null) {
      for (group in report.dependencyGroups) {
        for (owner in group.owners)
          add([owner]);
      }
      add(report.suggestedRemovals);
    }
    if (candidates.length == 0) {
      for (id in diagnostic.constraintIds)
        add([id]);
    }
    final draft = editor.peek();
    final seed = editor.solution();
    final sets = [for (ids in candidates) tried(draft, seed, ids)];
    sets.sort(function(a:ResolutionSet, b:ResolutionSet):Int {
      if (a.restores != b.restores)
        return a.restores ? -1 : 1;
      if (a.clean != b.clean)
        return a.clean ? -1 : 1;
      if (a.constraintIds.length != b.constraintIds.length)
        return a.constraintIds.length - b.constraintIds.length;
      return a.degreesOfFreedom - b.degreesOfFreedom;
    });
    return sets;
  }

  private static function tried(draft:ConstrainedSketch, seed:Null<materia.cad.sketch.SolvedSketch>,
      ids:Array<String>):ResolutionSet {
    final trial = draft.copy();
    for (id in ids)
      trial.removeConstraint(id);
    try {
      final solved = trial.solve(seed);
      final status = solved.diagnostic.status;
      return ResolutionSet(ids, status != "conflicting" && status != "nonconvergent",
        status == "under-constrained" || status == "fully-constrained",
        solved.diagnostic.degreesOfFreedom);
    } catch (_:SketchSolveError) {
      return ResolutionSet(ids, false, false, 0);
    }
  }

  /** Deletes the constraints of a resolution set, as one undoable edit. */
  public static function resolve(editor:SketchEditor, set:ResolutionSet):SketchActionResult {
    final result = editor.apply("Resolve", function(draft:ConstrainedSketch):Void {
      for (id in set.constraintIds)
        draft.removeConstraint(id);
    });
    if (result.ok)
      editor.selection.clear();
    return result;
  }

  /** Deletes the constraints that only repeat others (the solver's suggestion for a redundant sketch). */
  public static function removeRedundant(editor:SketchEditor):SketchActionResult {
    final diagnostic = editor.diagnostic();
    if (diagnostic == null || diagnostic.status != "redundant" || diagnostic.report == null)
      return SketchActionResult.failure("nothing is redundant");
    final ids = diagnostic.report.suggestedRemovals;
    if (ids.length == 0)
      return SketchActionResult.failure("no constraint can be removed without losing rank");
    final result = editor.apply("Remove redundant", function(draft:ConstrainedSketch):Void {
      for (id in ids)
        draft.removeConstraint(id);
    });
    if (result.ok)
      editor.selection.clear();
    return result;
  }

  /** Constraints whose id contains `text` (any case), of `kind` when it is given ("" for any). Hidden rows are never listed. */
  public static function find(sketch:ConstrainedSketch, text:String, kind:String = ""):Array<String> {
    final needle = text.toLowerCase();
    final result:Array<String> = [];
    for (constraint in sketch.viewConstraints()) {
      if (!constraint.id.startsWith("ext.") && (kind == "" || constraint.kind == kind)
        && (needle == "" || constraint.id.toLowerCase().contains(needle))) {
        result.push(constraint.id);
      }
    }
    return result;
  }
}
