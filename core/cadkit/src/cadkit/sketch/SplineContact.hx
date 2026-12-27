package cadkit.sketch;

/** Where a spline touches a line, as `SketchSpline.contact` finds it. */
class SplineContact {
  public final u:Float;
  public final first:Int;
  public final weights:Array<Float>;
  /** The point of the spline at u. */
  public final x:Float;
  public final y:Float;

  public function new(u:Float, first:Int, weights:Array<Float>, x:Float, y:Float) {
    this.u = u;
    this.first = first;
    this.weights = weights;
    this.x = x;
    this.y = y;
  }
}
