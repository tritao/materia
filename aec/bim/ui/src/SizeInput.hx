package materia.bim.ui;

import std.Observable;

/** A size typed in a BIM tool's field: whole millimetres, or metres such as 2.5m. A comma is a decimal point here. */
class SizeInput implements Observable {
  public var text:String;

  public function new(text:String = "") this.text = text;

  /** The size in mm, zero while the field is blank and -1 for an invalid one. */
  public function mm():Int {
    final entry = text.trim();
    return entry == "" ? 0 : materia.arch.DraftDistance.parse(entry.replace(",", ".").replace(" ", ""));
  }

  /** What the plan reads: whole millimetres, or the text as typed when it is not a size, which the plan refuses. */
  public function digits():String {
    final size = mm();
    return if (size == 0) "" else if (size < 0) text.trim() else '${size}';
  }

  /** What to show beside the field: a converted size, or how to write one. Blank when the text says it all. */
  public function note():String {
    final size = mm();
    if (size < 0) return "Use mm or metres, like 2500 or 2.5m";
    return size == 0 || '${size}' == text.trim() ? "" : "= " + size + " mm";
  }
}
