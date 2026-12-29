package materia.cad.sheetmetal;

/** One staged material contour; nominal bend datums remain owned by the source graph. */
class SheetContourEdit {
  public function new(public final wall:Int, public final outline:WallOutline) {}
}
