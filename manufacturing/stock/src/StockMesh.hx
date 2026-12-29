package materia.stock;

import std.bytes.Bytes;
/**
  A display mesh of part of a stock, as byte streams ready for a renderer:
  float xyz positions and normals per vertex, uint32 triangle indices, RGBA8
  colours per vertex, and the source move of each triangle for picking: a
  column mesh (`Stock.mesh`) or a contoured surface (`Stock.contour`).
 **/
class StockMesh {

  public function new(public final vertexCount:Int,
      public final triangleCount:Int,
      public final positions:Bytes,
      public final normals:Bytes,
      public final indices:Bytes,
      public final colors:Bytes,
      public final triangleSources:Bytes) {}

  /** The source (history index) of the move that made `triangle`'s surface, or `Stock.ORIGINAL`. */
  public function sourceAt(triangle:Int):Int {
    if (triangle < 0 || triangle >= triangleCount) throw "stock mesh triangle out of range";
    final source = triangleSources.getInt32(4 * triangle);
    return source == -1 ? Stock.ORIGINAL : source;
  }
}
