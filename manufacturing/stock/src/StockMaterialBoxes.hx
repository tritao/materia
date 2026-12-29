package materia.stock;

import materia.spatial.Vec3;

struct StockMaterialBox {
  public final min:Vec3;
  public final max:Vec3;
}

/**
  Rectangular enclosure of Z-represented material. Transverse columns retain
  their lattice footprint; only axial endpoints grow, by axialMargin at most.
  Adjacent faces may grow by at most a quarter of their original gap, so at
  least half each gap stays open. Grid uncertainty is separate. This envelope
  supplies geometry, never mass.
 **/
typedef StockMaterialBoxes = {
  final boxes:Array<StockMaterialBox>;
  final axialMargin:Float;
  final gridMargin:Float;
  final work:Int;
}
