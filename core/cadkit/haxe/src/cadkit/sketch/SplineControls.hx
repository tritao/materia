package cadkit.sketch;

/** A spline's control points in a pose, as coordinate lists, with where each one's variables start. */
class SplineControls {
  public final xs:Array<Float>;
  public final ys:Array<Float>;
  public final vars:Array<Int>;
  public final degree:Int;

  public function new(xs:Array<Float>, ys:Array<Float>, vars:Array<Int>, degree:Int) {
    this.xs = xs;
    this.ys = ys;
    this.vars = vars;
    this.degree = degree;
  }
}
