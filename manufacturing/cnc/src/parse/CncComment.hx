package materia.cnc.parse;

import materia.toolpath.path.Provenance;

/** A comment kept as data (printer dialect): slicers use them as layer and feature markers. */
class CncComment {
  /** The text after `;` (or inside parentheses), trimmed. */
  public final text:String;

  public function new(text:String, public final span:Provenance) {
    this.text = text;
  }
}
