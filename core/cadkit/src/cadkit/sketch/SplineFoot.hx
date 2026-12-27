package cadkit.sketch;

/** The nearest point of a spline to a point, as `SketchSpline.foot` finds it. */
class SplineFoot {
  /** The signed distance (P - S(u)) . n: zero when the point is on the spline. */
  public final r:Float;
  /** The parameter of the nearest point. */
  public final u:Float;
  /** The unit normal of the curve there. */
  public final nx:Float;
  public final ny:Float;
  /** Control point `first + j` has the basis weight `weights[j]` there. */
  public final first:Int;
  public final weights:Array<Float>;

  public function new(r:Float, u:Float, nx:Float, ny:Float, first:Int, weights:Array<Float>) {
    this.r = r;
    this.u = u;
    this.nx = nx;
    this.ny = ny;
    this.first = first;
    this.weights = weights;
  }
}
