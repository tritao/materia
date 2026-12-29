package materia.cad;

import materia.cad.SelectionErrorKind;

/** A selector could not produce the requested deterministic result. */
class SelectionError extends Exception {

  public function new(public final kind:SelectionErrorKind, message:String) {
    super(message);
  }
}
