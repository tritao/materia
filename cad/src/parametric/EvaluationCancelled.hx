package materia.cad.parametric;

/** Cooperative cancellation between document features and sketch-solver iterations. */
class EvaluationCancelled extends Exception {
  public function new() super("CAD evaluation was superseded");
}
