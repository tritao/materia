package materia.cad.parametric;

/** User-facing validation or document-graph failure. */
class ParametricError extends Exception {
  public final referenceState:Null<ReferenceState>;

  public function new(message:String, ?referenceState:ReferenceState) {
    this.referenceState = referenceState;
    super(message);
  }
}
