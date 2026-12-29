package materia.stock.hobbing;
/** Numerical convergence is observed on the sampled circles, not a machine accuracy grade. */
class HobbingReport {
  public function new(public final passes:Int, public final poses:Int, public final refinement:Int,
      public final maxArcChange:Float) {}
}
