package materia.cad.parametric;

/** Undoable group of parameter changes. */
class ChangeSet {
  public final documentChanges:Array<DocumentChange>;

  public function new(public final changes:Array<ParameterChange>, ?documentChanges:Array<DocumentChange>) {
    this.documentChanges = documentChanges ?? [];
  }
}
