package materia.material.sheetmetal;

import std.collections.ReadonlyArray;

/** A sheet failure names the rule and the geometry that failed it. */
class SheetDiagnosis extends Exception {
  public final elements:ReadonlyArray<String>;

  public function new(public final code:String, message:String, ?elements:ReadonlyArray<String>) {
    this.elements = elements?.copy() ?? [];
    super(message);
  }

  override public function toString():String {
    return code + ": " + message + (elements.length == 0 ? "" : " [" + elements.join(", ") + "]");
  }
}
