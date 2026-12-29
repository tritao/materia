package materia.stock.ring;

/** Remove one counterclockwise angular span on a radial circle and consecutive Z cells.
    start wraps; sweep is in [0,2*pi]. Gash/pass identifiers must be non-negative. */
class RingCut {
  public function new(public final radialIndex:Int, public final axialFirst:Int, public final axialCount:Int,
      public final start:Float, public final sweep:Float, public final gash:Int, public final pass:Int) {
    if (radialIndex < 0 || axialFirst < 0 || axialCount < 1
      || gash < 0 || pass < 0) {
      throw "ring cut indices and sources must be non-negative, with positive axial count";
    }
    if (!Math.isFinite(start) || !Math.isFinite(sweep)
      || sweep < 0 || sweep > 2 * Math.PI) {
      throw "ring cut needs finite angles and sweep in [0,2*pi]";
    }
  }
}
