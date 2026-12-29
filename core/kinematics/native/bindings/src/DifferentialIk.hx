package materia.kinematics.native;

import KinematicsKitNative;
import materia.kinematics.AvoidancePair;
import materia.kinematics.AvoidanceRows;
import materia.kinematics.KinematicProblem;
import materia.kinematics.KinematicState;
import materia.kinematics.LinearAlgebra;
import materia.kinematics.SolverWorkspace;
import materia.kinematics.StepLimits;

/**
 * One differential step: a velocity per layout column (the active DOFs, then
 * any moving root's twist, world frame), and why the QP stopped. Integrate
 * roots with `SolverSupport.applyStep(problem, state, velocity, dt)`.
 */
class DifferentialStep {
  /** Velocity per layout column (active DOFs, then moving roots' v and ω), per second. */
  public final velocity:Array<Float>;
  /** Why the QP stopped (`KinematicsKitNativeConstants.KK_QP_*`), or -1 when it threw. */
  public final status:Int;
  /** True when the QP did not solve and the clamped damped step was used instead. */
  public final fallback:Bool;
  /** Columns whose step sits on a bound. */
  public final limited:Array<Int>;
  /** The avoidance pairs that gave rows (COLLISION.md CL5), and those whose rows had to be relaxed. */
  public final avoided:Array<AvoidancePair>;
  public final relaxed:Array<AvoidancePair>;

  public function new(velocity:Array<Float>,
      status:Int,
      public final iterations:Int,
      fallback:Bool = false,
      ?limited:Array<Int>,
      ?avoided:Array<AvoidancePair>,
      ?relaxed:Array<AvoidancePair>) {
    this.velocity = velocity;
    this.status = status;
    this.fallback = fallback;
    this.limited = limited ?? [];
    this.avoided = avoided ?? [];
    this.relaxed = relaxed ?? [];
  }
}

/** Optional limits, tuning, workspace, and avoidance settings for `DifferentialIk.step`. */
typedef DifferentialIkOptions = {
  ?limits:StepLimits,
  ?gain:Float,
  ?damping:Float,
  ?workspace:SolverWorkspace,
  ?maxIterations:Int,
  ?avoidance:Array<AvoidancePair>,
  ?xi:Float
}

/**
 * Differential IK in the shape of mink: each step evaluates the problem's
 * tasks at `state` (residuals `e`, Jacobians `J`, already weighted), then
 * solves for the joint displacement Δ over one period `dt`:
 *
 *   minimize ½‖J·Δ − gain·e‖² + ½λ²‖Δ‖²   subject to `limits` (`StepLimits`)
 *
 * and returns Δ / dt. `gain` in (0, 1] closes that fraction of the task error
 * per step (1 = all of it; a `FrameVelocityTask` asks for a twist, so 1).
 * Without `limits`, only the configuration limits bound the step. The limits
 * hold exactly, so integrating the returned velocities never leaves the
 * range. Should the QP fail, the damped least-squares step clamped into the
 * same bounds is returned, flagged `fallback`.
 *
 * With `avoidance` pairs (COLLISION.md CL5), each pair within its influence
 * distance adds the velocity-damper row of `AvoidanceRows` at speed `xi`.
 * When rows and limits admit no step, the rows are relaxed (heavily
 * penalized slack) and the step lists the pairs relaxed; should the QP fail
 * with rows, the step is zero rather than an unchecked damped step.
 */
class DifferentialIk {
  public static function step(problem:KinematicProblem,
      state:KinematicState,
      dt:Float,
      qp:NativeQpStep,
      ?options:DifferentialIkOptions):DifferentialStep {
    final limits = options?.limits;
    final gain = options?.gain ?? 1.0;
    final damping = options?.damping ?? 1e-3;
    final workspace = options?.workspace;
    final maxIterations = options?.maxIterations ?? 1000;
    final avoidance = options?.avoidance;
    final xi = options?.xi ?? 0.1;
    if (problem == null || state == null || state.model != problem.model
      || qp == null) {
      throw "Differential IK requires a problem, a state of its model and a QP step";
    }
    if (!(dt > 0.0) || !Math.isFinite(dt) || !(gain > 0.0)
      || gain > 1.0 || !(damping >= 0.0)) {
      throw "Differential IK needs dt > 0, gain in (0, 1] and damping >= 0";
    }
    final layout = problem.layout();
    final width = layout.width;
    if (qp.width != width) throw 'Differential IK QP has ${qp.width} variables, the problem ${width}';
    final work = workspace ?? SolverWorkspace();
    work.prepare(problem);
    final snapshot = work.preparedSnapshot();
    final rows = problem.rowCount();
    problem.evaluate(state, snapshot, work.residual, work.jacobian);
    final jacobian = work.jacobian.slice(0, rows * width);
    final residual = [for (row in 0...rows) gain * work.residual[row]];
    final lower = [for (_ in 0...width) 0.0];
    final upper = [for (_ in 0...width) 0.0];
    (limits ?? StepLimits()).bounds(problem, state, dt, lower, upper);
    var delta:Null<Array<Float>> = null;
    var status = -1;
    var iterations = 0;
    final avoidRows = avoidance == null || avoidance.length == 0 ? null : AvoidanceRows.build(layout,
      snapshot,
      avoidance,
      xi,
      dt);
    var relaxed:Array<AvoidancePair> = [];
    final outcome = avoidRows == null || avoidRows.count() == 0 ? qp.solve(jacobian,
      residual,
      lower,
      upper,
      damping,
      1e-9,
      maxIterations) : qp.solveRows(jacobian,
      residual,
      lower,
      upper,
      {constraint: avoidRows.matrix, lower: avoidRows.lower, upper: avoidRows.upper},
      {damping: damping, tolerance: 1e-9, maxIterations: maxIterations});
    switch outcome {
      case Ok(solved):
        status = solved.status;
        iterations = solved.iterations;
        delta = solved.step;
        if (avoidRows != null) relaxed = [for (row in solved.relaxed) avoidRows.pairs[row]];
      case Err(MaxIterations(partial) | Infeasible(partial)):
        status = partial.status;
        iterations = partial.iterations;
        if (avoidRows != null) relaxed = [for (row in partial.relaxed) avoidRows.pairs[row]];
      case Err(SolverFailed(code, iters, partial)):
        status = code;
        iterations = iters;
        if (partial != null && avoidRows != null) relaxed = [for (row in partial.relaxed) avoidRows.pairs[row]];
    }
    final fallback = delta == null;
    var result:Array<Float> = delta ?? [];
    if (fallback && avoidRows != null && avoidRows.count() > 0) {
      result = [for (_ in 0...width) 0.0];
    } else if (fallback) {
      final damped = LinearAlgebra.dampedStep(jacobian,
        rows,
        width,
        [for (column in 0...width) column],
        residual,
        Math.max(damping, 1e-6));
      result = damped ?? [for (_ in 0...width) 0.0];
      for (column in 0...width) result[column] = Math.min(Math.max(result[column], lower[column]), upper[column]);
    }
    final limited = [for (column in 0...width) if (result[column] <= lower[column] + 1e-12
      || result[column] >= upper[column] - 1e-12) column];
    return DifferentialStep([for (value in result) value / dt],
      status,
      iterations,
      fallback,
      limited,
      avoidRows?.pairs ?? [],
      relaxed);
  }
}
