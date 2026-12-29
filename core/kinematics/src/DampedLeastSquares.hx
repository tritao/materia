package materia.kinematics;

/** Optional solver settings for `DampedLeastSquares.solve`. */
typedef DlsOptions = {
  ?maxIterations:Int,
  ?damping:Float,
  ?rankTolerance:Float,
  ?workspace:SolverWorkspace,
  ?maxStep:Float,
  ?translationScale:Float
}

/**
 * Fixed-damping least squares: each iteration takes the full step
 * `(JᵀJ + λ²I) Δq = Jᵀe` over the active DOFs, then clamps them into their
 * limits. This is RobotKit's original IK iteration: it stops as soon as the
 * hard tasks are met (reporting the iteration index). After `maxIterations`
 * steps it checks the final state too, reporting `Converged` if the last
 * step landed inside the tolerances (the original iteration reported
 * `IterationLimit` there). With a reused `workspace` it allocates nothing
 * per iteration.
 *
 * `maxStep` (unlimited by default, which is the original iteration) caps
 * each step: if any DOF would move more than `maxStep` (radians, or
 * `maxStep · translationScale` for a prismatic DOF), the whole step is
 * scaled down, keeping its direction. `translationScale` also scales the damping
 * of linear columns, so expressing the same mechanism in millimetres or metres
 * does not change its resistance to motion. Targets far outside the reachable set
 * otherwise produce linearised steps of several radians.
 */
class DampedLeastSquares {
  public static function solve(problem:KinematicProblem,
      seed:KinematicState,
      ?options:DlsOptions):KinematicSolution {
    final maxIterations = options?.maxIterations ?? 100;
    final damping = options?.damping ?? 0.02;
    final rankTolerance = options?.rankTolerance ?? 1e-8;
    final workspace = options?.workspace;
    final maxStep = options?.maxStep ?? Math.POSITIVE_INFINITY;
    final translationScale = options?.translationScale ?? 1.0;
    if (problem == null || seed == null
      || seed.model != problem.model) {
      throw "Damped least squares requires a problem and a seed state of its model";
    }
    if (maxIterations < 0 || !Math.isFinite(damping) || damping < 0.0 || !(maxStep > 0.0) || !(translationScale
      > 0.0)) {
      throw "Damped least squares settings must be finite and non-negative, with a positive step cap";
    }
    final work = workspace ?? SolverWorkspace();
    work.prepare(problem);
    final rows = problem.rowCount();
    final layout = problem.layout();
    final width = layout.width;
    final snapshot = work.preparedSnapshot();
    final state = seed.copy();
    problem.clamp(state.q);
    for (iteration in 0...maxIterations) {
      problem.evaluate(state, snapshot, work.residual, work.jacobian);
      if (problem.satisfied()) {
        return SolverSupport.finish(problem,
          state,
          work,
          KinematicStatus.Converged,
          iteration,
          rankTolerance,
          false);
      }
      LinearAlgebra.normalEquationsDense(work.jacobian, rows, width, work.residual, work.normal, work.rhs);
      for (i in 0...width) {
        // Regularize physical motion: one translationScale of linear travel has
        // the same damping as one radian, independent of the model's length unit.
        final columnDamping = damping / columnScale(problem, i, translationScale);
        work.normal[i * width + i] += columnDamping * columnDamping;
      }
      if (!LinearAlgebra.solveInPlace(work.normal, work.rhs, width, work.delta, 1e-15)) {
        return SolverSupport.finish(problem,
          state,
          work,
          KinematicStatus.NumericalFailure,
          iteration,
          rankTolerance,
          false);
      }
      if (maxStep != Math.POSITIVE_INFINITY) {
        var ratio = 0.0;
        for (i in 0...width) {
          ratio = Math.max(ratio,
            Math.abs(work.delta[i]) / (maxStep * columnScale(problem, i, translationScale)));
        }
        if (ratio > 1.0) {
          for (i in 0...width) work.delta[i] /= ratio;
        }
      }
      SolverSupport.applyStep(problem, state, work.delta, 1.0);
      problem.clamp(state.q);
    }
    // The last step may have landed inside the tolerances.
    problem.evaluate(state, snapshot, work.residual, work.jacobian);
    final status = problem.satisfied() ? KinematicStatus.Converged : KinematicStatus.IterationLimit;
    return SolverSupport.finish(problem, state, work, status, maxIterations, rankTolerance, false);
  }

  /** 1 for an angular column, `translationScale` for a translational one (prismatic DOF, root v). */
  public static function columnScale(problem:KinematicProblem, column:Int, translationScale:Float):Float {
    final layout = problem.layout();
    if (column < layout.dofs.length) return problem.model.dofIsAngular(layout.dofs[column]) ? 1.0 : translationScale;
    var block = layout.rootColumns.length - 1;
    while (block > 0 && layout.rootColumns[block] > column) block--;
    final offset = column - layout.rootColumns[block];
    final linear = layout.rootModes[block] == RootMotion.Planar ? offset < 2 : offset < 3;
    return linear ? translationScale : 1.0;
  }
}
