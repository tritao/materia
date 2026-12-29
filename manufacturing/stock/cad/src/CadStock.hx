package materia.stock.cad;

import materia.stock.Stock;
import materia.stock.StockLattice;

/** Stock from CadKit geometry; the runtime stock model itself does not depend on CadKit. */
class CadStock {
  /** Stock from a CadKit tessellation (vertex and index buffers in native layout). */
  public static function fromMesh(lattice:StockLattice, mesh:materia.cad.Mesh):Stock {
    final positions = [for (k in 0...mesh.vertexCount * 3) mesh.vertices.getDouble(8 * k)];
    final indices = [for (k in 0...mesh.indexCount) mesh.indices.getInt32(4 * k)];
    return Stock.fromTriangles(lattice, positions, indices);
  }
}
