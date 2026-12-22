package cadkit;

import cadkit.SelectionErrorKind;

/** A selector could not produce the requested deterministic result. */
class SelectionError extends Exception {
  public final kind:SelectionErrorKind;

  public function new(kind:SelectionErrorKind, message:String) {
    this.kind = kind;
    super(message);
  }
}
