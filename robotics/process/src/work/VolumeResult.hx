package materia.process.work;

/** Cut/fill volume in cubic meters, e.g. from `HeightMap.volumeBetween`. */
class VolumeResult {

  public function new(public final cut:Float, public final fill:Float) {
    if (!Math.isFinite(cut) || cut < 0.0) throw "Volume result cut must be finite and non-negative";
    if (!Math.isFinite(fill) || fill < 0.0) throw "Volume result fill must be finite and non-negative";
  }

  /** Net volume: positive means net cut (material to remove), negative means net fill. */
  public function net():Float return cut - fill;
}
