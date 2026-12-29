package materia.stock;

/** The chunks one refresh rebuilt: chunk `chunks[k]` now has mesh `meshes[k]`. */
class StockPreviewUpdate {

  public function new(public final chunks:Array<Int>, public final meshes:Array<StockMesh>, public final chunksX:Int,
      public final chunksY:Int) {}
}
