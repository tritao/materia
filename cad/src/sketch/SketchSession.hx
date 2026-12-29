package materia.cad.sketch;

import materia.cad.modeling.Sketch;
import std.collections.ReadonlyArray;

/**
 * An editable sketch draft whose solve state is independent of profile construction.
 * Open and under-constrained sketches can be solved and inspected before they are
 * ready to drive a solid feature.
 */
class SketchSession {
  private var authored:ConstrainedSketch;
  public private(set) var solution:Null<SolvedSketch>;
  /** After a solve that failed: the pose it stopped at, with the failing part named (see `SketchSolveError.partial`); else null. */
  public private(set) var partialSolution:Null<SolvedSketch>;
  public private(set) var lastValidSolution:Null<SolvedSketch>;
  public private(set) var diagnostic:Null<SolveDiagnostic>;
  public var degreesOfFreedom:Int {
    get return diagnostic?.degreesOfFreedom ?? 0;
  }
  public var conflictingConstraintIds:ReadonlyArray<String> {
    get return diagnostic?.constraintIds ?? [];
  }
  public var isSolved:Bool {
    get return solution != null && solution.diagnostic.converged;
  }

  public function new(sketch:ConstrainedSketch) {
    if (sketch == null)
      throw "sketch sessions require an authored sketch";
    authored = sketch.copy();
    solution = null;
    lastValidSolution = null;
    diagnostic = null;
    partialSolution = null;
    solveDraft();
  }

  /** Return an isolated copy of the current authored draft. */
  public function snapshot():ConstrainedSketch
    return authored.copy();

  /**
   * Apply one edit to a private copy, then solve it. Solver conflicts remain in
   * the draft for repair; malformed edits throw before replacing the current draft.
   */
  public function edit(change:(ConstrainedSketch) -> Void, reseed:Bool = false):Bool {
    if (change == null)
      throw "sketch edit callback must not be null";
    final candidate = authored.copy();
    change(candidate);
    for (pattern in candidate.patterns()) pattern.validate(candidate);
    authored = candidate;
    // The last solution seeds the solve and wins over the authored coordinates; an edit that moves points (move, rotate) must not be seeded by it.
    if (reseed)
      lastValidSolution = null;
    return solveDraft();
  }

  /**
    One step of a soft drag (see `ConstrainedSketch.drag`): the solution with `targets` pulled as close as the
    constraints allow, not diagnosed, the authored draft unchanged. False (and the solution kept) when the
    draft does not solve.
   */
  public function dragPreview(targets:Map<String, Array<Float>>):Bool {
    try {
      final candidate = authored.drag(targets, solution ?? lastValidSolution);
      solution = candidate;
      diagnostic = candidate.diagnostic;
      return true;
    } catch (_:SketchSolveError) {
      return false;
    }
  }

  /** Ends a drag: the dragged points' solved positions become their authored ones, and the draft is solved again. */
  public function commitDrag():Bool {
    final dragged = solution;
    if (dragged == null) return solveDraft();
    final before = lastValidSolution;
    final external = Map<String, Bool>();
    for (c in authored.constraints()) {
      if (c.kind == "fixed" && c.id.startsWith("ext.")) external.set(c.first, true);
    }
    final candidate = authored.copy();
    for (point in authored.points()) {
      if (external.exists(point.id)) continue;
      final at = dragged.point(point.id);
      if (before != null) {
        final prev = before.point(point.id);
        final dx = Math.abs(at[0] - prev[0]) > 1e-7;
        final dy = Math.abs(at[1] - prev[1]) > 1e-7;
        if (!dx && !dy) continue;
        candidate.replacePoint(SketchPoint(point.id, dx ? at[0] : point.x, dy ? at[1] : point.y));
      } else {
        candidate.replacePoint(SketchPoint(point.id, at[0], at[1]));
      }
    }
    for (entity in authored.entities()) {
      if (entity.kind == "circle" || entity.kind == "ellipse" || entity.kind == "ellipseArc"
        || entity.kind == "conic") {
        final r = dragged.radius(entity.id);
        final prevR = before?.radius(entity.id) ?? entity.radius;
        if (Math.abs(r - prevR) > 1e-7) candidate.replaceEntity(entity.withRadius(r));
      }
    }
    authored = candidate;
    // Seed the solve from the dragged pose: seeded from the one before the drag, a sketch with freedom would settle back there.
    lastValidSolution = dragged;
    return solveDraft();
  }

  /** Abandons a drag: the authored draft is solved again from where it was. */
  public function cancelDrag():Bool
    return solveDraft();

  /** Build a profile only when the current draft has a valid current solution. */
  public function buildProfile():Sketch {
    if (solution == null) {
      throw SketchSolveError(diagnostic
        ?? SolveDiagnostic({
          status: "invalid",
          converged: false,
          residual: 0,
          degreesOfFreedom: 0,
          iterations: 0,
          constraintIds: [],
          message: "sketch has no valid current solution"
        }));
    }
    return SketchProfile.build(authored, solution);
  }

  function solveDraft():Bool {
    try {
      final candidate = authored.solve(lastValidSolution);
      solution = candidate;
      partialSolution = null;
      lastValidSolution = candidate;
      diagnostic = candidate.diagnostic;
      return true;
    } catch (error:SketchSolveError) {
      solution = null;
      partialSolution = error.partial;
      diagnostic = error.diagnostic;
      return false;
    }
  }
}
