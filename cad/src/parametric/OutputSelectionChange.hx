package materia.cad.parametric;

/** Undoable selection of the document's primary output feature. */
class OutputSelectionChange implements DocumentChange {

  public function new(private final document:Document, private final before:Null<Feature>,
      private final after:Null<Feature>) {}

  public function undo():Void document.restoreOutputSelection(before);

  public function redo():Void document.restoreOutputSelection(after);
}
