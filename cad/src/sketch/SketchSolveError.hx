package materia.cad.sketch;

class SketchSolveError extends Exception {
  /**
    What a failed solve got as far as: every part whose constraints held is solved, the failing parts are where the
    solve stopped (`SolvedSketch.failedPoints` names them). Null when the sketch was invalid or the solve cancelled.
    It is never a valid solution to build from.
   */
  public final partial:Null<SolvedSketch>;

  public function new(public final diagnostic:SolveDiagnostic, ?partial:SolvedSketch) {
    this.partial = partial;
    super(diagnostic.message);
  }
}
