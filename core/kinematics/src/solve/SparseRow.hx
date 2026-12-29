package materia.kinematics.solve;

/** One Jacobian row as (variable, entry) pairs; a variable may repeat and its entries then add. */
struct SparseRow {
  public final index:Array<Int>;
  public final value:Array<Float>;
}
