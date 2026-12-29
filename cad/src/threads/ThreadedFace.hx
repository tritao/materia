package materia.cad.threads;

/** The end from which a thread proceeds along the face's native axis. */
enum ThreadStart {
  AxisMinimum;
  AxisMaximum;
}

/** Immutable manufacturing interval on a strong face name, in native axial parameters. */
class ThreadedFace {
  /** Set when this is a cosmetic surface detail rather than a thread (the spec is then a placeholder). */
  public final detail:Null<SurfaceDetail>;

  public function new(public final faceName:String,
      public final spec:ThreadSpec,
      public final start:Float,
      public final direction:Int,
      public final length:Null<Float>,
      ?detail:SurfaceDetail) {
    if (!Math.isFinite(start) || (direction != 1 && direction != -1)
      || (length != null && (!Math.isFinite(length) || length <= 0))) {
      throw 'Invalid thread interval on $faceName';
    }
    this.detail = detail;
  }

  /** A surface detail over an axial interval of a face, in the same terms as a thread. */
  public static function decoration(faceName:String,
      detail:SurfaceDetail,
      start:Float,
      direction:Int,
      length:Null<Float>):ThreadedFace return ThreadedFace(faceName,
    ThreadSpec("DETAIL", 1.0, 1.0),
    start,
    direction,
    length,
    detail);

  public function renamed(name:String):ThreadedFace return ThreadedFace(name,
    spec,
    start,
    direction,
    length,
    detail);
}
