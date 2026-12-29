package materia.cad.sheetmetal;

/** A permanent graph identity with an exact wall-local region. Edits replace data, preserving the id. */
class Wall {
  public function new(public final id:Int, public final outline:WallOutline) {}
}
