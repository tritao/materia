package materia.kinematics;

import materia.spatial.Transform3;

/**
 * Buffers a solver needs, sized for one problem shape and reused across
 * solves (e.g. one per frame while an editor gizmo is dragged). Growing is
 * the only allocation; a solve with an already-fitting workspace allocates
 * nothing per iteration.
 */
class SolverWorkspace {
  public private(set) var snapshot:Null<KinematicSnapshot> = null;
  public final residual:Array<Float> = [];
  public final jacobian:Array<Float> = [];
  public final scaled:Array<Float> = [];
  public final normal:Array<Float> = [];
  public final rhs:Array<Float> = [];
  public final delta:Array<Float> = [];
  public final accepted:Array<Float> = [];
  public final scales:Array<Float> = [];
  public final step:Array<Float> = [];
  /** Saved poses of the problem's moving roots (see `SolverSupport.saveRoots`). */
  public final roots:Array<Transform3> = [];

  public function new() {}

  public function preparedSnapshot():KinematicSnapshot {
    final value = snapshot;
    if (value == null) throw "SolverWorkspace has not been prepared";
    return value;
  }

  public function prepare(problem:KinematicProblem):Void {
    if (snapshot == null || snapshot.model != problem.model) snapshot = KinematicSnapshot(problem.model);
    final rows = problem.rowCount();
    final width = problem.layout().width;
    grow(residual, rows);
    grow(jacobian, rows * width);
    grow(scaled, rows * width);
    grow(normal, width * width);
    grow(rhs, width);
    grow(delta, width);
    grow(accepted, width);
    grow(scales, width);
    grow(step, width);
  }

  static function grow(values:Array<Float>, size:Int):Void {
    if (values.length < size) values.resize(size);
  }
}
