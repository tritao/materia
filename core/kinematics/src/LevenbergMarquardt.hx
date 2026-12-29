package materia.kinematics;

/** Optional solver settings for `LevenbergMarquardt.solve`. */
typedef LmOptions = {
  ?maxIterations:Int,
  ?initialDamping:Float,
  ?rankTolerance:Float,
  ?translationScale:Float,
  ?workspace:SolverWorkspace,
  ?levenberg:Bool
}

/**
 * Levenberg-Marquardt with trial steps: solve
 * `(JᵀJ + μ·diag(max(JᵀJ, 1e-12))) Δ = Jᵀe` over the active DOFs, limit the
 * largest component to 1, clamp into the limits, and keep the step only if
 * the residual norm drops (then μ ← 0.3μ; otherwise roll back and μ ← 10μ).
 * Prismatic DOFs are solved in units of `translationScale` so a step of 1
 * means "one characteristic length". This is CadKit's closure-solver
 * algorithm, with analytic instead of finite-difference Jacobians.
 *
 * Stops `LimitBlocked` when an active DOF ends on a limit with the descent
 * direction pushing it further out,
 * `Conflicting` when the gradient vanishes (relative to ‖J‖‖e‖, so the
 * test does not depend on units or tolerances; see `STATIONARY_RATIO`) or no step of any size lowers
 * the residual (the damping reached its 1e16 ceiling) without meeting the
 * tolerances, and `IterationLimit` otherwise. (CadKit reported an exhausted
 * damping as nonconvergent.)
 */
class LevenbergMarquardt {
  /**
    A stop is stationary when ‖Jᵀe‖ <= this × ‖J‖‖e‖ (plus a tiny absolute floor). A large-residual problem,
    such as an unclosable loop, approaches its least-squares point only linearly, so an absolute test let it run
    out of iterations there: an unclosable four-bar ends at ≈ 1e-6 while unfinished solves sit at 0.1–1.
   */
  public static inline final STATIONARY_RATIO:Float = 1e-4;

  public static function solve(problem:KinematicProblem,
      seed:KinematicState,
      ?options:LmOptions):KinematicSolution {
    final maxIterations = options?.maxIterations ?? 100;
    final initialDamping = options?.initialDamping ?? 1e-3;
    final rankTolerance = options?.rankTolerance ?? 1e-8;
    final translationScale = options?.translationScale ?? 1.0;
    final workspace = options?.workspace;
    final levenberg = options?.levenberg ?? false;
    if (problem == null || seed == null
      || seed.model != problem.model) {
      throw "Levenberg-Marquardt requires a problem and a seed state of its model";
    }
    if (maxIterations <= 0 || !(initialDamping > 0.0)
      || !Math.isFinite(initialDamping) || !(rankTolerance > 0.0) || !(translationScale > 0.0)
      || !Math.isFinite(translationScale)) {
      throw "Levenberg-Marquardt settings must be finite and positive";
    }
    final work = workspace ?? SolverWorkspace();
    work.prepare(problem);
    final rows = problem.rowCount();
    final active = problem.layout().dofs;
    final dofCount = active.length;
    // Columns: the active DOFs, then any moving roots' twist components.
    final count = problem.layout().width;
    final scales = work.scales;
    final residual = work.residual;
    final jacobian = work.jacobian;
    final scaled = work.scaled;
    final normal = work.normal;
    final rhs = work.rhs;
    final delta = work.delta;
    final accepted = work.accepted;
    final step = work.step;
    for (j in 0...count) scales[j] = DampedLeastSquares.columnScale(problem, j, translationScale);
    final snapshot = work.preparedSnapshot();

    final state = seed.copy();
    problem.evaluate(state, snapshot, residual, jacobian);
    var converged = problem.satisfied();
    var currentNorm = LinearAlgebra.norm(residual, rows);
    for (j in 0...dofCount) accepted[j] = state.q[active[j]];
    SolverSupport.saveRoots(problem, state, work.roots);
    var damping = initialDamping;
    var iterations = 0;
    var limitStalled = false;
    var exhausted = false;
    while (!converged && iterations < maxIterations) {
      limitStalled = false;
      iterations++;
      // The residual and Jacobian always describe the last accepted state here.
      for (k in 0...rows) {
        for (j in 0...count) scaled[k * count + j] = jacobian[k * count + j] * scales[j];
      }
      LinearAlgebra.normalEquationsDense(scaled, rows, count, residual, normal, rhs);
      if (levenberg) {
        // λ · max(diag) · I: the minimum-norm step when JᵀJ is rank-deficient (an under-determined problem,
        // such as a mate on a free part). Marquardt's λ · diag gives a column with a small gradient a huge step,
        // which the step clamp then shrinks to almost nothing, and the solve stalls.
        var largest = 1e-12;
        for (j in 0...count) largest = Math.max(largest, normal[j * count + j]);
        for (j in 0...count) normal[j * count + j] += damping * largest;
      } else {
        for (j in 0...count) normal[j * count + j] += damping * Math.max(normal[j * count + j], 1e-12);
      }
      if (!LinearAlgebra.solveInPlace(normal, rhs, count, delta, 1e-30)) {
        damping = Math.min(1e16, damping * 10);
        if (damping >= 1e16) {
          exhausted = true;
          break;
        }
        continue;
      }

      var maxDelta = 0.0;
      for (j in 0...count) maxDelta = Math.max(maxDelta, Math.abs(delta[j]));
      final stepFactor = maxDelta > 1 ? 1 / maxDelta : 1.0;
      var moved = false;
      var outwardAtLimit = false;
      for (j in 0...dofCount) {
        final dof = active[j];
        final current = state.q[dof];
        final requested = current + delta[j] * stepFactor * scales[j];
        final value = Math.min(Math.max(requested, problem.lower[dof]), problem.upper[dof]);
        if (Math.abs(value - current) > 1e-14) moved = true;
        else if (Math.abs(requested - current) > 1e-14 && ((current <= problem.lower[dof]
          && requested < current) || (current >= problem.upper[dof] && requested > current))) {
          outwardAtLimit = true;
        }
        state.q[dof] = value;
        step[j] = 0.0;
      }
      // Moving roots have no limits: their share of the step applies on the manifold.
      for (j in dofCount...count) {
        step[j] = delta[j] * stepFactor * scales[j];
        if (Math.abs(step[j]) > 1e-14) moved = true;
      }
      if (count > dofCount) SolverSupport.applyStep(problem, state, step, 1.0);
      if (!moved) {
        limitStalled = outwardAtLimit;
        damping = Math.min(1e16, damping * 10);
        if (damping >= 1e16) {
          exhausted = true;
          break;
        }
        // Nothing moved, so the residual and Jacobian still describe `state`.
        continue;
      }

      problem.evaluate(state, snapshot, residual, jacobian);
      final trialNorm = LinearAlgebra.norm(residual, rows);
      final trialConverged = problem.satisfied();
      if (trialConverged || trialNorm < currentNorm) {
        converged = trialConverged;
        currentNorm = trialNorm;
        limitStalled = false;
        damping = Math.max(1e-12, damping * 0.3);
        for (j in 0...dofCount) accepted[j] = state.q[active[j]];
        SolverSupport.saveRoots(problem, state, work.roots);
      } else {
        for (j in 0...dofCount) state.q[active[j]] = accepted[j];
        SolverSupport.restoreRoots(problem, state, work.roots);
        problem.evaluate(state, snapshot, residual, jacobian);
        damping = Math.min(1e16, damping * 10);
        if (damping >= 1e16) {
          exhausted = true;
          break;
        }
      }
    }

    if (problem.satisfied()) {
      return SolverSupport.finish(problem,
        state,
        work,
        KinematicStatus.Converged,
        iterations,
        rankTolerance,
        true);
    }
    // Stationary test on the scaled gradient Jᵀe at the final state.
    for (k in 0...rows) {
      for (j in 0...count) scaled[k * count + j] = jacobian[k * count + j] * scales[j];
    }
    LinearAlgebra.normalEquationsDense(scaled, rows, count, residual, normal, rhs);
    final gradientNorm = LinearAlgebra.norm(rhs, count);
    final jacobianNorm = LinearAlgebra.norm(scaled, rows * count);
    final residualNorm = LinearAlgebra.norm(residual, rows);
    final threshold = 1e-10 * (1 + jacobianNorm * residualNorm);
    final stationary = gradientNorm <= threshold + STATIONARY_RATIO * jacobianNorm * residualNorm;
    // A DOF on a bound whose descent direction (Jᵀe) points outward is held by its limit.
    var blocked = false;
    for (j in 0...dofCount) {
      final dof = active[j];
      if ((state.q[dof] >= problem.upper[dof]
        && rhs[j] > threshold) || (state.q[dof] <= problem.lower[dof] && rhs[j] < -threshold)) {
        blocked = true;
      }
    }
    final status = if (limitStalled || blocked) KinematicStatus.LimitBlocked else if (stationary
      || exhausted) KinematicStatus.Conflicting else KinematicStatus.IterationLimit;
    return SolverSupport.finish(problem, state, work, status, iterations, rankTolerance, true);
  }
}
