package materia.cad.sketch;

/** Where two sketch entities meet: `first` and `second` are entity ids in sketch order, `t` runs 0..1 along each. */
class SketchIntersection {
  /** The entities share a stretch; this is one of its two ends (two identical circles give one hit). */
  public final overlap:Bool;

  public function new(public final first:String, public final second:String, public final x:Float, public final y:Float,
      public final firstT:Float, public final secondT:Float, overlap:Bool) {
    this.overlap = overlap;
  }
}
