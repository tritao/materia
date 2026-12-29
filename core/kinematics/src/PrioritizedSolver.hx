package materia.kinematics;

/** Optional solver settings for `PrioritizedSolver.solve`. */
typedef PrioritizedSolveOptions = {
  ?maxIterations:Int,
  ?damping:Float,
  ?rankTolerance:Float,
  ?workspace:SolverWorkspace,
  ?maxStep:Float,
  ?translationScale:Float,
  ?stepTolerance:Float
}

/**
 * Hard tasks exactly, soft tasks as well as they allow (KINEMATICS.md
 * KK-D16). Each iteration takes the step Δ that
 *
 *   minimizes  ½‖J_soft·Δ − e_soft‖² + ½λ²‖Δ‖²
 *   subject to J_hard·Δ = e_hard   and   lower − q ≤ Δ ≤ upper − q
 *
 * over the active columns: an equality-constrained least-squares step,
 * solved through its KKT system (regularized by ε on the constraint block,
 * so rank-deficient hard rows, e.g. at a singularity, still solve). Limits
 * form an active set: DOFs whose step would leave their range are pinned at
 * it and the rest re-solved. Unlike `DampedLeastSquares`, soft tasks do not
 * pull the hard ones off: a posture preference shapes the configuration
 * while the tool target is met exactly. Pure Haxe, so it runs wherever the
 * kit does.
 *
 * Stops `Converged` once the hard tasks are met and the step has settled
 * (below `stepTolerance`), or met at the iteration limit; otherwise
 * `IterationLimit`. `maxStep` caps each step as in `DampedLeastSquares`.
 */
class PrioritizedSolver {
  public static function solve(problem:KinematicProblem,
      seed:KinematicState,
      ?options:PrioritizedSolveOptions):KinematicSolution {
    final maxIterations = options?.maxIterations ?? 100;
    final damping = options?.damping ?? 0.02;
    final rankTolerance = options?.rankTolerance ?? 1e-8;
    final workspace = options?.workspace;
    final maxStep = options?.maxStep ?? Math.POSITIVE_INFINITY;
    final translationScale = options?.translationScale ?? 1.0;
    final stepTolerance = options?.stepTolerance ?? 1e-10;
    if (problem == null || seed == null
      || seed.model != problem.model) {
      throw "Prioritized solver requires a problem and a seed state of its model";
    }
    if (maxIterations < 0 || !Math.isFinite(damping) || !(damping > 0.0) || !(maxStep > 0.0) || !(translationScale
      > 0.0) || !(stepTolerance >= 0.0)) {
      throw "Prioritized solver settings must be finite and positive";
    }
    final work = workspace ?? SolverWorkspace();
    work.prepare(problem);
    final rows = problem.rowCount();
    final layout = problem.layout();
    final width = layout.width;
    final dofCount = layout.dofs.length;
    final snapshot = work.preparedSnapshot();
    final state = seed.copy();
    problem.clamp(state.q);
    final hard = problem.hardRows();
    final isHard = [for (_ in 0...rows) false];
    for (row in hard) isHard[row] = true;
    final hasSoft = hard.length < rows;
    final m = hard.length;
    // Normal block of the objective and its right-hand side, built once per iteration.
    final normal = [for (_ in 0...width * width) 0.0];
    final gradient = [for (_ in 0...width) 0.0];
    final delta = [for (_ in 0...width) 0.0];
    final pinned = [for (_ in 0...width) false];
    var lastStep = Math.POSITIVE_INFINITY;
    for (iteration in 0...maxIterations) {
      problem.evaluate(state, snapshot, work.residual, work.jacobian);
      final met = problem.satisfied();
      if (met && (!hasSoft || lastStep <= stepTolerance)) {
        return SolverSupport.finish(problem,
          state,
          work,
          KinematicStatus.Converged,
          iteration,
          rankTolerance,
          false);
      }
      final jacobian = work.jacobian;
      final residual = work.residual;
      for (i in 0...width * width) normal[i] = 0.0;
      for (i in 0...width) gradient[i] = 0.0;
      for (row in 0...rows) {
        if (!isHard[row]) {
          final e = residual[row];
          for (a in 0...width) {
            final ja = jacobian[row * width + a];
            if (ja == 0.0) continue;
            gradient[a] += ja * e;
            for (b in 0...width) normal[a * width + b] += ja * jacobian[row * width + b];
          }
        }
      }
      for (i in 0...width) normal[i * width + i] += damping * damping;
      for (i in 0...width) {
        pinned[i] = false;
        delta[i] = 0.0;
      }
      if (!stepWithin(problem, state, layout, {
        normal: normal,
        gradient: gradient,
        jacobian: jacobian,
        residual: residual,
        hard: hard,
        width: width,
        dofCount: dofCount,
        m: m,
        delta: delta,
        pinned: pinned
      })) {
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
            Math.abs(delta[i]) / (maxStep * DampedLeastSquares.columnScale(problem, i, translationScale)));
        }
        if (ratio > 1.0) {
          for (i in 0...width) delta[i] /= ratio;
        }
      }
      lastStep = 0.0;
      for (i in 0...width) lastStep = Math.max(lastStep, Math.abs(delta[i]));
      SolverSupport.applyStep(problem, state, delta, 1.0);
      problem.clamp(state.q);
    }
    problem.evaluate(state, snapshot, work.residual, work.jacobian);
    final status = problem.satisfied() ? KinematicStatus.Converged : KinematicStatus.IterationLimit;
    return SolverSupport.finish(problem, state, work, status, maxIterations, rankTolerance, false);
  }

  /**
   * The constrained step into `system.delta`, pinning DOFs whose step leaves their
   * range and re-solving the rest, at most once per column. False when the
   * KKT system cannot be solved.
   */
  static function stepWithin(problem:KinematicProblem,
      state:KinematicState,
      layout:JacobianLayout,
      system:KktStepSystem):Bool {
    final normal = system.normal;
    final gradient = system.gradient;
    final jacobian = system.jacobian;
    final residual = system.residual;
    final hard = system.hard;
    final width = system.width;
    final dofCount = system.dofCount;
    final m = system.m;
    final delta = system.delta;
    final pinned = system.pinned;
    // A small regularization of the constraint block: rank-deficient hard rows still solve, as a
    // least-squares fit of the constraint at weight 1/ε.
    final epsilon = 1e-10;
    for (_ in 0...(width + 1)) {
      final free = [for (i in 0...width) if (!pinned[i]) i];
      final f = free.length;
      final n = f + m;
      final kkt = [for (_ in 0...n * n) 0.0];
      final rhs = [for (_ in 0...n) 0.0];
      for (a in 0...f) {
        final ca = free[a];
        var g = gradient[ca];
        for (pinnedColumn in 0...width) {
          if (pinned[pinnedColumn]) {
            g -= normal[ca
              * width + pinnedColumn] * delta[pinnedColumn];
          }
        }
        rhs[a] = g;
        for (b in 0...f) kkt[a * n + b] = normal[ca * width + free[b]];
      }
      for (k in 0...m) {
        final row = hard[k];
        var d = residual[row];
        for (pinnedColumn in 0...width) {
          if (pinned[pinnedColumn]) {
            d -= jacobian[row
              * width + pinnedColumn] * delta[pinnedColumn];
          }
        }
        rhs[f + k] = d;
        for (a in 0...f) {
          final value = jacobian[row * width + free[a]];
          kkt[(f + k) * n + a] = value;
          kkt[a * n + f + k] = value;
        }
        kkt[(f + k) * n + f + k] = -epsilon;
      }
      final x = [for (_ in 0...n) 0.0];
      if (!LinearAlgebra.solveInPlace(kkt, rhs, n, x, 1e-18)) return false;
      for (a in 0...f) delta[free[a]] = x[a];
      // Pin any DOF the step takes out of its range, then re-solve the rest.
      var changed = false;
      for (a in 0...f) {
        final column = free[a];
        if (column >= dofCount) continue;
        final dof = layout.dofs[column];
        final low = problem.lower[dof] - state.q[dof];
        final high = problem.upper[dof] - state.q[dof];
        if (delta[column] < low - 1e-15 || delta[column] > high + 1e-15) {
          delta[column] = delta[column] < low ? low : high;
          pinned[column] = true;
          changed = true;
        }
      }
      if (!changed) return true;
    }
    return true;
  }
}

private typedef KktStepSystem = {
  normal:Array<Float>,
  gradient:Array<Float>,
  jacobian:Array<Float>,
  residual:Array<Float>,
  hard:Array<Int>,
  width:Int,
  dofCount:Int,
  m:Int,
  delta:Array<Float>,
  pinned:Array<Bool>
}
