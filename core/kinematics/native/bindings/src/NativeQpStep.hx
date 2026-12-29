package materia.kinematics.native;

import KinematicsKitNative;

/** General linear inequality rows `lower <= constraint * Δ <= upper` for `NativeQpStep.solveRows`. */
typedef QpLinearRows = {
  constraint:Array<Float>,
  lower:Array<Float>,
  upper:Array<Float>
}

/** Damping, tolerance, and iteration settings for `NativeQpStep.solveRows`. */
typedef QpSolveOptions = {
  damping:Float,
  ?tolerance:Float,
  ?maxIterations:Int
}

/** Expected solver-level outcome when `NativeQpStep.solve` or `solveRows` does not converge. */
enum QpSolveError {
  /** The solver hit its iteration limit; `result` carries its last iterate. */
  MaxIterations(result:QpStepResult);
  /** The bounds or general rows admitted no feasible step; `result` carries its last iterate. */
  Infeasible(result:QpStepResult);
  /** The solver stopped with a solver failure (`KK_QP_FAILED` or `KK_ERROR_SOLVER`). */
  SolverFailed(status:Int, iterations:Int, ?result:QpStepResult);
}

/** Outcome of one `NativeQpStep.solve`. */
class QpStepResult {
  /** The step, one entry per variable (the solver's last iterate when it did not solve). */
  public final step:Array<Float>;
  /** `KinematicsKitNativeConstants.KK_QP_*`. */
  public final status:Int;

  /** Rows (of `solveRows`) whose relaxation was needed; empty when the rows held as given. */
  public final relaxed:Array<Int>;

  public function new(step:Array<Float>, status:Int, public final iterations:Int, ?relaxed:Array<Int>) {
    this.step = step;
    this.status = status;
    this.relaxed = relaxed ?? [];
  }

  public function solved():Bool return status == KinematicsKitNativeConstants.KK_QP_SOLVED;
}

/**
 * The native bounded damped least-squares step (ProxQP, dense):
 * minimize ½‖J·Δ − e‖² + ½λ²‖Δ‖² subject to lower ≤ Δ ≤ upper. Keep one per
 * problem width and reuse it; every solve warm-starts from the previous one.
 */
class NativeQpStep implements std.Disposable {
  final owner:Ownedkk_qp_handle;
  var disposed = false;

  public function new(public final width:Int) {
    if (width <= 0) throw Exception("Native QP step needs at least one variable");
    final created = KinematicsKitNative.kk_qp_create(width);
    if (created.status != KinematicsKitNativeConstants.KK_OK)
      throw Exception('Native QP step creation failed with error ${created.status}');
    owner = created.out_qp;
  }

  /**
   * `jacobian` is `residual.length` x `width`, row-major; infinite bounds mean unbounded.
   *
   * Returns `Ok(result)` when the QP solved, `Err(QpSolveError)` for expected solver-level
   * outcomes (infeasible, max iterations, solver failure), and throws `Exception` on
   * programming or ABI errors (disposed handle, mismatched dimensions, invalid arguments).
   */
  public function solve(jacobian:Array<Float>,
      residual:Array<Float>,
      lower:Array<Float>,
      upper:Array<Float>,
      damping:Float,
      tolerance:Float = 1e-9,
      maxIterations:Int = 1000):Result<QpStepResult, QpSolveError> {
    if (disposed) throw Exception("Native QP step has been disposed");
    if (maxIterations == 0) {
      return Err(MaxIterations(QpStepResult([for (_ in 0...width) 0.0],
        KinematicsKitNativeConstants.KK_QP_MAX_ITERATIONS, 0)));
    }
    final result = KinematicsKitNative.kk_qp_solve(owner.borrow(),
      jacobian,
      residual,
      lower,
      upper,
      damping,
      tolerance,
      maxIterations,
      width);
    if (result.status == KinematicsKitNativeConstants.KK_ERROR_SOLVER)
      return Err(SolverFailed(-1, 0, null));
    if (result.status != KinematicsKitNativeConstants.KK_OK)
      throw Exception('Native QP step failed with error ${result.status}');
    return classify(QpStepResult(result.out_step, result.out_status, result.out_iterations));
  }

  /**
   * As `solve`, with general rows `rows.lower <= rows.constraint·Δ <= rows.upper` (`constraint` row-major,
   * `width` columns). When they and the bounds admit no step, every row is relaxed by a heavily penalized slack,
   * and `relaxed` lists the rows that needed it.
   */
  public function solveRows(jacobian:Array<Float>,
      residual:Array<Float>,
      lower:Array<Float>,
      upper:Array<Float>,
      rows:QpLinearRows,
      options:QpSolveOptions):Result<QpStepResult, QpSolveError> {
    final damping = options.damping;
    final tolerance = options.tolerance ?? 1e-9;
    final maxIterations = options.maxIterations ?? 1000;
    if (disposed) throw Exception("Native QP step has been disposed");
    if (maxIterations == 0) {
      return Err(MaxIterations(QpStepResult([for (_ in 0...width) 0.0],
        KinematicsKitNativeConstants.KK_QP_MAX_ITERATIONS, 0)));
    }
    final set = KinematicsKitNative.kk_qp_set_rows(owner.borrow(), rows.constraint, rows.lower, rows.upper);
    if (set != KinematicsKitNativeConstants.KK_OK)
      throw Exception('Native QP rows failed with error $set');
    try {
      final result = KinematicsKitNative.kk_qp_solve(owner.borrow(),
        jacobian,
        residual,
        lower,
        upper,
        damping,
        tolerance,
        maxIterations,
        width);
      if (result.status == KinematicsKitNativeConstants.KK_ERROR_SOLVER) {
        clearRows();
        return Err(SolverFailed(-1, 0, null));
      }
      if (result.status != KinematicsKitNativeConstants.KK_OK)
        throw Exception('Native QP step failed with error ${result.status}');
      final flags = KinematicsKitNative.kk_qp_relaxed(owner.borrow(), rows.lower.length);
      if (flags.status != KinematicsKitNativeConstants.KK_OK)
        throw Exception('Native QP relaxation flags failed with error ${flags.status}');
      clearRows();
      final relaxed = flags.out_relaxed;
      return classify(QpStepResult(result.out_step,
        result.out_status,
        result.out_iterations,
        [for (row in 0...rows.lower.length) if (relaxed[row] != 0) row]));
    } catch (error:Exception) {
      clearRows();
      throw error;
    }
  }

  static function classify(stepResult:QpStepResult):Result<QpStepResult, QpSolveError> {
    if (stepResult.status == KinematicsKitNativeConstants.KK_QP_SOLVED) return Ok(stepResult);
    if (stepResult.status == KinematicsKitNativeConstants.KK_QP_MAX_ITERATIONS) return Err(MaxIterations(stepResult));
    if (stepResult.status == KinematicsKitNativeConstants.KK_QP_INFEASIBLE) return Err(Infeasible(stepResult));
    return Err(SolverFailed(stepResult.status, stepResult.iterations, stepResult));
  }

  function clearRows():Void {
    KinematicsKitNative.kk_qp_set_rows(owner.borrow(), [], [], []);
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    owner.close();
  }
}
