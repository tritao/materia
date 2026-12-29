package materia.cad.sheetmetal;

/** An authored boundary segment. Indices belong to the wall outline, never native face enumeration. */
struct WallEdge implements Hashable {
  public function new(public final segment:Int, public final loop:Int = 0) {}
  public function key():String {
    return loop + ":" + segment;
  }
}
