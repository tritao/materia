package materia.stock;

import materia.spatial.Vec3;

/**
  A sampled connected piece from the native tri-dexel interval graph. ID is
  valid until stock changes; volume is measured on Z rays and bounds enclose
  the sampled intervals.
 **/
class StockPiece {

  public function new(public final id:Int, public final volume:Float, public final min:Vec3, public final max:Vec3) {}
}
