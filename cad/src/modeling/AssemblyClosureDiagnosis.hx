package materia.cad.modeling;

import materia.kinematics.ClosureTask;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.kinematics.RootMotion;
import materia.kinematics.solve.ConstraintDiagnosis;
import materia.kinematics.solve.SparseRow;

/**
  The rows of a closure (or mate) problem at a state, diagnosed over the
  problem's columns. Rows are divided by their tolerances, so |r| <= 1 is
  satisfied; owners are closure or mate IDs. Used by `AssemblyLoopSolver`
  (through `AssemblySolve`).

  Entries that cannot matter are dropped before the diagnosis equilibrates
  the rows (which would otherwise blow roundoff up to a unit row): those for
  which moving the variable across its characteristic range (a radian, or
  `scale` in the length unit) changes the row by under `NEGLIGIBLE` of its
  tolerance. A row whose gradient vanishes at a singular pose is then the
  empty, dependent row it is.
 */
class AssemblyClosureDiagnosis {
  static inline final NEGLIGIBLE:Float = 1e-6;

  public static function diagnose(problem:KinematicProblem, state:KinematicState, scale:Float):DiagnosisReport {
    final system = rows(problem, state, scale);
    return ConstraintDiagnosis.diagnoseSparse(system.rows,
      system.width,
      system.owners,
      system.residual,
      ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE);
  }

  /**
    The owners among `candidates` that add nothing: without their rows the rank is the same, so every row of
    theirs is implied by the others (a mate repeated, not one that merely overlaps another, as a coaxial mate
    and a planar mate both holding one axis do).
   */
  public static function impliedOwners(problem:KinematicProblem,
      state:KinematicState,
      scale:Float,
      candidates:Array<String>):Array<String> {
    final system = rows(problem, state, scale);
    final full = ConstraintDiagnosis.diagnoseSparse(system.rows,
      system.width,
      system.owners,
      system.residual,
      ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE).rank;
    final implied:Array<String> = [];
    for (candidate in candidates) {
      final kept = [for (row in 0...system.rows.length) if (system.owners[row] != candidate) row];
      if (kept.length == system.rows.length) continue;
      final rank = ConstraintDiagnosis.diagnoseSparse([for (row in kept) system.rows[row]],
        system.width,
        [for (row in kept) system.owners[row]],
        [for (row in kept) system.residual[row]],
        ConstraintDiagnosis.DEFAULT_RANK_TOLERANCE).rank;
      if (rank == full) implied.push(candidate);
    }
    return implied;
  }

  /**
    How free each of the problem's columns is (see `ConstraintDiagnosis.freedom`), with the columns scaled to
    their characteristic range as the diagnosis's rows are: a column above `ConstraintDiagnosis.FREE_TOLERANCE`
    is a motion the rows still allow.
   */
  public static function columnFreedom(problem:KinematicProblem, state:KinematicState, scale:Float):Array<Float> {
    final system = rows(problem, state, scale);
    return ConstraintDiagnosis.freedom(system.rows, system.width);
  }

  static function rows(problem:KinematicProblem, state:KinematicState, scale:Float):{
    rows:Array<SparseRow>,
    width:Int,
    owners:Array<String>,
    residual:Array<Float>
  } {
    final model = problem.model, layout = problem.layout(), width = layout.width, rows = problem.rowCount();
    final residual = [for (_ in 0...rows) 0.0], jacobian = [for (_ in 0...rows * width) 0.0];
    problem.evaluate(state, KinematicSnapshot(model), residual, jacobian);
    final owners:Array<String> = [];
    for (task in problem.tasks) {
      final id = (task is ClosureTask) ? model.closureIds[task.closure] : task.label();
      for (_ in 0...task.rowCount()) owners.push(id);
    }
    final range = [for (_ in 0...width) 1.0];
    for (column in 0...layout.dofs.length) {
      if (!model.dofIsAngular(layout.dofs[column])) range[column] = scale;
    }
    for (block in 0...layout.rootBodies.length) {
      final first = layout.rootColumns[block];
      // Planar roots: vx, vy, ωz; floating roots: v, then ω.
      final linear = layout.rootModes[block] == RootMotion.Planar ? 2 : 3;
      for (k in 0...linear) range[first + k] = scale;
    }
    final sparse = [for (row in 0...rows) {
      final index:Array<Int> = [], value:Array<Float> = [];
      for (column in 0...width) {
        final entry = jacobian[row * width + column];
        if (Math.abs(entry) * range[column] > NEGLIGIBLE) {
          index.push(column);
          value.push(entry);
        }
      }
      SparseRow(index:, value:);
    }];
    return {rows: sparse, width: width, owners: owners, residual: residual};
  }
}
