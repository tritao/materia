package materia.cad.sketch;

import materia.cad.parametric.EvaluationCancelled;
import materia.kinematics.solve.ConstraintDiagnosis;
import materia.kinematics.solve.SparseRow;
import std.collections.HashMap;

/** Typed outcomes for non-throwing `SketchSolver.trySolve`. */
enum SketchSolveOutcomeError {
  SolveFailed(error:SketchSolveError);
  Cancelled(error:EvaluationCancelled);
}

/**
  Solves a constrained sketch and diagnoses it, entirely in Haxeon. The work
  is split by concern:
  - `SketchLayout`: variables, constraints, validation, scale, starting pose;
  - `SketchEquations`: each constraint kind's residual and analytic Jacobian;
  - `SketchPartition`: parts (constraints sharing variables) and their orderings;
  - `SketchPartSolver`: Levenberg-Marquardt over one part with a sparse Cholesky;
  - `SketchPartDiagnosis`: `ConstraintDiagnosis` per part and the witness pose;
  - `SketchSolveCache`: how parts are recognised across solves.
  This class only orchestrates: each part is reused from the seed when nothing
  it depends on changed, otherwise solved and diagnosed; reports merge.
 */
class SketchSolver {
  final layout:SketchLayout;
  final equations:SketchEquations;
  final diagnoseParts:Bool;
  /** Points being dragged and where to (soft drag targets, plan C5.3); null for a plain solve. */
  final targets:Null<Map<String, Array<Float>>>;
  /** How lightly a drag target pulls against the constraints (see `SketchPartSolver.pull`). */
  static inline final DRAG_WEIGHT:Float = 1e-3;

  function new(sketch:ConstrainedSketch, final seed:Null<SolvedSketch>, cancellationCheck:Null<() -> Bool>,
      diagnose:Bool,
      ?targets:Map<String, Array<Float>>) {
    this.targets = targets;
    layout = SketchLayout(sketch, cancellationCheck);
    equations = SketchEquations(layout);
    diagnoseParts = diagnose;
  }

  /**
    With `diagnose` false (while dragging), parts that re-solve report their
    previous diagnosis (`SolveDiagnostic.diagnosed` is then false).
   */
  public static function trySolve(sketch:ConstrainedSketch, seed:Null<SolvedSketch> = null,
      cancellationCheck:Null<() -> Bool> = null, diagnose:Bool = true,
      ?targets:Map<String, Array<Float>>):Result<SolvedSketch, SketchSolveOutcomeError> {
    try {
      return Ok(SketchSolver(sketch, seed, cancellationCheck, diagnose, targets).run());
    } catch (error:SketchSolveError) {
      return Err(SolveFailed(error));
    } catch (error:EvaluationCancelled) {
      return Err(Cancelled(error));
    }
  }

  public static function solve(sketch:ConstrainedSketch, seed:Null<SolvedSketch> = null,
      cancellationCheck:Null<() -> Bool> = null, diagnose:Bool = true,
      ?targets:Map<String, Array<Float>>):SolvedSketch return switch trySolve(sketch, seed, cancellationCheck,
    diagnose, targets) {
      case Ok(solved): solved;
      case Err(SolveFailed(error)): throw error;
      case Err(Cancelled(error)): throw error;
    };

  /**
    Test hook for `materia.kinematics.solve.JacobianCheck`: the authored variables (point
    x/y pairs, then radii) and the residuals and analytic Jacobian as
    functions of them, in sketch units, with each row's constraint and the
    residual a solve accepts as satisfied. Tangent sides and branches are
    fixed from the authored pose, as a solve would fix them.
   */
  public static function probe(sketch:ConstrainedSketch):{
    variables:Array<Float>,
    residuals:(Array<Float>) -> Array<Float>,
    jacobian:(Array<Float>) -> Array<Float>,
    owners:Array<String>,
    satisfiedWithin:Float
  } {
    final solver = SketchSolver(sketch, null, null, true);
    final layout = solver.layout, equations = solver.equations;
    layout.validate();
    final x = layout.authoredPose();
    equations.residuals(x, layout.allConstraints);
    layout.normalizationScale = layout.characteristicScale(x);
    equations.fixTangentBranches(x);
    final writer = SketchRowWriter();
    return {variables: x,
      residuals: values -> equations.residuals(values, layout.allConstraints).values,
      jacobian: values -> {
        final rows = equations.rows(values, layout.allConstraints,
          equations.residuals(values, layout.allConstraints).values.length, writer);
        // Entries are with respect to x / s; dividing by s gives them with respect to x.
        final dense = [for (_ in 0...rows.length * layout.variableCount) 0.0];
        for (row in 0...rows.length) {
          for (e in 0...rows[row].index.length) {
            dense[row * layout.variableCount + rows[row].index[e]] += rows[row].value[e]
              / layout.variableScale(rows[row].index[e]);
          }
        }
        return dense;
      },
        owners: equations.residuals(x, layout.allConstraints).owners,
        satisfiedWithin: sketch.settings.tolerance * 10};
  }

  function run():SolvedSketch {
    layout.checkCancelled();
    layout.validate();
    // Evaluating once checks every constraint's references and supported combination.
    final checkVal:Array<Float> = [];
    final checkOwn:Array<String> = [];
    checkVal.reserve(layout.allConstraints.length * 2);
    checkOwn.reserve(layout.allConstraints.length * 2);
    final authored = layout.authoredPose();
    equations.residualsInto(authored, layout.allConstraints, false, checkVal, checkOwn);
    var x = seed == null ? authored : layout.seededPose(seed);
    layout.normalizationScale = layout.characteristicScale(x);
    equations.fixTangentBranches(x);
    final partition = SketchPartition(layout);
    final solver = SketchPartSolver(layout, equations, partition);
    // Drag targets by variable; a dragged point no constraint touches simply goes there.
    final targetVariables:Array<{variable:Int, value:Float}> = [];
    final dragged = targets;
    if (dragged != null) {
      for (id => target in dragged) {
        final index = layout.pointIndex.get(id);
        if (index == null || target.length != 2) throw layout.invalid("a drag target names a missing point", [id]);
        for (axis in 0...2) {
          targetVariables.push({variable: index + axis, value: target[axis]});
          if (partition.partOf(index + axis) < 0) x[index + axis] = target[axis];
        }
      }
    }
    final diagnosis = SketchPartDiagnosis(layout, equations, partition, solver);
    final tolerance = layout.solveTolerance;

    var iterations = 0;
    var failed = false;
    var stationary = true;
    var degenerate = false;
    var diagnosed = true;
    final failedParts:Array<Int> = [];
    final conflictingIds:Array<String> = [];
    final failingIds:Array<String> = [];
    final reports:Array<DiagnosisReport> = [];
    final free:Array<Int> = [];
    final cache = Map<String, CachedPart>();
    final structures = Map<String, PartStructure>();
    reports.reserve(partition.parts.length);
    final previous = seed?.partCache;
    final previousStructures = seed?.structures;
    for (part in partition.parts) {
      layout.checkCancelled();
      final key = SketchSolveCache.key(layout, part);
      final values = SketchSolveCache.values(layout, part);
      // The same structure (a drag changes only values) keeps its orderings and its last diagnosis.
      final known = previousStructures?.get(key);
      if (known != null) {
        part.position = known.position;
        part.first = known.first;
        part.ordered = true;
      }
      // Unchanged constraints, fixed positions and settings, seeded from its own solution: already solved.
      var partTargets:Null<Array<{variable:Int, value:Float}>> = null;
      if (targetVariables.length > 0) {
        for (target in targetVariables) {
          if (partition.partOf(target.variable) == part.id) {
            if (partTargets == null) partTargets = [];
            partTargets.push(target);
          }
        }
      }
      final hasTargets = partTargets != null;
      final cached = previous == null || hasTargets ? null : previous.get(key);
      if (cached != null && SketchSolveCache.sameValues(cached.values, values)) {
        reports.push(cached.report);
        for (variable in cached.free) free.push(variable);
        if (cached.degenerate) degenerate = true;
        cache.set(key, cached);
        if (known != null) structures.set(key, known);
        continue;
      }
      // A dragged part is pulled towards its targets, then solved exactly from there.
      if (partTargets != null) x = solver.pull(x, part, partTargets, DRAG_WEIGHT);
      final solved = solver.solve(x, part, false, seed != null || hasTargets, true);
      x = solved.x;
      iterations = iterations > solved.iterations ? iterations : solved.iterations;
      if (!diagnoseParts && known != null && solved.norm <= tolerance) {
        // Dragging: report the last diagnosis; the solve on release checks this part again.
        reports.push(known.report);
        for (variable in known.free) free.push(variable);
        if (known.degenerate) degenerate = true;
        diagnosed = false;
        structures.set(key, {
          position: part.position,
          first: part.first,
          rows: known.rows,
          report: known.report,
          degenerate: known.degenerate,
          free: known.free
        });
        continue;
      }
      final rows = (known != null
        && known.rows != null) ? known.rows : diagnosis.structuralRows(part, solved.set.values.length);
      final local = diagnosis.localRows(x, part, solved.set.values.length);
      var report = diagnosis.diagnose(x, part, solved.set, rows, local);
      var partDegenerate = false;
      var diagnosedAt = x;
      var freeLocal:Null<Array<SparseRow>> = local;
      if (solved.norm > tolerance) {
        failed = true;
        failedParts.push(part.id);
        final limit = Math.max(layout.sketch.settings.rankTolerance, tolerance * 10) * (1 + solved.norm);
        if (layout.norm(solver.gradient(x, part, solved.set)) > limit)
          stationary = false;
        for (id in report.conflictingOwners()) {
          if (!conflictingIds.contains(id)
            && !layout.internalIds.exists(id)) {
            conflictingIds.push(id);
          }
        }
        for (id in failingOwners(solved.set, tolerance * 10)) {
          if (!failingIds.contains(id)
            && !layout.internalIds.exists(id)) {
            failingIds.push(id);
          }
        }
      } else if (report.rank < solved.set.values.length) {
        // A dependency here may belong to this pose only: compare with the rank at a nearby pose of the same shape.
        // Snapshot `solved.set` before `witnessPose` invokes `solver.solve` and reuses its residual buffers.
        final savedSet:SketchResidualSet = SketchResidualSet(values: solved.set.values.copy(),
          owners: solved.set.owners.copy());
        final witness = diagnosis.witnessPose(x, part);
        if (witness != null) {
          final witnessLocal = diagnosis.localRows(witness, part, savedSet.values.length);
          final generic = diagnosis.diagnose(witness, part, savedSet, null, witnessLocal);
          if (generic.rank > report.rank) {
            report = generic;
            partDegenerate = true;
            diagnosedAt = witness;
            freeLocal = witnessLocal;
          }
        }
      }
      if (partDegenerate) degenerate = true;
      // What still moves, at the pose whose rank the report gives.
      final partFree = diagnosis.freeVariables(diagnosedAt, part, solved.set, partDegenerate ? null : rows, freeLocal);
      for (variable in partFree) free.push(variable);
      if (solved.norm <= tolerance)
        cache.set(key, {values: values, report: report, degenerate: partDegenerate, free: partFree});
      structures.set(key, {
        position: part.position,
        first: part.first,
        rows: rows,
        report: report,
        degenerate: partDegenerate,
        free: partFree
      });
      reports.push(report);
    }

    final report = ConstraintDiagnosis.merge(reports,
      layout.variableCount).withoutOwners(id -> layout.internalIds.exists(id));
    final currentNorm = layout.norm(equations.residualsInto(x, layout.allConstraints, false, checkVal,
      checkOwn).values);
    final dof = report.degreesOfFreedom;
    if (failed) {
      final status = stationary ? "conflicting" : "nonconvergent";
      final badIds = stationary && conflictingIds.length > 0 ? conflictingIds : failingIds;
      std.Comparison.sort(badIds);
      final message = stationary
        ? "solve stopped at a locally stationary residual; the listed constraints are locally incompatible, which is not proof of global inconsistency"
        : "constraint solve exhausted its iteration limit while a local descent direction remained";
      final failedDiag = SolveDiagnostic({
        status: status,
        converged: false,
        residual: currentNorm,
        degreesOfFreedom: dof,
        iterations: iterations,
        constraintIds: badIds,
        message: message,
        report: report
      });
      throw SketchSolveError(failedDiag, partialSolution(x, partition, failedParts, failedDiag));
    }
    final redundant = report.redundantOwners();
    final status = if (redundant.length > 0) "redundant" else if (dof == 0) "fully-constrained"
      else "under-constrained";
    var message = status == "redundant"
      ? "solution converged with locally redundant constraints" : "solution converged";
    if (degenerate)
      message += "; the constraints are independent in general but the solved pose is degenerate";
    final diagnostic = SolveDiagnostic({
      status: status,
      converged: true,
      residual: currentNorm,
      degreesOfFreedom: dof,
      iterations: iterations,
      constraintIds: redundant,
      message: message,
      report: report,
      degenerate: degenerate,
      diagnosed: diagnosed
    });
    layout.checkCancelled();
    final rawPoints = layout.sketch.viewPoints();
    final rawEntities = layout.sketch.viewEntities();
    final coordinates:Map<String, Array<Float>> = Map();
    for (point in rawPoints) {
      final i = layout.pointIndex.get(point.id);
      if (i == null) throw layout.invalid("missing point: " + point.id, [point.id]);
      coordinates.set(point.id, [x[i], x[i + 1]]);
    }
    final radii:Map<String, Float> = Map();
    if (layout.radiusEntityIds.length > 0) {
      for (entityId in layout.radiusEntityIds) {
        final i = layout.radiusIndex.get(entityId);
        if (i == null) continue;
        radii.set(entityId, x[i]);
      }
    }
    // Free: what a part's constraints leave free, and every variable no constraint touches.
    final isFree:Array<Bool> = [];
    isFree.resize(layout.variableCount, true);
    for (part in partition.parts) {
      for (variable in part.variables) isFree[variable] = false;
    }
    for (variable in free) isFree[variable] = true;
    final freePoints:Array<String> = [];
    for (point in rawPoints) {
      final i = layout.pointIndex.get(point.id);
      if (i == null) throw layout.invalid("missing point: " + point.id, [point.id]);
      if (isFree[i] || isFree[i + 1]) freePoints.push(point.id);
    }
    final freeEntities:Array<String> = [];
    var freePointSet:Null<HashMap<String, Bool>> = null;
    if (freePoints.length > 0) {
      final set = HashMap<String, Bool>();
      set.reserve(freePoints.length);
      for (id in freePoints) set.set(id, true);
      freePointSet = set;
    }
    for (entity in rawEntities) {
      var moves = false;
      if (freePointSet != null) {
        for (i in 0...entity.pointCount()) {
          if (freePointSet.exists(entity.pointAt(i))) {
            moves = true;
            break;
          }
        }
      }
      final r = layout.radiusIndex.get(entity.id);
      if (r != null && isFree[r]) moves = true;
      if (moves) freeEntities.push(entity.id);
    }
    return SolvedSketch(coordinates, radii, diagnostic, {
      partCache: cache,
      structures: structures,
      freePoints: freePoints,
      freeEntities: freeEntities,
      referenceValues: measureReferences(coordinates, radii)
    });
  }

  /** The pose a failed solve stopped at, with the points and entities of the failing parts named. */
  function partialSolution(x:Array<Float>, partition:SketchPartition, failedParts:Array<Int>,
      diagnostic:SolveDiagnostic):SolvedSketch {
    final coordinates:Map<String, Array<Float>> = Map();
    final failedPoints:Array<String> = [];
    final failedEntities:Array<String> = [];
    for (point in layout.sketch.viewPoints()) {
      final i = layout.pointIndex.get(point.id);
      if (i == null) throw layout.invalid("missing point: " + point.id, [point.id]);
      coordinates.set(point.id, [x[i], x[i + 1]]);
      if (failedParts.contains(partition.partOf(i)) || failedParts.contains(partition.partOf(i + 1)))
        failedPoints.push(point.id);
    }
    final radii:Map<String, Float> = Map();
    for (entity in layout.sketch.viewEntities()) {
      final r = layout.radiusIndex.get(entity.id);
      if (r != null) radii.set(entity.id, x[r]);
      var failedHere = r != null && failedParts.contains(partition.partOf(r));
      for (i in 0...entity.pointCount()) {
        if (failedPoints.contains(entity.pointAt(i))) {
          failedHere = true;
          break;
        }
      }
      if (failedHere) failedEntities.push(entity.id);
    }
    return SolvedSketch(coordinates, radii, diagnostic, {
      failedPoints: failedPoints,
      failedEntities: failedEntities
    });
  }

  /**
    The reference dimensions measured on the solved geometry, as their driving rows define them: the distance
    between two points, a circle's radius, and the signed angle from the first line's direction to the second's.
   */
  function measureReferences(coordinates:Map<String, Array<Float>>, radii:Map<String, Float>):Map<String, Float> {
    final result = Map<String, Float>();
    for (constraint in layout.referenceList) {
      final measured = SketchMeasure.value(constraint, layout.entities, coordinates, radii);
      if (measured == null) {
        throw layout.invalid("a " + constraint.kind + " reference dimension cannot be measured on what it names",
          [constraint.id]);
      }
      result.set(constraint.id, measured);
    }
    return result;
  }

  static function failingOwners(set:SketchResidualSet, tolerance:Float):Array<String> {
    final out:Array<String> = [];
    for (i in 0...set.values.length) {
      if (Math.abs(set.values[i]) > tolerance && !out.contains(set.owners[i])) out.push(set.owners[i]);
    }
    return out;
  }
}
