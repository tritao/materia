package materia.kinematics;

import materia.spatial.Transform3;

/** Shared bookkeeping for the solver policies. */
class SolverSupport {
  /**
   * Applies `factor` x `delta` (one entry per layout column) to `state`: DOFs
   * add directly; a moving root composes the rotation Exp(ω) on the left
   * (about its origin) and adds v to its position. Allocates one pose per
   * moving root.
   */
  public static function applyStep(problem:KinematicProblem,
      state:KinematicState, delta:Array<Float>, factor:Float):Void {
    final layout = problem.layout();
    for (i in 0...layout.dofs.length) state.q[layout.dofs[i]] += factor * delta[i];
    for (block in 0...layout.rootBodies.length) {
      final body = layout.rootBodies[block];
      final c = layout.rootColumns[block];
      final pose = state.rootPose(body);
      final vx = factor * delta[c];
      final vy = factor * delta[c + 1];
      var vz = 0.0;
      var wx = 0.0;
      var wy = 0.0;
      var wz:Float;
      if (layout.rootModes[block] == RootMotion.Planar) {
        wz = factor * delta[c + 2];
      }
      else {
        vz = factor * delta[c + 2];
        wx = factor * delta[c + 3];
        wy = factor * delta[c + 4];
        wz = factor * delta[c + 5];
      }
      final angle = Math.sqrt(wx * wx + wy * wy + wz * wz);
      var rx = 0.0;
      var ry = 0.0;
      var rz = 0.0;
      var rw = 1.0;
      if (angle > 1e-15) {
        final s = Math.sin(angle * 0.5) / angle;
        rx = wx * s;
        ry = wy * s;
        rz = wz * s;
        rw = Math.cos(angle * 0.5);
      }
      // Exp(ω) · q, renormalized against drift.
      final qx = rw * pose.qx + rx * pose.qw + ry * pose.qz - rz * pose.qy;
      final qy = rw * pose.qy - rx * pose.qz + ry * pose.qw + rz * pose.qx;
      final qz = rw * pose.qz + rx * pose.qy - ry * pose.qx + rz * pose.qw;
      final qw = rw * pose.qw - rx * pose.qx - ry * pose.qy - rz * pose.qz;
      final norm = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
      state.setRootPose(body,
        Transform3(pose.x + vx, pose.y + vy, pose.z + vz, qx / norm, qy / norm, qz / norm, qw / norm));
    }
  }

  /** The poses of the problem's moving roots, for rolling a step back with `restoreRoots`. */
  public static function saveRoots(problem:KinematicProblem, state:KinematicState, into:Array<Transform3>):Void {
    final layout = problem.layout();
    for (block in 0...layout.rootBodies.length) {
      final pose = state.rootPose(layout.rootBodies[block]);
      if (block < into.length) into[block] = pose else into.push(pose);
    }
  }

  public static function restoreRoots(problem:KinematicProblem, state:KinematicState, from:Array<Transform3>):Void {
    final layout = problem.layout();
    for (block in 0...layout.rootBodies.length) state.setRootPose(layout.rootBodies[block], from[block]);
  }

  /**
   * Re-evaluates the problem at `state` and packages the diagnostics
   * (allocates; once per solve). `scales` multiplies each Jacobian column
   * for the rank test, as the solver saw it.
   */
  public static function finish(problem:KinematicProblem,
      state:KinematicState,
      workspace:SolverWorkspace,
      status:KinematicStatus,
      iterations:Int,
      rankTolerance:Float,
      useScales:Bool):KinematicSolution {
    final snapshot = workspace.preparedSnapshot();
    problem.evaluate(state, snapshot, workspace.residual, workspace.jacobian);
    final rows = problem.rowCount();
    final width = problem.layout().width;
    final hard = problem.hardRows();
    final matrix:Array<Float> = [];
    for (row in hard) {
      for (c in 0...width) {
        matrix.push(workspace.jacobian[row * width + c] * (useScales
          ? workspace.scales[c] : 1.0));
      }
    }
    final rank = LinearAlgebra.rank(matrix, hard.length, width, rankTolerance);
    return KinematicSolution(status,
      state,
      iterations,
      [for (task in problem.tasks) TaskResult(task)],
      {
        residualNorm: LinearAlgebra.norm(workspace.residual, rows),
        rank: rank,
        freeDofs: width - rank,
        limitHits: problem.limitHits(state.q)
      });
  }
}
