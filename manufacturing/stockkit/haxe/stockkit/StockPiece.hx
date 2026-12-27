package stockkit;

import spatialkit.Vec3;

/**
  A sampled connected piece from the native tri-dexel interval graph. ID is
  valid until stock changes; volume is measured on Z rays and bounds enclose
  the sampled intervals.
 **/
class StockPiece {
  public final id:Int;
  public final volume:Float;
  public final min:Vec3;
  public final max:Vec3;

  public function new(id:Int, volume:Float, min:Vec3, max:Vec3) {
    this.id = id;
    this.volume = volume;
    this.min = min;
    this.max = max;
  }
}
