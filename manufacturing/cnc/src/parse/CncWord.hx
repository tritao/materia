package materia.cnc.parse;

import materia.toolpath.path.Provenance;
/** Numeric G-code word, retaining its original spelling location. */
class CncWord {
  /** The quoted text of a string word such as Marlin's `A"name"`; null for a numeric word. */
  public final text:Null<String>;
  public var column:Int {
    inline get return span.column;
  }

  public function new(public final letter:String, public final value:Float, public final span:Provenance,
      ?text:String) {
    this.text = text;
  }
}
