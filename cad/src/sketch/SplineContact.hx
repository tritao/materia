package materia.cad.sketch;

/** Where a spline touches a line, as `SketchSpline.contact` finds it. */
class SplineContact {
  /** The point of the spline at u. */
  public final x:Float;

  public function new(public final u:Float, public final first:Int, public final weights:Array<Float>, x:Float,
      public final y:Float) {
    this.x = x;
  }
}
