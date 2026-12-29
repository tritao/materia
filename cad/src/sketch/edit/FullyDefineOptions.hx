package materia.cad.sketch.edit;

/** What Fully Define may do and how it dimensions. */
class FullyDefineOptions {
  /** The point to pin first (a `fixed` constraint) when nothing is pinned; null picks the first free point. */
  public var datum:Null<String> = null;
  /** Add geometric relations that already hold (horizontal, vertical, parallel, perpendicular, equal, coincident) before dimensions. */
  public var relations:Bool = true;
  /** "chain": each free point is dimensioned from the nearest point that is already defined; "baseline": every one from the datum point. */
  public var scheme:String = "chain";

  public function new() {}
}
